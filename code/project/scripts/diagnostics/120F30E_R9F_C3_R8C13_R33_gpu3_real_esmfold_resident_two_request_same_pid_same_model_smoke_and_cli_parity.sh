#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
GPU_PHYSICAL="${GPU_PHYSICAL:-3}"

STAGE="120F30E_R9F_C3_R8C13_R33"
TMP_ROOT="/tmp/a_x"

R32_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R32_worker_client_install.json"
R32_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R32_backup_and_implement_esmfold_resident_jsonl_worker_and_owned_client_with_tests.sh"
R32_SCRIPT_SHA="e833cf525bcbe4d73fa8cf134d79374550f0feea0f4c6304632c8d1e2327e123"

AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

RUN_ROOT="${TMP_ROOT}/${STAGE}_run"
REPORT="${TMP_ROOT}/${STAGE}_real_resident_smoke.json"
DETAILS="${TMP_ROOT}/${STAGE}_real_resident_smoke.txt"
LOG="${TMP_ROOT}/${STAGE}_real_resident_smoke.log"

rm -rf "$RUN_ROOT"
mkdir -p "$RUN_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "RUN_ROOT=${RUN_ROOT}"
  exit "$rc"
}

for p in \
  "$R32_REPORT" "$R32_SCRIPT" "$AUTHORITY" "$WORKER" "$CLIENT" "$ESMFOLD_BIN"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"
[ -x "$ESMFOLD_PYTHON" ] || fail 120 "ESMFOLD_PYTHON_NOT_EXECUTABLE:$ESMFOLD_PYTHON"
[ -x "$ESMFOLD_BIN" ] || fail 120 "ESMFOLD_BIN_NOT_EXECUTABLE:$ESMFOLD_BIN"

sha256sum "$R32_SCRIPT" | grep -q "^${R32_SCRIPT_SHA}  " \
  || fail 120 "R32_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "AUTHORITY_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"

# Conservative capacity-aware preflight. Never terminate an existing process.
if command -v nvidia-smi >/dev/null 2>&1; then
  GPU_PROCS="$(
    nvidia-smi -i "$GPU_PHYSICAL" \
      --query-compute-apps=pid,process_name,used_gpu_memory \
      --format=csv,noheader,nounits 2>>"$LOG" || true
  )"
  if [ -n "$(printf '%s' "$GPU_PROCS" | tr -d '[:space:]')" ]; then
    {
      echo "GPU${GPU_PHYSICAL}_EXISTING_COMPUTE_PROCESSES:"
      printf '%s\n' "$GPU_PROCS"
    } >>"$LOG"
    fail 123 "GPU${GPU_PHYSICAL}_ALREADY_HAS_COMPUTE_PROCESS_NO_EXTERNAL_PROCESS_WILL_BE_KILLED"
  fi

  nvidia-smi -i "$GPU_PHYSICAL" \
    --query-gpu=index,name,memory.total,memory.free,utilization.gpu \
    --format=csv,noheader,nounits >>"$LOG" 2>&1 \
    || fail 123 "GPU_PREFLIGHT_QUERY_FAILED"
else
  fail 123 "NVIDIA_SMI_NOT_FOUND"
fi

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R32_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$ESMFOLD_PYTHON" "$ESMFOLD_BIN" \
  "$GPU_PHYSICAL" "$RUN_ROOT" \
  "$REPORT" "$DETAILS" "$LOG" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import math
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

