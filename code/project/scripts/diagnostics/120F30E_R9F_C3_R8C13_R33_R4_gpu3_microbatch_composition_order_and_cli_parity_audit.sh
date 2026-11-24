#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
GPU_PHYSICAL="${GPU_PHYSICAL:-3}"

STAGE="120F30E_R9F_C3_R8C13_R33_R4"
TMP_ROOT="/tmp/a_x"

R33R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R33_R3_repeatability_parity.json"
R33R3_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R33_R3_repair_cli_fasta_flag_and_run_resident_cli_repeatability_parity.sh"
R33R3_SCRIPT_SHA="f22988c2607ebfb73c01afe060f2cc1975798582663f2793b1e1f557d7ab5fce"
R33R3_CLI_CONTRACT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R33_R3_cli_contract.json"

R32_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R32_worker_client_install.json"
AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

RUN_ROOT="${TMP_ROOT}/${STAGE}_run"
REPORT="${TMP_ROOT}/${STAGE}_microbatch_parity.json"
DETAILS="${TMP_ROOT}/${STAGE}_microbatch_parity.txt"
LOG="${TMP_ROOT}/${STAGE}_microbatch_parity.log"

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
  "$R33R3_REPORT" "$R33R3_SCRIPT" "$R33R3_CLI_CONTRACT" \
  "$R32_REPORT" "$AUTHORITY" "$WORKER" "$CLIENT" "$ESMFOLD_BIN"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"
[ -x "$ESMFOLD_PYTHON" ] || fail 120 "ESMFOLD_PYTHON_NOT_EXECUTABLE:$ESMFOLD_PYTHON"
[ -x "$ESMFOLD_BIN" ] || fail 120 "ESMFOLD_BIN_NOT_EXECUTABLE:$ESMFOLD_BIN"

sha256sum "$R33R3_SCRIPT" | grep -q "^${R33R3_SCRIPT_SHA}  " \
  || fail 120 "R33_R3_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "AUTHORITY_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"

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
  "$PROJECT" "$R33R3_REPORT" "$R33R3_CLI_CONTRACT" \
  "$R32_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$ESMFOLD_PYTHON" "$ESMFOLD_BIN" \
  "$GPU_PHYSICAL" "$RUN_ROOT" \
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import math
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

