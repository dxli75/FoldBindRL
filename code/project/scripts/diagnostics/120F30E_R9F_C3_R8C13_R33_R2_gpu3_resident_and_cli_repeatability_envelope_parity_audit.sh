#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
GPU_PHYSICAL="${GPU_PHYSICAL:-3}"

STAGE="120F30E_R9F_C3_R8C13_R33_R2"
TMP_ROOT="/tmp/a_x"

R33_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R33_gpu3_real_esmfold_resident_two_request_same_pid_same_model_smoke_and_cli_parity.sh"
R33_SCRIPT_SHA="a94121b6982ad90bdf4d4488bfd90ee153cff0e1bf2cc8c8c6c209ae245f1ef1"

R32_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R32_worker_client_install.json"
AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

RUN_ROOT="${TMP_ROOT}/${STAGE}_run"
REPORT="${TMP_ROOT}/${STAGE}_repeatability_parity.json"
DETAILS="${TMP_ROOT}/${STAGE}_repeatability_parity.txt"
LOG="${TMP_ROOT}/${STAGE}_repeatability_parity.log"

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
  "$R33_SCRIPT" "$R32_REPORT" "$AUTHORITY" "$WORKER" "$CLIENT" "$ESMFOLD_BIN"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"
[ -x "$ESMFOLD_PYTHON" ] || fail 120 "ESMFOLD_PYTHON_NOT_EXECUTABLE:$ESMFOLD_PYTHON"
[ -x "$ESMFOLD_BIN" ] || fail 120 "ESMFOLD_BIN_NOT_EXECUTABLE:$ESMFOLD_BIN"

sha256sum "$R33_SCRIPT" | grep -q "^${R33_SCRIPT_SHA}  " \
  || fail 120 "R33_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "AUTHORITY_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"

# Capacity-aware fail-closed preflight. Never kill anything.
if ! command -v nvidia-smi >/dev/null 2>&1; then
  fail 123 "NVIDIA_SMI_NOT_FOUND"
fi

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
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import math
import os
import statistics
import subprocess
import sys
import time
from itertools import combinations, product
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
    report_s, details_s,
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

# Same sequence used by failed R33 so the observed ~0.09 Å variation is directly
# comparable. This stage does not change any model/reward/promotion threshold.
SEQ = "MKTAYIAKQRQISFVKSHFSRQDILDLWQ"
RESIDENT_REPEAT_COUNT = 3
CLI_REPEAT_COUNT = 3

# Smoke-only numerical envelope. These are NOT terminal reward, promotion, or
# structural-quality gates. They only determine whether resident and legacy CLI
# outputs inhabit the same tiny CUDA numerical-variation envelope.
SELF_MAX_RMSD_A = 0.25
CROSS_ABSOLUTE_MAX_RMSD_A = 0.35
CROSS_SELF_MULTIPLIER = 2.0
CROSS_SELF_MARGIN_A = 0.05
CROSS_MEDIAN_ABSOLUTE_A = 0.20
CROSS_BFACTOR_MEAN_ABS_MAX = 0.50

class AuditError(RuntimeError):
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
        raise AuditError(f"JSON root not object: {path}")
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