(
    _,
    project_s, r32_report_s,
    authority_s, authority_sha,
    worker_s, worker_sha,
    client_s, client_sha,
    esmfold_python_s, esmfold_bin_s,
    gpu_physical_s, run_root_s,
    report_s, details_s, log_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R32_REPORT = Path(r32_report_s).resolve()
AUTHORITY = Path(authority_s).resolve()
WORKER = Path(worker_s).resolve()
CLIENT = Path(client_s).resolve()
ESMFOLD_PYTHON = Path(esmfold_python_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s).resolve()
GPU_PHYSICAL = str(gpu_physical_s)
RUN_ROOT = Path(run_root_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
LOG = Path(log_s).resolve()

SEQ1 = "MKTAYIAKQRQISFVKSHFSRQDILDLWQ"
SEQ2 = "GILGFVFTLTVPSERKAVWQLKQGQGAGAAA"

class SmokeError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(16 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def sha_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise SmokeError(f"json root not object: {path}")
    return value

def call_name(node: ast.AST) -> str:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts = []
        cur: Any = node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr)
            cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def static_model_load_once_proof(worker: Path) -> dict[str, Any]:
    text = worker.read_text(encoding="utf-8")
    tree = ast.parse(text)

    load_calls = []
    request_loops = []
    predict_function_has_load = False

    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            name = call_name(node.func)
            if name.split(".")[-1] == "_load_model":
                load_calls.append({
                    "line": int(node.lineno),
                    "call": ast.get_source_segment(text, node),
                })

        if isinstance(node, (ast.For, ast.AsyncFor)):
            iter_text = ast.get_source_segment(text, node.iter) or ""
            if "protocol_in" in iter_text:
                request_loops.append(int(node.lineno))

        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.name == "_predict_records":
                for sub in ast.walk(node):
                    if (
                        isinstance(sub, ast.Call)
                        and call_name(sub.func).split(".")[-1] == "_load_model"
                    ):
                        predict_function_has_load = True

    if len(load_calls) != 1:
        raise SmokeError(
            f"worker must contain exactly one _load_model call: {load_calls}"
        )
    if len(request_loops) != 1:
        raise SmokeError(
            f"worker request loop not uniquely resolved: {request_loops}"
        )
    if load_calls[0]["line"] >= request_loops[0]:
        raise SmokeError(
            "_load_model call is not before the persistent request loop"
        )
    if predict_function_has_load:
        raise SmokeError("_predict_records reloads model")

    return {
        "load_call_count": len(load_calls),
        "load_call_line": load_calls[0]["line"],
        "request_loop_line": request_loops[0],
        "predict_path_reloads_model": False,
        "same_model_multi_request_static_proven": True,
    }

def nvidia_compute_processes(gpu: str) -> list[dict[str, Any]]:
    proc = subprocess.run(
        [
            "nvidia-smi",
            "-i", gpu,
            "--query-compute-apps=pid,process_name,used_gpu_memory",
            "--format=csv,noheader,nounits",
        ],
        capture_output=True,
        text=True,
        timeout=30,
    )
    if proc.returncode != 0:
        raise SmokeError(
            f"nvidia-smi compute query failed: {proc.stderr[-1000:]}"
        )

    out = []
    for line in proc.stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        parts = [x.strip() for x in line.split(",")]
        if len(parts) < 3:
            continue
        try:
            pid = int(parts[0])
        except ValueError:
            continue
        try:
            mem = int(parts[-1])
        except ValueError:
            mem = None
        out.append({
            "pid": pid,
            "process_name": ",".join(parts[1:-1]).strip(),
            "used_gpu_memory_mib": mem,
        })
    return out

def wait_pid_absent(pid: int, timeout_s: float = 30.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        except PermissionError:
            return False
        time.sleep(0.25)
    return False

def parse_cli_invocation(fold_path: Path) -> dict[str, Any]:
    text = fold_path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    positionals = []
    output_flags = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        if not isinstance(node.func, ast.Attribute):
            continue
        if node.func.attr != "add_argument":
            continue

        opts = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str)
        ]
        if not opts:
            continue

        if len(opts) == 1 and not opts[0].startswith("-"):
            positionals.append({
                "name": opts[0],
                "line": int(node.lineno),
            })
        if any(
            opt in ("-o", "--output-dir", "--output_dir")
            for opt in opts
        ):
            preferred = next(
                (
                    opt for opt in opts
                    if opt in ("--output-dir", "--output_dir")
                ),
                opts[0],
            )
            output_flags.append({
                "flag": preferred,
                "options": opts,
                "line": int(node.lineno),
            })

    if len(positionals) < 1:
        raise SmokeError(
            f"CLI positional FASTA argument not resolved: {positionals}"
        )
    if len(output_flags) != 1:
        raise SmokeError(
            f"CLI output directory option not uniquely resolved: {output_flags}"
        )

    return {
        "positionals": positionals,
        "output_flag": output_flags[0]["flag"],
    }

def atom_map(pdb_text: str) -> dict[tuple[Any, ...], tuple[float, float, float, float]]:
    result = {}
    for line in pdb_text.splitlines():
        if not line.startswith(("ATOM  ", "HETATM")):
            continue
        try:
            atom = line[12:16].strip()
            alt = line[16:17].strip()
            resn = line[17:20].strip()
            chain = line[21:22].strip()
            resi = line[22:26].strip()
            icode = line[26:27].strip()
            x = float(line[30:38])
            y = float(line[38:46])
            z = float(line[46:54])
            b = float(line[60:66]) if len(line) >= 66 else float("nan")
        except Exception as exc:
            raise SmokeError(
                f"failed to parse PDB atom line: {line!r}"
            ) from exc
        key = (atom, alt, resn, chain, resi, icode)
        result[key] = (x, y, z, b)
    if not result:
        raise SmokeError("PDB contains no ATOM/HETATM records")
    return result

def compare_pdb(a_text: str, b_text: str) -> dict[str, Any]:
    a = atom_map(a_text)
    b = atom_map(b_text)

    a_keys = set(a)
    b_keys = set(b)
    same_keys = a_keys == b_keys

    common = sorted(a_keys & b_keys)
    if not common:
        raise SmokeError("resident/CLI PDB atom sets do not overlap")

    sq = 0.0
    max_dist = 0.0
    b_diffs = []
    for key in common:
        ax, ay, az, ab = a[key]
        bx, by, bz, bb = b[key]
        dx, dy, dz = ax - bx, ay - by, az - bz
        dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        sq += dist * dist
        max_dist = max(max_dist, dist)
        if math.isfinite(ab) and math.isfinite(bb):
            b_diffs.append(abs(ab - bb))

    rmsd = math.sqrt(sq / len(common))
    mean_b_diff = (
        sum(b_diffs) / len(b_diffs)
        if b_diffs else None
    )
    max_b_diff = max(b_diffs) if b_diffs else None

    parity_pass = bool(
        same_keys
        and rmsd <= 0.05
        and max_dist <= 0.20
        and (mean_b_diff is None or mean_b_diff <= 0.10)
    )

    return {
        "resident_atom_count": len(a),
        "cli_atom_count": len(b),
        "same_atom_identity_set": same_keys,
        "common_atom_count": len(common),
        "coordinate_rmsd_angstrom": rmsd,
        "coordinate_max_delta_angstrom": max_dist,
        "mean_bfactor_abs_delta": mean_b_diff,
        "max_bfactor_abs_delta": max_b_diff,
        "resident_pdb_sha256": sha_text(a_text),
        "cli_pdb_sha256": sha_text(b_text),
        "byte_identical": a_text == b_text,
        "parity_pass": parity_pass,
    }

def save_json(path: Path, payload: Any) -> None:
    path.write_text(
        json.dumps(payload, indent=2, sort_keys=True, default=str) + "\n",
        encoding="utf-8",
    )

# ------------------------------------------------------------------
# 1. Exact frozen prerequisites.
# ------------------------------------------------------------------
r32 = load_json(R32_REPORT)
authority = load_json(AUTHORITY)

if r32.get("status") != "PASS":
    raise SmokeError("R32_NOT_PASS")
if r32.get("authority_sha256") != authority_sha:
    raise SmokeError("R32_AUTHORITY_SHA_DIFFERS")
if r32.get("worker_sha256") != worker_sha:
    raise SmokeError("R32_WORKER_SHA_DIFFERS")
if r32.get("client_sha256") != client_sha:
    raise SmokeError("R32_CLIENT_SHA_DIFFERS")
if r32.get("production_execution_allowed") is not False:
    raise SmokeError("R32_PRODUCTION_EXECUTION_UNEXPECTEDLY_ALLOWED")

if sha(AUTHORITY) != authority_sha:
    raise SmokeError("AUTHORITY_SHA_DIFFERS")
if sha(WORKER) != worker_sha:
    raise SmokeError("WORKER_SHA_DIFFERS")
if sha(CLIENT) != client_sha:
    raise SmokeError("CLIENT_SHA_DIFFERS")

if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise SmokeError("AUTHORITY_CONTRACT_DIFFERS")
if authority.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise SmokeError("AUTHORITY_PROTOCOL_DIFFERS")
if str(authority.get("gpu_contract", {}).get("physical_gpu")) != GPU_PHYSICAL:
    raise SmokeError("AUTHORITY_GPU_DIFFERS")

# Recheck all SHA-bound model cache files before any model load.
cache_files = authority.get("model_cache", {}).get("files")
if not isinstance(cache_files, list) or not cache_files:
    raise SmokeError("AUTHORITY_MODEL_CACHE_EMPTY")
for rec in cache_files:
    path = Path(rec["path"])
    if not path.is_file():
        raise SmokeError(f"MODEL_CACHE_MISSING:{path}")
    if sha(path) != rec["sha256"]:
        raise SmokeError(f"MODEL_CACHE_SHA_DIFFERS:{path}")

static_proof = static_model_load_once_proof(WORKER)
save_json(RUN_ROOT / "static_same_model_proof.json", static_proof)

# ------------------------------------------------------------------
# 2. Real GPU3 resident worker: request1 + request2 on SAME owned PID.
# ------------------------------------------------------------------
from foldbindrl.runtime.esmfold_resident_worker_client import (
    ESMFoldResidentWorkerClient,
    ESMFoldResidentWorkerConfig,
)

worker_stderr = RUN_ROOT / "resident_worker.stderr.log"
cfg = ESMFoldResidentWorkerConfig(
    project=PROJECT,
    authority=AUTHORITY,
    esmfold_python=ESMFOLD_PYTHON,
    worker_script=WORKER,
    gpu_physical=GPU_PHYSICAL,
    stderr_log=worker_stderr,
    startup_timeout_s=900.0,
    request_timeout_s=1800.0,
    close_timeout_s=60.0,
)

resident_pid = None
resident_gpu_process_evidence = []
request1 = None
request2 = None
health_after = None

with ESMFoldResidentWorkerClient(cfg) as client:
    resident_pid = client.pid
    if resident_pid is None:
        raise SmokeError("resident worker has no PID after start")

    # Runtime evidence that exact owned PID is the compute process on GPU3.
    time.sleep(1.0)
    gpu_procs = nvidia_compute_processes(GPU_PHYSICAL)
    resident_gpu_process_evidence = gpu_procs
    pid_hits = [rec for rec in gpu_procs if rec["pid"] == resident_pid]
    foreign_hits = [rec for rec in gpu_procs if rec["pid"] != resident_pid]
    if foreign_hits:
        raise SmokeError(
            "foreign GPU process appeared during resident smoke; "
            "no process will be killed: "
            + json.dumps(foreign_hits, sort_keys=True)
        )
    if not pid_hits:
        raise SmokeError(
            f"owned resident PID {resident_pid} not visible on GPU{GPU_PHYSICAL}"
        )

    request1 = client.predict_records(
        [{"record_id": "seq1_r1", "sequence": SEQ1}]
    )
    pid_after_r1 = client.pid

    request2 = client.predict_records(
        [
            {"record_id": "seq1_r2", "sequence": SEQ1},
            {"record_id": "seq2_r2", "sequence": SEQ2},
        ]
    )
    pid_after_r2 = client.pid
    health_after = client.health()
    pid_after_health = client.pid

    if not (
        resident_pid == pid_after_r1 == pid_after_r2 == pid_after_health
    ):
        raise SmokeError(
            "resident PID changed across requests: "
            + json.dumps(
                {
                    "start": resident_pid,
                    "after_r1": pid_after_r1,
                    "after_r2": pid_after_r2,
                    "after_health": pid_after_health,
                },
                sort_keys=True,
            )
        )

    if request1.get("status") != "PASS":
        raise SmokeError(f"request1 failed: {request1}")
    if request2.get("status") != "PASS":
        raise SmokeError(f"request2 failed: {request2}")
    if health_after is not True:
        raise SmokeError("resident health failed after two predict requests")

    by1 = {
        rec["record_id"]: rec["pdb_text"]
        for rec in request1.get("results", [])
    }
    by2 = {
        rec["record_id"]: rec["pdb_text"]
        for rec in request2.get("results", [])
    }

    if "seq1_r1" not in by1 or "seq1_r2" not in by2 or "seq2_r2" not in by2:
        raise SmokeError("resident response missing expected record")

    worker_seq1_r1 = by1["seq1_r1"]
    worker_seq1_r2 = by2["seq1_r2"]
    worker_seq2_r2 = by2["seq2_r2"]

    (RUN_ROOT / "resident_seq1_request1.pdb").write_text(
        worker_seq1_r1, encoding="utf-8"
    )
    (RUN_ROOT / "resident_seq1_request2.pdb").write_text(
        worker_seq1_r2, encoding="utf-8"
    )
    (RUN_ROOT / "resident_seq2_request2.pdb").write_text(
        worker_seq2_r2, encoding="utf-8"
    )

    repeat_parity = compare_pdb(worker_seq1_r1, worker_seq1_r2)
    if not repeat_parity["parity_pass"]:
        raise SmokeError(
            "same-sequence outputs differ materially across resident requests: "
            + json.dumps(repeat_parity, sort_keys=True)
        )

# Context exit closes exact owned worker.
if resident_pid is None:
    raise SmokeError("resident PID unavailable")
if not wait_pid_absent(resident_pid, 60.0):
    raise SmokeError(
        f"owned resident PID still exists after close: {resident_pid}"
    )

# Ensure GPU3 is clear before starting the old CLI parity process.
post_resident_gpu_procs = nvidia_compute_processes(GPU_PHYSICAL)
if post_resident_gpu_procs:
    raise SmokeError(
        "GPU process remains/appeared after resident close; no process will be killed: "
        + json.dumps(post_resident_gpu_procs, sort_keys=True)
    )

# ------------------------------------------------------------------
# 3. Old CLI parity on the SAME synthetic sequence, sequentially.
# ------------------------------------------------------------------
fold_source = Path(authority["source_of_truth"]["fold_source_path"])
cli_contract = parse_cli_invocation(fold_source)

fasta = RUN_ROOT / "cli_parity_seq1.fasta"
fasta.write_text(f">seq1_cli\n{SEQ1}\n", encoding="utf-8")
cli_out = RUN_ROOT / "cli_parity_out"
cli_out.mkdir(parents=True, exist_ok=True)
cli_stdout = RUN_ROOT / "cli.stdout.log"
cli_stderr = RUN_ROOT / "cli.stderr.log"

cmd = [
    str(ESMFOLD_BIN),
    str(fasta),
    cli_contract["output_flag"],
    str(cli_out),
]
env = dict(os.environ)
env["CUDA_VISIBLE_DEVICES"] = GPU_PHYSICAL
env["PYTHONUNBUFFERED"] = "1"

with cli_stdout.open("w", encoding="utf-8") as out_handle, \
        cli_stderr.open("w", encoding="utf-8") as err_handle:
    cli_proc = subprocess.run(
        cmd,
        cwd=str(PROJECT),
        env=env,
        stdout=out_handle,
        stderr=err_handle,
        text=True,
        timeout=2400.0,
    )

if cli_proc.returncode != 0:
    raise SmokeError(
        f"legacy esm-fold CLI parity run failed: rc={cli_proc.returncode}; "
        f"stderr={cli_stderr}"
    )

cli_pdbs = sorted(cli_out.rglob("*.pdb"))
if len(cli_pdbs) != 1:
    raise SmokeError(
        f"expected one CLI PDB, found {len(cli_pdbs)}: "
        + json.dumps([str(p) for p in cli_pdbs])
    )

cli_pdb = cli_pdbs[0]
cli_text = cli_pdb.read_text(encoding="utf-8", errors="strict")
resident_text = (
    RUN_ROOT / "resident_seq1_request1.pdb"
).read_text(encoding="utf-8")

cli_parity = compare_pdb(resident_text, cli_text)
save_json(RUN_ROOT / "cli_parity.json", cli_parity)

if not cli_parity["parity_pass"]:
    raise SmokeError(
        "resident worker and legacy CLI parity failed: "
        + json.dumps(cli_parity, sort_keys=True)
    )

# No CLI process should remain because subprocess.run waited for exact child.
post_cli_gpu_procs = nvidia_compute_processes(GPU_PHYSICAL)
if post_cli_gpu_procs:
    raise SmokeError(
        "GPU compute process remains after CLI parity; no process will be killed: "
        + json.dumps(post_cli_gpu_procs, sort_keys=True)
    )

# ------------------------------------------------------------------
# 4. Final smoke authority/report. Never touch checkpoint/registry/MCTS state.
# ------------------------------------------------------------------
result = {
    "stage": "120F30E_R9F_C3_R8C13_R33",
    "status": "PASS",
    "classification": (
        "REAL_GPU3_ESMFOLD_RESIDENT_WORKER_TWO_REQUEST_SAME_PID_"
        "STATIC_SINGLE_MODEL_LOAD_AND_REPEAT_SEQUENCE_RUNTIME_STABILITY_PROVEN_"
        "LEGACY_CLI_STRUCTURE_PARITY_PASS_OWNED_PROCESS_CLEANUP_PASS_"
        "READY_FOR_RUN_SCOPED_ADAPTER_BINDING_AND_TERMINAL_ONLY_INTEGRATION"
    ),
    "authority_sha256": authority_sha,
    "worker_sha256": worker_sha,
    "client_sha256": client_sha,
    "gpu_physical": GPU_PHYSICAL,
    "resident_pid": resident_pid,
    "same_pid_across_two_predict_requests": True,
    "static_same_model_multi_request_proven": True,
    "static_model_load_proof": static_proof,
    "resident_gpu_process_evidence": resident_gpu_process_evidence,
    "resident_request1_status": request1["status"],
    "resident_request2_status": request2["status"],
    "resident_health_after_two_requests": health_after,
    "repeat_sequence_parity": repeat_parity,
    "legacy_cli_command": cmd,
    "legacy_cli_pdb": str(cli_pdb),
    "legacy_cli_pdb_sha256": sha(cli_pdb),
    "resident_cli_parity": cli_parity,
    "resident_worker_closed": True,
    "gpu_clear_after_resident_close": True,
    "gpu_clear_after_cli": True,
    "external_process_killed": False,
    "broad_process_kill_used": False,
    "run_root": str(RUN_ROOT),
    "gpu_used": True,
    "esmfold_model_loaded": True,
    "esmfold_inference_executed": True,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "source_modified": False,
    "production_execution_allowed": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R34_AUDIT_AND_BIND_RUN_SCOPED_ESMFOLD_"
        "ADAPTER_TO_RESIDENT_WORKER_CLIENT_AND_MINIMAL_TERMINAL_ONLY_ENTRYPOINT"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"AUTHORITY_SHA256={authority_sha}",
        f"WORKER_SHA256={worker_sha}",
        f"CLIENT_SHA256={client_sha}",
        f"GPU_PHYSICAL={GPU_PHYSICAL}",
        f"RESIDENT_PID={resident_pid}",
        "SAME_PID_ACROSS_TWO_PREDICT_REQUESTS=true",
        "STATIC_SAME_MODEL_MULTI_REQUEST_PROVEN=true",
        f"RESIDENT_REQUEST1_STATUS={request1['status']}",
        f"RESIDENT_REQUEST2_STATUS={request2['status']}",
        "RESIDENT_HEALTH_AFTER_TWO_REQUESTS=true",
        f"REPEAT_SEQUENCE_BYTE_IDENTICAL={'true' if repeat_parity['byte_identical'] else 'false'}",
        f"REPEAT_SEQUENCE_COORD_RMSD_A={repeat_parity['coordinate_rmsd_angstrom']:.8f}",
        f"CLI_PARITY_BYTE_IDENTICAL={'true' if cli_parity['byte_identical'] else 'false'}",
        f"CLI_PARITY_COORD_RMSD_A={cli_parity['coordinate_rmsd_angstrom']:.8f}",
        f"CLI_PARITY_COORD_MAX_DELTA_A={cli_parity['coordinate_max_delta_angstrom']:.8f}",
        f"CLI_PARITY_PASS={'true' if cli_parity['parity_pass'] else 'false'}",
        "RESIDENT_WORKER_CLOSED=true",
        "GPU_CLEAR_AFTER_RESIDENT_CLOSE=true",
        "GPU_CLEAR_AFTER_CLI=true",
        "EXTERNAL_PROCESS_KILLED=false",
        "BROAD_PROCESS_KILL_USED=false",
        f"RUN_ROOT={RUN_ROOT}",
        "GPU_USED=true",
        "ESMFOLD_MODEL_LOADED=true",
        "ESMFOLD_INFERENCE_EXECUTED=true",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "SOURCE_MODIFIED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={result['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R33 FAILURE ====="
  tail -420 "$LOG"
  fail "$rc" "REAL_GPU3_ESMFOLD_RESIDENT_SMOKE_OR_CLI_PARITY_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY_SHA256|WORKER_SHA256|CLIENT_SHA256|GPU_PHYSICAL|RESIDENT_PID|SAME_PID_ACROSS_TWO_PREDICT_REQUESTS|STATIC_SAME_MODEL_MULTI_REQUEST_PROVEN|RESIDENT_REQUEST1_STATUS|RESIDENT_REQUEST2_STATUS|RESIDENT_HEALTH_AFTER_TWO_REQUESTS|REPEAT_SEQUENCE_BYTE_IDENTICAL|REPEAT_SEQUENCE_COORD_RMSD_A|CLI_PARITY_BYTE_IDENTICAL|CLI_PARITY_COORD_RMSD_A|CLI_PARITY_COORD_MAX_DELTA_A|CLI_PARITY_PASS|RESIDENT_WORKER_CLOSED|GPU_CLEAR_AFTER_RESIDENT_CLOSE|GPU_CLEAR_AFTER_CLI|EXTERNAL_PROCESS_KILLED|BROAD_PROCESS_KILL_USED|RUN_ROOT|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|SOURCE_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "RUN_ROOT=${RUN_ROOT}"