(
    _,
    project_s, r33_report_s, cli_contract_s,
    r32_report_s,
    authority_s, authority_sha,
    worker_s, worker_sha,
    client_s, client_sha,
    esmfold_python_s, esmfold_bin_s,
    gpu_physical_s, run_root_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R33_REPORT = Path(r33_report_s).resolve()
CLI_CONTRACT = Path(cli_contract_s).resolve()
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

SEQ1 = "MKTAYIAKQRQISFVKSHFSRQDILDLWQ"
SEQ2 = "GILGFVFTLTVPSERKAVWQLKQGQGAGAAA"

# This stage is a runtime-equivalence audit for terminal microbatch semantics.
# These values are NOT reward, terminal, or promotion thresholds.
CROSS_BATCH_MAX_RMSD_A = 0.10
BATCH_SHIFT_DELTA_MAX_A = 0.05
ORDER_SENSITIVITY_MAX_RMSD_A = 0.05
MEAN_BFACTOR_DELTA_MAX = 0.20

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(16 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON root not object: {path}")
    return value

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

def build_cli_command(
    contract: dict[str, Any],
    fasta: Path,
    outdir: Path,
) -> list[str]:
    cmd = [str(ESMFOLD_BIN)]

    for spec, value in (
        (contract["fasta_invocation"], fasta),
        (contract["output_invocation"], outdir),
    ):
        if spec["mode"] == "POSITIONAL":
            cmd.append(str(value))
        elif spec["mode"] == "OPTION":
            cmd.extend([spec["token"], str(value)])
        else:
            raise AuditError(f"unsupported CLI invocation: {spec}")

    return cmd

def pdb_residue_count(pdb_text: str) -> int:
    residues = set()
    for line in pdb_text.splitlines():
        if not line.startswith(("ATOM  ", "HETATM")):
            continue
        residues.add(
            (
                line[21:22].strip(),
                line[22:26].strip(),
                line[26:27].strip(),
            )
        )
    return len(residues)

def resolve_cli_outputs(
    outdir: Path,
    expected: dict[str, str],
) -> dict[str, str]:
    files = sorted(outdir.rglob("*.pdb"))
    if len(files) != len(expected):
        raise AuditError(
            f"CLI output count differs: expected {len(expected)}, got {len(files)}"
        )

    result: dict[str, str] = {}
    unused = set(files)

    # Strongest mapping: header/id in file stem.
    for record_id in expected:
        hits = [
            p for p in unused
            if p.stem == record_id or record_id in p.stem
        ]
        if len(hits) == 1:
            p = hits[0]
            result[record_id] = p.read_text(encoding="utf-8")
            unused.remove(p)

    # Fallback: residue count uniquely matches sequence length.
    for record_id, sequence in expected.items():
        if record_id in result:
            continue
        hits = []
        for p in unused:
            text = p.read_text(encoding="utf-8")
            if pdb_residue_count(text) == len(sequence):
                hits.append((p, text))
        if len(hits) != 1:
            raise AuditError(
                f"cannot uniquely map CLI PDB for {record_id}; "
                f"remaining={[str(p) for p in unused]}"
            )
        p, text = hits[0]
        result[record_id] = text
        unused.remove(p)

    return result

def atom_map(pdb_text: str) -> dict[tuple[Any, ...], tuple[float, float, float, float]]:
    out = {}
    for line in pdb_text.splitlines():
        if not line.startswith(("ATOM  ", "HETATM")):
            continue
        key = (
            line[12:16].strip(),
            line[16:17].strip(),
            line[17:20].strip(),
            line[21:22].strip(),
            line[22:26].strip(),
            line[26:27].strip(),
        )
        out[key] = (
            float(line[30:38]),
            float(line[38:46]),
            float(line[46:54]),
            float(line[60:66]) if len(line) >= 66 else float("nan"),
        )
    if not out:
        raise AuditError("PDB contains no atoms")
    return out

def compare_pdb(a_text: str, b_text: str) -> dict[str, Any]:
    a = atom_map(a_text)
    b = atom_map(b_text)
    keys_a = set(a)
    keys_b = set(b)
    common = sorted(keys_a & keys_b)
    if not common:
        raise AuditError("PDB atom sets do not overlap")

    sq = 0.0
    max_delta = 0.0
    bdiffs = []

    for key in common:
        ax, ay, az, ab = a[key]
        bx, by, bz, bb = b[key]
        dx, dy, dz = ax - bx, ay - by, az - bz
        dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        sq += dist * dist
        max_delta = max(max_delta, dist)
        if math.isfinite(ab) and math.isfinite(bb):
            bdiffs.append(abs(ab - bb))

    return {
        "same_atom_identity_set": keys_a == keys_b,
        "coordinate_rmsd_angstrom": math.sqrt(sq / len(common)),
        "coordinate_max_delta_angstrom": max_delta,
        "mean_bfactor_abs_delta":
            (sum(bdiffs) / len(bdiffs)) if bdiffs else None,
        "byte_identical": a_text == b_text,
    }

def run_cli(
    label: str,
    records: list[tuple[str, str]],
    contract: dict[str, Any],
) -> dict[str, str]:
    if not wait_gpu_clear(GPU_PHYSICAL, 60.0):
        raise AuditError(
            f"GPU not clear before CLI {label}; no process will be killed"
        )

    fasta = RUN_ROOT / f"{label}.fasta"
    with fasta.open("w", encoding="utf-8") as handle:
        for record_id, sequence in records:
            handle.write(f">{record_id}\n{sequence}\n")

    outdir = RUN_ROOT / f"{label}_out"
    outdir.mkdir(parents=True, exist_ok=True)
    cmd = build_cli_command(contract, fasta, outdir)

    env = dict(os.environ)
    env["CUDA_VISIBLE_DEVICES"] = GPU_PHYSICAL
    env["PYTHONUNBUFFERED"] = "1"

    with (
        (RUN_ROOT / f"{label}.stdout.log").open("w", encoding="utf-8") as out_handle,
        (RUN_ROOT / f"{label}.stderr.log").open("w", encoding="utf-8") as err_handle,
    ):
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
            f"legacy CLI {label} failed rc={proc.returncode}; cmd={cmd}"
        )

    outputs = resolve_cli_outputs(
        outdir,
        dict(records),
    )

    if not wait_gpu_clear(GPU_PHYSICAL, 60.0):
        raise AuditError(
            f"GPU not clear after CLI {label}; no process will be killed"
        )
    return outputs

r33 = load_json(R33_REPORT)
r32 = load_json(R32_REPORT)
authority = load_json(AUTHORITY)
contract = load_json(CLI_CONTRACT)

if r33.get("status") != "PASS":
    raise AuditError("R33_R3_NOT_PASS")
if r33.get("distributional_parity_pass") is not True:
    raise AuditError("R33_R3_DISTRIBUTIONAL_PARITY_NOT_PASS")
if r33.get("same_pid_all_resident_requests") is not True:
    raise AuditError("R33_R3_SAME_PID_NOT_PROVEN")
if r33.get("resident_self", {}).get("rmsd_max") != 0.0:
    raise AuditError("R33_R3_RESIDENT_SINGLE_SEQUENCE_NOT_EXACT_REPEATABLE")
if r33.get("cli_self", {}).get("rmsd_max") != 0.0:
    raise AuditError("R33_R3_CLI_SINGLE_SEQUENCE_NOT_EXACT_REPEATABLE")

if r32.get("status") != "PASS":
    raise AuditError("R32_NOT_PASS")
if r32.get("authority_sha256") != authority_sha:
    raise AuditError("R32_AUTHORITY_SHA_DIFFERS")
if sha(AUTHORITY) != authority_sha:
    raise AuditError("AUTHORITY_SHA_DIFFERS")
if sha(WORKER) != worker_sha:
    raise AuditError("WORKER_SHA_DIFFERS")
if sha(CLIENT) != client_sha:
    raise AuditError("CLIENT_SHA_DIFFERS")
if contract.get("status") != "PASS":
    raise AuditError("CLI_CONTRACT_NOT_PASS")
if str(authority["gpu_contract"]["physical_gpu"]) != GPU_PHYSICAL:
    raise AuditError("AUTHORITY_GPU_DIFFERS")

for rec in authority["model_cache"]["files"]:
    p = Path(rec["path"])
    if not p.is_file() or sha(p) != rec["sha256"]:
        raise AuditError(f"MODEL_CACHE_PRECHECK_FAILED:{p}")

# ------------------------------------------------------------------
# A. Resident: same worker, single -> batch -> reversed batch.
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

resident: dict[str, str] = {}

with ESMFoldResidentWorkerClient(cfg) as client:
    pid = client.pid
    if pid is None:
        raise AuditError("resident worker has no PID")

    time.sleep(1.0)
    gpu_now = nvidia_compute_processes(GPU_PHYSICAL)
    foreign = [rec for rec in gpu_now if rec["pid"] != pid]
    if foreign:
        raise AuditError(
            "foreign GPU process appeared; no process will be killed: "
            + json.dumps(foreign, sort_keys=True)
        )
    if not any(rec["pid"] == pid for rec in gpu_now):
        raise AuditError("owned resident PID not visible on GPU")

    calls = [
        (
            "single",
            [{"record_id": "seq1_single", "sequence": SEQ1}],
        ),
        (
            "batch",
            [
                {"record_id": "seq1_batch", "sequence": SEQ1},
                {"record_id": "seq2_batch", "sequence": SEQ2},
            ],
        ),
        (
            "reverse",
            [
                {"record_id": "seq2_reverse", "sequence": SEQ2},
                {"record_id": "seq1_reverse", "sequence": SEQ1},
            ],
        ),
    ]

    for label, records in calls:
        response = client.predict_records(records)
        if response.get("status") != "PASS":
            raise AuditError(
                f"resident {label} request failed: {response}"
            )
        if client.pid != pid:
            raise AuditError(
                f"resident PID changed during {label}: {pid} -> {client.pid}"
            )
        for rec in response.get("results", []):
            resident[rec["record_id"]] = rec["pdb_text"]

    if not client.health():
        raise AuditError("resident health failed")

if not wait_pid_absent(pid, 60.0):
    raise AuditError("resident PID remains after close")
if not wait_gpu_clear(GPU_PHYSICAL, 60.0):
    raise AuditError("GPU not clear after resident close")

expected_resident = {
    "seq1_single",
    "seq1_batch",
    "seq2_batch",
    "seq1_reverse",
    "seq2_reverse",
}
if set(resident) != expected_resident:
    raise AuditError(
        f"resident result keys differ: {sorted(resident)}"
    )

for record_id, pdb_text in resident.items():
    (RUN_ROOT / f"resident_{record_id}.pdb").write_text(
        pdb_text,
        encoding="utf-8",
    )

# ------------------------------------------------------------------
# B. Legacy CLI with identical single/multi/reversed composition.
# ------------------------------------------------------------------
cli_single = run_cli(
    "cli_single",
    [("seq1_single", SEQ1)],
    contract,
)
cli_batch = run_cli(
    "cli_batch",
    [("seq1_batch", SEQ1), ("seq2_batch", SEQ2)],
    contract,
)
cli_reverse = run_cli(
    "cli_reverse",
    [("seq2_reverse", SEQ2), ("seq1_reverse", SEQ1)],
    contract,
)

cli = {
    **cli_single,
    **cli_batch,
    **cli_reverse,
}

# ------------------------------------------------------------------
# C. Diagnose the original R33 ~0.09 Å shift as a batch-composition effect.
# ------------------------------------------------------------------
metrics = {
    "resident_seq1_single_vs_batch":
        compare_pdb(resident["seq1_single"], resident["seq1_batch"]),
    "cli_seq1_single_vs_batch":
        compare_pdb(cli["seq1_single"], cli["seq1_batch"]),
    "resident_seq1_batch_vs_reverse":
        compare_pdb(resident["seq1_batch"], resident["seq1_reverse"]),
    "resident_seq2_batch_vs_reverse":
        compare_pdb(resident["seq2_batch"], resident["seq2_reverse"]),
    "cli_seq1_batch_vs_reverse":
        compare_pdb(cli["seq1_batch"], cli["seq1_reverse"]),
    "cli_seq2_batch_vs_reverse":
        compare_pdb(cli["seq2_batch"], cli["seq2_reverse"]),
    "cross_seq1_single":
        compare_pdb(resident["seq1_single"], cli["seq1_single"]),
    "cross_seq1_batch":
        compare_pdb(resident["seq1_batch"], cli["seq1_batch"]),
    "cross_seq2_batch":
        compare_pdb(resident["seq2_batch"], cli["seq2_batch"]),
    "cross_seq1_reverse":
        compare_pdb(resident["seq1_reverse"], cli["seq1_reverse"]),
    "cross_seq2_reverse":
        compare_pdb(resident["seq2_reverse"], cli["seq2_reverse"]),
}

for name, metric in metrics.items():
    if metric["same_atom_identity_set"] is not True:
        raise AuditError(f"{name} changed atom identity set")

resident_shift = metrics["resident_seq1_single_vs_batch"]["coordinate_rmsd_angstrom"]
cli_shift = metrics["cli_seq1_single_vs_batch"]["coordinate_rmsd_angstrom"]
batch_shift_delta = abs(resident_shift - cli_shift)

order_metrics = [
    metrics["resident_seq1_batch_vs_reverse"],
    metrics["resident_seq2_batch_vs_reverse"],
    metrics["cli_seq1_batch_vs_reverse"],
    metrics["cli_seq2_batch_vs_reverse"],
]
order_max = max(
    row["coordinate_rmsd_angstrom"]
    for row in order_metrics
)

cross_metrics = [
    metrics["cross_seq1_single"],
    metrics["cross_seq1_batch"],
    metrics["cross_seq2_batch"],
    metrics["cross_seq1_reverse"],
    metrics["cross_seq2_reverse"],
]
cross_max = max(
    row["coordinate_rmsd_angstrom"]
    for row in cross_metrics
)
cross_bmax = max(
    (
        row["mean_bfactor_abs_delta"]
        for row in cross_metrics
        if row["mean_bfactor_abs_delta"] is not None
    ),
    default=0.0,
)

batch_composition_effect_present = bool(
    max(resident_shift, cli_shift) > 0.01
)

batch_composition_parity_pass = bool(
    batch_shift_delta <= BATCH_SHIFT_DELTA_MAX_A
)
order_parity_pass = bool(
    order_max <= ORDER_SENSITIVITY_MAX_RMSD_A
)
cross_path_parity_pass = bool(
    cross_max <= CROSS_BATCH_MAX_RMSD_A
    and cross_bmax <= MEAN_BFACTOR_DELTA_MAX
)

if not batch_composition_parity_pass:
    raise AuditError(
        "resident and legacy CLI batch-composition shifts differ: "
        + json.dumps(
            {
                "resident_shift": resident_shift,
                "cli_shift": cli_shift,
                "delta": batch_shift_delta,
            },
            sort_keys=True,
        )
    )
if not order_parity_pass:
    raise AuditError(
        "batch order sensitivity too large: "
        + json.dumps(
            {"order_max_rmsd": order_max},
            sort_keys=True,
        )
    )
if not cross_path_parity_pass:
    raise AuditError(
        "resident/CLI same-composition microbatch parity failed: "
        + json.dumps(
            {
                "cross_max_rmsd": cross_max,
                "cross_bfactor_mean_abs_max": cross_bmax,
            },
            sort_keys=True,
        )
    )

classification = (
    "REAL_GPU3_TERMINAL_MICROBATCH_SEMANTICS_VALIDATED_"
    "ORIGINAL_R33_SHIFT_ATTRIBUTED_TO_BATCH_COMPOSITION_WHEN_PRESENT_"
    "RESIDENT_AND_LEGACY_CLI_COMPOSITION_SHIFT_ORDER_SENSITIVITY_"
    "AND_SAME_COMPOSITION_OUTPUT_PARITY_PASS_READY_FOR_ADAPTER_BINDING"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R33_R4",
    "status": "PASS",
    "classification": classification,
    "r33_r3_single_sequence_repeatability_confirmed": True,
    "authority_sha256": authority_sha,
    "worker_sha256": worker_sha,
    "client_sha256": client_sha,
    "gpu_physical": GPU_PHYSICAL,
    "resident_pid": pid,
    "same_pid_single_batch_reverse_requests": True,
    "batch_composition_effect_present": batch_composition_effect_present,
    "resident_seq1_single_to_batch_rmsd_angstrom": resident_shift,
    "cli_seq1_single_to_batch_rmsd_angstrom": cli_shift,
    "batch_composition_shift_delta_angstrom": batch_shift_delta,
    "batch_composition_parity_pass": batch_composition_parity_pass,
    "order_sensitivity_max_rmsd_angstrom": order_max,
    "order_parity_pass": order_parity_pass,
    "cross_same_composition_max_rmsd_angstrom": cross_max,
    "cross_same_composition_max_mean_bfactor_abs_delta": cross_bmax,
    "cross_path_parity_pass": cross_path_parity_pass,
    "metrics": metrics,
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
        "R33_R3_SINGLE_SEQUENCE_REPEATABILITY_CONFIRMED=true",
        f"AUTHORITY_SHA256={authority_sha}",
        f"WORKER_SHA256={worker_sha}",
        f"CLIENT_SHA256={client_sha}",
        f"GPU_PHYSICAL={GPU_PHYSICAL}",
        f"RESIDENT_PID={pid}",
        "SAME_PID_SINGLE_BATCH_REVERSE_REQUESTS=true",
        f"BATCH_COMPOSITION_EFFECT_PRESENT={'true' if batch_composition_effect_present else 'false'}",
        f"RESIDENT_SEQ1_SINGLE_TO_BATCH_RMSD_A={resident_shift:.8f}",
        f"CLI_SEQ1_SINGLE_TO_BATCH_RMSD_A={cli_shift:.8f}",
        f"BATCH_COMPOSITION_SHIFT_DELTA_A={batch_shift_delta:.8f}",
        f"BATCH_COMPOSITION_PARITY_PASS={'true' if batch_composition_parity_pass else 'false'}",
        f"ORDER_SENSITIVITY_MAX_RMSD_A={order_max:.8f}",
        f"ORDER_PARITY_PASS={'true' if order_parity_pass else 'false'}",
        f"CROSS_SAME_COMPOSITION_MAX_RMSD_A={cross_max:.8f}",
        f"CROSS_SAME_COMPOSITION_MAX_MEAN_BFACTOR_ABS_DELTA={cross_bmax:.8f}",
        f"CROSS_PATH_PARITY_PASS={'true' if cross_path_parity_pass else 'false'}",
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

(RUN_ROOT / "microbatch_metrics.json").write_text(
    json.dumps(metrics, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R33_R4 FAILURE ====="
  tail -500 "$LOG"
  fail "$rc" "GPU3_TERMINAL_MICROBATCH_COMPOSITION_OR_CLI_PARITY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R33_R3_SINGLE_SEQUENCE_REPEATABILITY_CONFIRMED|AUTHORITY_SHA256|WORKER_SHA256|CLIENT_SHA256|GPU_PHYSICAL|RESIDENT_PID|SAME_PID_SINGLE_BATCH_REVERSE_REQUESTS|BATCH_COMPOSITION_EFFECT_PRESENT|RESIDENT_SEQ1_SINGLE_TO_BATCH_RMSD_A|CLI_SEQ1_SINGLE_TO_BATCH_RMSD_A|BATCH_COMPOSITION_SHIFT_DELTA_A|BATCH_COMPOSITION_PARITY_PASS|ORDER_SENSITIVITY_MAX_RMSD_A|ORDER_PARITY_PASS|CROSS_SAME_COMPOSITION_MAX_RMSD_A|CROSS_SAME_COMPOSITION_MAX_MEAN_BFACTOR_ABS_DELTA|CROSS_PATH_PARITY_PASS|RESIDENT_WORKER_CLOSED|GPU_CLEAR_AFTER_RESIDENT|GPU_CLEAR_AFTER_EACH_CLI|EXTERNAL_PROCESS_KILLED|BROAD_PROCESS_KILL_USED|RUN_ROOT|SMOKE_THRESHOLDS_ARE_NOT_MODEL_QUALITY_THRESHOLDS|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "RUN_ROOT=${RUN_ROOT}"