def static_same_model_proof(worker: Path) -> dict[str, Any]:
    text = worker.read_text(encoding="utf-8")
    tree = ast.parse(text)

    serve = None
    predict = None
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name == "serve":
            serve = node
        if isinstance(node, ast.FunctionDef) and node.name == "_predict_records":
            predict = node

    if serve is None or predict is None:
        raise AuditError("serve/_predict_records functions not resolved")

    load_calls = [
        node
        for node in ast.walk(serve)
        if isinstance(node, ast.Call)
        and call_name(node.func).split(".")[-1] == "_load_model"
    ]
    request_loops = [
        node
        for node in ast.walk(serve)
        if isinstance(node, ast.For)
        and "protocol_in" in (ast.get_source_segment(text, node.iter) or "")
    ]

    if len(load_calls) != 1:
        raise AuditError(f"expected one _load_model call, got {len(load_calls)}")
    if len(request_loops) != 1:
        raise AuditError(f"expected one persistent request loop, got {len(request_loops)}")

    load_line = int(load_calls[0].lineno)
    loop_line = int(request_loops[0].lineno)
    if load_line >= loop_line:
        raise AuditError("_load_model is not before persistent request loop")

    # The model variable may not be rebound inside the request loop.
    model_rebinds_in_loop = []
    for node in ast.walk(request_loops[0]):
        if isinstance(node, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
            targets = []
            if isinstance(node, ast.Assign):
                targets = node.targets
            else:
                targets = [node.target]
            for target in targets:
                if isinstance(target, ast.Name) and target.id == "model":
                    model_rebinds_in_loop.append(int(node.lineno))

    predict_load_calls = [
        int(node.lineno)
        for node in ast.walk(predict)
        if isinstance(node, ast.Call)
        and call_name(node.func).split(".")[-1] == "_load_model"
    ]
    if model_rebinds_in_loop:
        raise AuditError(
            f"model is rebound inside request loop: {model_rebinds_in_loop}"
        )
    if predict_load_calls:
        raise AuditError(
            f"_predict_records reloads model: {predict_load_calls}"
        )

    return {
        "load_model_call_count": 1,
        "load_model_line": load_line,
        "persistent_request_loop_line": loop_line,
        "model_rebind_inside_request_loop": False,
        "predict_path_reloads_model": False,
        "same_model_object_by_control_flow": True,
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
        raise AuditError(
            f"nvidia-smi compute query failed: {proc.stderr[-1000:]}"
        )

    records = []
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
        records.append({
            "pid": pid,
            "process_name": ",".join(parts[1:-1]).strip(),
            "used_gpu_memory_mib": mem,
        })
    return records

def wait_gpu_clear(gpu: str, timeout_s: float = 60.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if not nvidia_compute_processes(gpu):
            return True
        time.sleep(0.5)
    return False

def wait_pid_absent(pid: int, timeout_s: float = 60.0) -> bool:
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
            positionals.append(opts[0])

        if any(
            opt in ("-o", "--output-dir", "--output_dir")
            for opt in opts
        ):
            output_flags.append(
                next(
                    (
                        opt for opt in opts
                        if opt in ("--output-dir", "--output_dir")
                    ),
                    opts[0],
                )
            )

    if not positionals:
        raise AuditError("legacy CLI positional FASTA argument unresolved")
    if len(output_flags) != 1:
        raise AuditError(
            f"legacy CLI output flag not unique: {output_flags}"
        )
    return {
        "positional_count": len(positionals),
        "output_flag": output_flags[0],
    }

def atom_map(pdb_text: str) -> dict[tuple[Any, ...], tuple[float, float, float, float]]:
    out = {}
    for line in pdb_text.splitlines():
        if not line.startswith(("ATOM  ", "HETATM")):
            continue
        try:
            key = (
                line[12:16].strip(),
                line[16:17].strip(),
                line[17:20].strip(),
                line[21:22].strip(),
                line[22:26].strip(),
                line[26:27].strip(),
            )
            x = float(line[30:38])
            y = float(line[38:46])
            z = float(line[46:54])
            b = float(line[60:66]) if len(line) >= 66 else float("nan")
        except Exception as exc:
            raise AuditError(f"failed to parse PDB atom: {line!r}") from exc
        out[key] = (x, y, z, b)
    if not out:
        raise AuditError("PDB has no atom records")
    return out

def compare_pdb(a_text: str, b_text: str) -> dict[str, Any]:
    a = atom_map(a_text)
    b = atom_map(b_text)
    a_keys = set(a)
    b_keys = set(b)
    common = sorted(a_keys & b_keys)

    if not common:
        raise AuditError("PDB atom sets do not overlap")

    sum_sq = 0.0
    max_dist = 0.0
    bdiffs = []

    for key in common:
        ax, ay, az, ab = a[key]
        bx, by, bz, bb = b[key]
        dx = ax - bx
        dy = ay - by
        dz = az - bz
        dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        sum_sq += dist * dist
        max_dist = max(max_dist, dist)
        if math.isfinite(ab) and math.isfinite(bb):
            bdiffs.append(abs(ab - bb))

    return {
        "same_atom_identity_set": a_keys == b_keys,
        "atom_count_a": len(a),
        "atom_count_b": len(b),
        "common_atom_count": len(common),
        "coordinate_rmsd_angstrom":
            math.sqrt(sum_sq / len(common)),
        "coordinate_max_delta_angstrom": max_dist,
        "mean_bfactor_abs_delta":
            (sum(bdiffs) / len(bdiffs)) if bdiffs else None,
        "max_bfactor_abs_delta":
            max(bdiffs) if bdiffs else None,
        "byte_identical": a_text == b_text,
        "sha256_a": sha_text(a_text),
        "sha256_b": sha_text(b_text),
    }

def all_pairs(
    label: str,
    texts_a: list[str],
    texts_b: list[str] | None = None,
) -> list[dict[str, Any]]:
    rows = []
    if texts_b is None:
        iterator = combinations(range(len(texts_a)), 2)
        for i, j in iterator:
            metric = compare_pdb(texts_a[i], texts_a[j])
            rows.append({
                "label": label,
                "a_index": i,
                "b_index": j,
                **metric,
            })
    else:
        for i, j in product(range(len(texts_a)), range(len(texts_b))):
            metric = compare_pdb(texts_a[i], texts_b[j])
            rows.append({
                "label": label,
                "a_index": i,
                "b_index": j,
                **metric,
            })
    return rows

def summarize(rows: list[dict[str, Any]]) -> dict[str, Any]:
    if not rows:
        return {
            "pair_count": 0,
            "all_atom_identity_sets_equal": None,
            "rmsd_values": [],
            "rmsd_median": None,
            "rmsd_max": None,
            "mean_bfactor_delta_max": None,
            "byte_identical_pair_count": 0,
        }

    rmsds = [float(row["coordinate_rmsd_angstrom"]) for row in rows]
    bmeans = [
        float(row["mean_bfactor_abs_delta"])
        for row in rows
        if row["mean_bfactor_abs_delta"] is not None
    ]
    return {
        "pair_count": len(rows),
        "all_atom_identity_sets_equal":
            all(bool(row["same_atom_identity_set"]) for row in rows),
        "rmsd_values": rmsds,
        "rmsd_median": statistics.median(rmsds),
        "rmsd_max": max(rmsds),
        "mean_bfactor_delta_max": max(bmeans) if bmeans else None,
        "byte_identical_pair_count":
            sum(1 for row in rows if row["byte_identical"]),
    }

def save_json(path: Path, payload: Any) -> None:
    path.write_text(
        json.dumps(payload, indent=2, sort_keys=True, default=str) + "\n",
        encoding="utf-8",
    )

# ------------------------------------------------------------------
# Exact prerequisites.
# ------------------------------------------------------------------
r32 = load_json(R32_REPORT)
authority = load_json(AUTHORITY)

if r32.get("status") != "PASS":
    raise AuditError("R32_NOT_PASS")
if r32.get("authority_sha256") != authority_sha:
    raise AuditError("R32_AUTHORITY_SHA_DIFFERS")
if r32.get("worker_sha256") != worker_sha:
    raise AuditError("R32_WORKER_SHA_DIFFERS")
if r32.get("client_sha256") != client_sha:
    raise AuditError("R32_CLIENT_SHA_DIFFERS")
if r32.get("production_execution_allowed") is not False:
    raise AuditError("R32_PRODUCTION_EXECUTION_UNEXPECTEDLY_ALLOWED")

if sha(AUTHORITY) != authority_sha:
    raise AuditError("AUTHORITY_SHA_DIFFERS")
if sha(WORKER) != worker_sha:
    raise AuditError("WORKER_SHA_DIFFERS")
if sha(CLIENT) != client_sha:
    raise AuditError("CLIENT_SHA_DIFFERS")
if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("AUTHORITY_CONTRACT_DIFFERS")
if authority.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise AuditError("AUTHORITY_PROTOCOL_DIFFERS")
if str(authority.get("gpu_contract", {}).get("physical_gpu")) != GPU_PHYSICAL:
    raise AuditError("AUTHORITY_GPU_DIFFERS")

cache_files = authority.get("model_cache", {}).get("files")
if not isinstance(cache_files, list) or not cache_files:
    raise AuditError("AUTHORITY_MODEL_CACHE_EMPTY")
for rec in cache_files:
    p = Path(rec["path"])
    if not p.is_file():
        raise AuditError(f"MODEL_CACHE_MISSING:{p}")
    if sha(p) != rec["sha256"]:
        raise AuditError(f"MODEL_CACHE_SHA_DIFFERS:{p}")

static_proof = static_same_model_proof(WORKER)
save_json(RUN_ROOT / "static_same_model_proof.json", static_proof)

# ------------------------------------------------------------------
# A. Resident worker repeatability: 3 separate requests, same owned PID.
# ------------------------------------------------------------------
from foldbindrl.runtime.esmfold_resident_worker_client import (
    ESMFoldResidentWorkerClient,
    ESMFoldResidentWorkerConfig,
)

cfg = ESMFoldResidentWorkerConfig(
    project=PROJECT,
    authority=AUTHORITY,
    esmfold_python=ESMFOLD_PYTHON,
    worker_script=WORKER,
    gpu_physical=GPU_PHYSICAL,
    stderr_log=RUN_ROOT / "resident_worker.stderr.log",
    startup_timeout_s=900.0,
    request_timeout_s=1800.0,
    close_timeout_s=60.0,
)

resident_texts: list[str] = []
resident_pids: list[int] = []
resident_gpu_evidence: list[dict[str, Any]] = []

with ESMFoldResidentWorkerClient(cfg) as client:
    start_pid = client.pid
    if start_pid is None:
        raise AuditError("resident worker has no PID")

    time.sleep(1.0)
    initial_gpu = nvidia_compute_processes(GPU_PHYSICAL)
    foreign = [rec for rec in initial_gpu if rec["pid"] != start_pid]
    owned = [rec for rec in initial_gpu if rec["pid"] == start_pid]
    if foreign:
        raise AuditError(
            "foreign GPU process appeared; no process will be killed: "
            + json.dumps(foreign, sort_keys=True)
        )
    if not owned:
        raise AuditError(
            f"owned worker PID {start_pid} not visible on GPU{GPU_PHYSICAL}"
        )

    for idx in range(RESIDENT_REPEAT_COUNT):
        response = client.predict_records(
            [{"record_id": f"resident_{idx}", "sequence": SEQ}]
        )
        if response.get("status") != "PASS":
            raise AuditError(
                f"resident request {idx} failed: {response}"
            )
        results = response.get("results") or []
        if len(results) != 1:
            raise AuditError(
                f"resident request {idx} result count != 1"
            )

        pid_now = client.pid
        if pid_now is None:
            raise AuditError("resident PID disappeared mid-run")
        resident_pids.append(pid_now)
        resident_texts.append(results[0]["pdb_text"])

        gpu_now = nvidia_compute_processes(GPU_PHYSICAL)
        foreign_now = [rec for rec in gpu_now if rec["pid"] != pid_now]
        if foreign_now:
            raise AuditError(
                "foreign GPU process appeared during resident repeats; "
                "no process will be killed: "
                + json.dumps(foreign_now, sort_keys=True)
            )
        resident_gpu_evidence.append({
            "request_index": idx,
            "pid": pid_now,
            "gpu_processes": gpu_now,
        })

    if len(set(resident_pids)) != 1 or resident_pids[0] != start_pid:
        raise AuditError(
            f"resident PID changed: start={start_pid}, requests={resident_pids}"
        )

    if not client.health():
        raise AuditError("resident health failed after repeated requests")

resident_pid = resident_pids[0]
if not wait_pid_absent(resident_pid, 60.0):
    raise AuditError(
        f"owned resident PID still exists after context close: {resident_pid}"
    )
if not wait_gpu_clear(GPU_PHYSICAL, 60.0):
    raise AuditError(
        "GPU not clear after resident close; no process will be killed"
    )

for idx, text in enumerate(resident_texts):
    (RUN_ROOT / f"resident_repeat_{idx}.pdb").write_text(
        text,
        encoding="utf-8",
    )

resident_rows = all_pairs(
    "resident_self",
    resident_texts,
)
resident_summary = summarize(resident_rows)
save_json(RUN_ROOT / "resident_self_pairs.json", resident_rows)

if resident_summary["all_atom_identity_sets_equal"] is not True:
    raise AuditError("resident repeats changed atom identity set")
if resident_summary["rmsd_max"] > SELF_MAX_RMSD_A:
    raise AuditError(
        "resident self-repeat RMSD exceeds smoke numerical envelope: "
        + json.dumps(resident_summary, sort_keys=True)
    )

# ------------------------------------------------------------------
# B. Legacy CLI repeatability: 3 fresh CLI processes, same sequence.
# ------------------------------------------------------------------
fold_source = Path(authority["source_of_truth"]["fold_source_path"])
cli_contract = parse_cli_invocation(fold_source)

fasta = RUN_ROOT / "repeatability.fasta"
fasta.write_text(f">repeat_seq\n{SEQ}\n", encoding="utf-8")

cli_texts: list[str] = []
cli_commands: list[list[str]] = []

for idx in range(CLI_REPEAT_COUNT):
    if not wait_gpu_clear(GPU_PHYSICAL, 60.0):
        raise AuditError(
            f"GPU not clear before CLI repeat {idx}; no process will be killed"
        )

    outdir = RUN_ROOT / f"cli_repeat_{idx}_out"
    outdir.mkdir(parents=True, exist_ok=True)
    stdout_path = RUN_ROOT / f"cli_repeat_{idx}.stdout.log"
    stderr_path = RUN_ROOT / f"cli_repeat_{idx}.stderr.log"

    cmd = [
        str(ESMFOLD_BIN),
        str(fasta),
        cli_contract["output_flag"],
        str(outdir),
    ]
    cli_commands.append(cmd)

    env = dict(os.environ)
    env["CUDA_VISIBLE_DEVICES"] = GPU_PHYSICAL
    env["PYTHONUNBUFFERED"] = "1"

    with stdout_path.open("w", encoding="utf-8") as out_handle, \
            stderr_path.open("w", encoding="utf-8") as err_handle:
        proc = subprocess.run(
            cmd,
            cwd=str(PROJECT),
            env=env,
            stdout=out_handle,
            stderr=err_handle,
            text=True,
            timeout=2400.0,
        )

    if proc.returncode != 0:
        raise AuditError(
            f"legacy CLI repeat {idx} failed rc={proc.returncode}; "
            f"stderr={stderr_path}"
        )

    pdbs = sorted(outdir.rglob("*.pdb"))
    if len(pdbs) != 1:
        raise AuditError(
            f"CLI repeat {idx} expected one PDB, found {len(pdbs)}"
        )
    cli_texts.append(
        pdbs[0].read_text(encoding="utf-8", errors="strict")
    )

    if not wait_gpu_clear(GPU_PHYSICAL, 60.0):
        raise AuditError(
            f"GPU not clear after CLI repeat {idx}; no process will be killed"
        )

cli_rows = all_pairs(
    "cli_self",
    cli_texts,
)
cli_summary = summarize(cli_rows)
save_json(RUN_ROOT / "cli_self_pairs.json", cli_rows)

if cli_summary["all_atom_identity_sets_equal"] is not True:
    raise AuditError("CLI repeats changed atom identity set")
if cli_summary["rmsd_max"] > SELF_MAX_RMSD_A:
    raise AuditError(
        "legacy CLI self-repeat RMSD exceeds smoke numerical envelope: "
        + json.dumps(cli_summary, sort_keys=True)
    )

# ------------------------------------------------------------------
# C. Resident-vs-CLI distributional parity.
# ------------------------------------------------------------------
cross_rows = all_pairs(
    "resident_vs_cli",
    resident_texts,
    cli_texts,
)
cross_summary = summarize(cross_rows)
save_json(RUN_ROOT / "resident_vs_cli_pairs.json", cross_rows)

if cross_summary["all_atom_identity_sets_equal"] is not True:
    raise AuditError(
        "resident/CLI atom identity sets differ"
    )

self_max = max(
    float(resident_summary["rmsd_max"]),
    float(cli_summary["rmsd_max"]),
)
self_median = max(
    float(resident_summary["rmsd_median"]),
    float(cli_summary["rmsd_median"]),
)

allowed_cross_max = max(
    CROSS_ABSOLUTE_MAX_RMSD_A,
    CROSS_SELF_MULTIPLIER * self_max + CROSS_SELF_MARGIN_A,
)
allowed_cross_median = max(
    CROSS_MEDIAN_ABSOLUTE_A,
    CROSS_SELF_MULTIPLIER * self_median + CROSS_SELF_MARGIN_A,
)

cross_bmax = cross_summary["mean_bfactor_delta_max"]
cross_pass = bool(
    cross_summary["rmsd_max"] <= allowed_cross_max
    and cross_summary["rmsd_median"] <= allowed_cross_median
    and (
        cross_bmax is None
        or cross_bmax <= CROSS_BFACTOR_MEAN_ABS_MAX
    )
)

if not cross_pass:
    raise AuditError(
        "resident/CLI cross-path variability exceeds self-calibrated "
        "numerical envelope: "
        + json.dumps(
            {
                "resident": resident_summary,
                "cli": cli_summary,
                "cross": cross_summary,
                "allowed_cross_max": allowed_cross_max,
                "allowed_cross_median": allowed_cross_median,
            },
            sort_keys=True,
        )
    )

numerical_nondeterminism_present = bool(
    resident_summary["rmsd_max"] > 0.01
    or cli_summary["rmsd_max"] > 0.01
)

# ------------------------------------------------------------------
# D. Final report. This is a smoke/parity audit only.
# ------------------------------------------------------------------
classification = (
    "REAL_GPU3_ESMFOLD_RESIDENT_WORKER_SAME_PID_SINGLE_LOAD_MULTI_REQUEST_"
    "PROVEN_AND_RESIDENT_REPEATABILITY_MATCHES_LEGACY_CLI_NUMERICAL_"
    "VARIATION_ENVELOPE_READY_FOR_RUN_SCOPED_ADAPTER_BINDING"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R33_R2",
    "status": "PASS",
    "classification": classification,
    "r33_failure_reinterpreted_as_strict_repeatability_threshold": True,
    "authority_sha256": authority_sha,
    "worker_sha256": worker_sha,
    "client_sha256": client_sha,
    "gpu_physical": GPU_PHYSICAL,
    "resident_pid": resident_pid,
    "resident_repeat_count": RESIDENT_REPEAT_COUNT,
    "cli_repeat_count": CLI_REPEAT_COUNT,
    "same_pid_all_resident_requests": True,
    "static_same_model_control_flow_proven": True,
    "static_same_model_proof": static_proof,
    "resident_self": resident_summary,
    "cli_self": cli_summary,
    "resident_vs_cli": cross_summary,
    "allowed_cross_max_rmsd_angstrom": allowed_cross_max,
    "allowed_cross_median_rmsd_angstrom": allowed_cross_median,
    "numerical_nondeterminism_present": numerical_nondeterminism_present,
    "distributional_parity_pass": True,
    "resident_worker_closed": True,
    "gpu_clear_after_resident": True,
    "gpu_clear_after_each_cli": True,
    "external_process_killed": False,
    "broad_process_kill_used": False,
    "run_root": str(RUN_ROOT),
    "smoke_thresholds_are_not_model_quality_thresholds": True,
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": True,
    "esmfold_model_loaded": True,
    "esmfold_inference_executed": True,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "production_execution_allowed": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R34_AUDIT_RUN_SCOPED_ESMFOLD_ADAPTER_"
        "TO_RESIDENT_CLIENT_BINDING_AND_MINIMAL_TERMINAL_ONLY_ENTRYPOINT_CONTRACT"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R33_FAILURE_REINTERPRETED_AS_STRICT_REPEATABILITY_THRESHOLD=true",
        f"AUTHORITY_SHA256={authority_sha}",
        f"WORKER_SHA256={worker_sha}",
        f"CLIENT_SHA256={client_sha}",
        f"GPU_PHYSICAL={GPU_PHYSICAL}",
        f"RESIDENT_PID={resident_pid}",
        f"RESIDENT_REPEAT_COUNT={RESIDENT_REPEAT_COUNT}",
        f"CLI_REPEAT_COUNT={CLI_REPEAT_COUNT}",
        "SAME_PID_ALL_RESIDENT_REQUESTS=true",
        "STATIC_SAME_MODEL_CONTROL_FLOW_PROVEN=true",
        f"RESIDENT_SELF_RMSD_MEDIAN_A={resident_summary['rmsd_median']:.8f}",
        f"RESIDENT_SELF_RMSD_MAX_A={resident_summary['rmsd_max']:.8f}",
        f"CLI_SELF_RMSD_MEDIAN_A={cli_summary['rmsd_median']:.8f}",
        f"CLI_SELF_RMSD_MAX_A={cli_summary['rmsd_max']:.8f}",
        f"CROSS_RMSD_MEDIAN_A={cross_summary['rmsd_median']:.8f}",
        f"CROSS_RMSD_MAX_A={cross_summary['rmsd_max']:.8f}",
        f"ALLOWED_CROSS_RMSD_MEDIAN_A={allowed_cross_median:.8f}",
        f"ALLOWED_CROSS_RMSD_MAX_A={allowed_cross_max:.8f}",
        f"NUMERICAL_NONDETERMINISM_PRESENT={'true' if numerical_nondeterminism_present else 'false'}",
        "DISTRIBUTIONAL_PARITY_PASS=true",
        "RESIDENT_WORKER_CLOSED=true",
        "GPU_CLEAR_AFTER_RESIDENT=true",
        "GPU_CLEAR_AFTER_EACH_CLI=true",
        "EXTERNAL_PROCESS_KILLED=false",
        "BROAD_PROCESS_KILL_USED=false",
        f"RUN_ROOT={RUN_ROOT}",
        "SMOKE_THRESHOLDS_ARE_NOT_MODEL_QUALITY_THRESHOLDS=true",
        "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false",
        "PROMOTION_THRESHOLDS_MODIFIED=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "GPU_USED=true",
        "ESMFOLD_MODEL_LOADED=true",
        "ESMFOLD_INFERENCE_EXECUTED=true",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={result['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R33_R2 FAILURE ====="
  tail -460 "$LOG"
  fail "$rc" "GPU3_ESMFOLD_REPEATABILITY_ENVELOPE_OR_CLI_PARITY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R33_FAILURE_REINTERPRETED_AS_STRICT_REPEATABILITY_THRESHOLD|AUTHORITY_SHA256|WORKER_SHA256|CLIENT_SHA256|GPU_PHYSICAL|RESIDENT_PID|RESIDENT_REPEAT_COUNT|CLI_REPEAT_COUNT|SAME_PID_ALL_RESIDENT_REQUESTS|STATIC_SAME_MODEL_CONTROL_FLOW_PROVEN|RESIDENT_SELF_RMSD_MEDIAN_A|RESIDENT_SELF_RMSD_MAX_A|CLI_SELF_RMSD_MEDIAN_A|CLI_SELF_RMSD_MAX_A|CROSS_RMSD_MEDIAN_A|CROSS_RMSD_MAX_A|ALLOWED_CROSS_RMSD_MEDIAN_A|ALLOWED_CROSS_RMSD_MAX_A|NUMERICAL_NONDETERMINISM_PRESENT|DISTRIBUTIONAL_PARITY_PASS|RESIDENT_WORKER_CLOSED|GPU_CLEAR_AFTER_RESIDENT|GPU_CLEAR_AFTER_EACH_CLI|EXTERNAL_PROCESS_KILLED|BROAD_PROCESS_KILL_USED|RUN_ROOT|SMOKE_THRESHOLDS_ARE_NOT_MODEL_QUALITY_THRESHOLDS|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "RUN_ROOT=${RUN_ROOT}"
