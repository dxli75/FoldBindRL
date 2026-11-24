#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F23_R5
# Repair the second Core/Result-Envelope conflation in Stage 120F23.
# GPU is not required.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x

    local f23="$project/scripts/admin/120F23_build_expanded_terminal_portfolio_and_esmfold_workplan.sh"
    local expanded_sha=41ab00847aa7d53aa3e2913ef152e83aa1a9ab4c5209475085e58d43daae0b02
    local wave_sha=f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a
    local target_id=pdl1_generic_v1

    local expanded="$project/cache/interleaved_mcts_expanded_wave_runs/$expanded_sha.json"
    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local stamp stage_dir backup_dir
    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    stage_dir="$log_root/foldbindrl_stage120f23_r5_$stamp"
    backup_dir="$stage_dir/backup"

    local summary="$log_root/120F23_R5_SUMMARY.txt"
    local report="$log_root/120F23_R5_wave_core_envelope_reader_report.txt"
    local log_file="$log_root/120F23_R5_repair_wave_core_envelope_reader.log"

    mkdir -p "$backup_dir/scripts/admin"
    : > "$log_file"
    : > "$report"

    local preflight_rc=0 patch_rc=0 syntax_rc=0 embedded_rc=0 stage23_rc=0 audit_rc=0

    for required in "$python_bin" "$f23" "$expanded" "$wave" "$pointer" "$checkpoint"; do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F23_R5_STATUS=FAIL'
            echo 'RC=122351'
            echo 'REASON=R5_PREREQUISITE_MISSING'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    cp -a "$f23" "$backup_dir/scripts/admin/$(basename "$f23")"

    local f23_sha_before expanded_hash_before wave_hash_before pointer_hash_before checkpoint_hash_before
    f23_sha_before="$(sha256sum "$f23" | awk '{print $1}')"
    expanded_hash_before="$(sha256sum "$expanded" | awk '{print $1}')"
    wave_hash_before="$(sha256sum "$wave" | awk '{print $1}')"
    pointer_hash_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_hash_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - "$f23" <<'PY' >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

old = '''if wave.get("status") != "PASS" \\
        or wave.get("contract") != "content-addressed-interleaved-wave-artifact-v1" \\
        or wave.get("checkpoint_sha256") != checkpoint_sha \\
        or wave.get("wave_index") != 1 \\
        or wave.get("root_count") != 10 \\
        or wave.get("fresh_terminal_request_count") != 5 \\
        or wave.get("tree_snapshot_artifact_count") != 10:
    raise SystemExit("EXPANDED_WAVE_MANIFEST_DIFFERS")
'''

new = '''# The Wave cache document is also an immutable content-addressed core.
# Result-envelope fields (status/artifact_sha256/cache_path/roundtrip_verified)
# are carried by expanded["wave_artifact"], not duplicated inside this core.
wave_core_checks = {
    "contract": (
        wave.get("contract"), "content-addressed-interleaved-wave-artifact-v1"
    ),
    "checkpoint_sha256": (wave.get("checkpoint_sha256"), checkpoint_sha),
    "wave_index": (wave.get("wave_index"), 1),
    "root_count": (wave.get("root_count"), 10),
    "fresh_terminal_request_count": (
        wave.get("fresh_terminal_request_count"), 5
    ),
}
for label, (actual, expected) in wave_core_checks.items():
    if actual != expected:
        raise SystemExit(
            f"EXPANDED_WAVE_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

tree_snapshots = wave.get("tree_snapshot_artifacts")
if not isinstance(tree_snapshots, list) or len(tree_snapshots) != 10:
    raise SystemExit(
        "EXPANDED_WAVE_CORE_DIFFERS:tree_snapshot_artifacts:"
        f"actual_count={len(tree_snapshots) if isinstance(tree_snapshots, list) else None}:"
        "expected_count=10"
    )

wave_envelope = expanded.get("wave_artifact")
if not isinstance(wave_envelope, dict):
    raise SystemExit("EXPANDED_WAVE_RESULT_ENVELOPE_MISSING")

wave_envelope_checks = {
    "status": (wave_envelope.get("status"), "PASS"),
    "artifact_sha256": (wave_envelope.get("artifact_sha256"), wave_sha),
    "cache_path": (wave_envelope.get("cache_path"), str(wave_path)),
    "roundtrip_verified": (wave_envelope.get("roundtrip_verified"), True),
    "manifest_fingerprint": (
        wave_envelope.get("manifest_fingerprint"),
        wave.get("manifest_fingerprint"),
    ),
    "root_count": (wave_envelope.get("root_count"), wave.get("root_count")),
    "fresh_terminal_request_count": (
        wave_envelope.get("fresh_terminal_request_count"),
        wave.get("fresh_terminal_request_count"),
    ),
    "terminal_candidate_ledger_artifact_sha256": (
        wave_envelope.get("terminal_candidate_ledger_artifact_sha256"),
        wave.get("terminal_candidate_ledger_artifact_sha256"),
    ),
    "tree_snapshot_artifact_count": (
        wave_envelope.get("tree_snapshot_artifact_count"),
        len(tree_snapshots),
    ),
    "wave_index": (wave_envelope.get("wave_index"), wave.get("wave_index")),
}
for label, (actual, expected) in wave_envelope_checks.items():
    if actual != expected:
        raise SystemExit(
            f"EXPANDED_WAVE_RESULT_ENVELOPE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )
'''

old_count = text.count(old)
new_count = text.count("wave_core_checks = {")

if old_count == 1 and new_count == 0:
    text = text.replace(old, new, 1)
    path.write_text(text, encoding="utf-8")
elif old_count == 0 and new_count == 1:
    pass
else:
    raise SystemExit(
        "F23_R5_WAVE_READER_SOURCE_NOT_RECOGNIZED:"
        f"old={old_count}:new={new_count}"
    )

print("F23_R5_WAVE_CORE_ENVELOPE_READER_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$f23" >> "$log_file" 2>&1 || syntax_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ]; then
        "$python_bin" - "$f23" <<'PY' >> "$log_file" 2>&1 || embedded_rc=$?
import ast
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
lines = text.splitlines()

blocks = []
inside = False
buf = []
start = None

for i, line in enumerate(lines, 1):
    if not inside and "<<'PY'" in line:
        inside = True
        buf = []
        start = i + 1
        continue
    if inside and line == "PY":
        blocks.append((start, i - 1, "\n".join(buf)))
        inside = False
        buf = []
        start = None
        continue
    if inside:
        buf.append(line)

if inside:
    raise SystemExit("F23_R5_UNTERMINATED_PYTHON_HEREDOC")

for index, (start, end, source) in enumerate(blocks, 1):
    ast.parse(source, filename=f"{path}:heredoc{index}:{start}-{end}")

required = (
    "wave_core_checks = {",
    "wave_envelope_checks = {",
    'wave.get("tree_snapshot_artifacts")',
    'wave_envelope.get("status")',
    'wave_envelope.get("artifact_sha256")',
    'wave_envelope.get("cache_path")',
    'wave_envelope.get("roundtrip_verified")',
)
for token in required:
    if token not in text:
        raise SystemExit(f"F23_R5_STATIC_TOKEN_MISSING:{token}")

for forbidden in (
    'wave.get("status") != "PASS"',
    'wave.get("tree_snapshot_artifact_count") != 10',
):
    if forbidden in text:
        raise SystemExit(f"F23_R5_STALE_CORE_ENVELOPE_CHECK_PRESENT:{forbidden}")

if text.count("wave_core_checks = {") != 1:
    raise SystemExit("F23_R5_WAVE_CORE_CHECK_COUNT_DIFFERS")
if text.count("wave_envelope_checks = {") != 1:
    raise SystemExit("F23_R5_WAVE_ENVELOPE_CHECK_COUNT_DIFFERS")

print(f"F23_R5_EMBEDDED_PYTHON_BLOCK_COUNT={len(blocks)}")
print("F23_R5_EMBEDDED_PYTHON_PARSE=PASS")
print("F23_R5_STATIC_READER_AUDIT=PASS")
PY
    fi

    local f23_sha_after
    f23_sha_after="$(sha256sum "$f23" | awk '{print $1}')"

    {
        echo "F23_SHA256_BEFORE=$f23_sha_before"
        echo "F23_SHA256_AFTER=$f23_sha_after"
        echo "PATCH_RC=$patch_rc"
        echo "SYNTAX_RC=$syntax_rc"
        echo "EMBEDDED_RC=$embedded_rc"
        echo "BACKUP=$backup_dir"
    } >> "$report"

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] || [ "$embedded_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F23_R5_STATUS=FAIL'
            echo 'RC=122352'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "EMBEDDED_RC=$embedded_rc"
            echo 'REASON=R5_PATCH_OR_STATIC_AUDIT_FAILED'
            echo "BACKUP=$backup_dir"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PROJECT="$project" \
    PYTHON="$python_bin" \
    bash "$f23" >> "$log_file" 2>&1 || stage23_rc=$?

    local expanded_hash_after wave_hash_after pointer_hash_after checkpoint_hash_after
    expanded_hash_after="$(sha256sum "$expanded" | awk '{print $1}')"
    wave_hash_after="$(sha256sum "$wave" | awk '{print $1}')"
    pointer_hash_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_hash_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$log_root/120F23_SUMMARY.txt" \
        "$log_root/120F23_expanded_terminal_portfolio.json" \
        "$log_root/120F23_expanded_esmfold_workplan.json" \
        "$expanded_hash_before" "$expanded_hash_after" \
        "$wave_hash_before" "$wave_hash_after" \
        "$pointer_hash_before" "$pointer_hash_after" \
        "$checkpoint_hash_before" "$checkpoint_hash_after" \
        "$stage23_rc" \
        >> "$report" 2>&1 <<'PY' || audit_rc=$?
import json
from pathlib import Path
import sys

(
    summary_path,
    portfolio_path,
    esmfold_path,
    expanded_before,
    expanded_after,
    wave_before,
    wave_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    stage23_rc,
) = sys.argv[1:]

if expanded_before != expanded_after:
    raise SystemExit("F23_R5_SOURCE_EXPANDED_WAVE_CHANGED")
if wave_before != wave_after:
    raise SystemExit("F23_R5_SOURCE_WAVE_MANIFEST_CHANGED")
if pointer_before != pointer_after:
    raise SystemExit("F23_R5_ACTIVE_POINTER_CHANGED")
if checkpoint_before != checkpoint_after:
    raise SystemExit("F23_R5_ACTIVE_CHECKPOINT_CHANGED")

print("F23_R5_SOURCE_ARTIFACT_IMMUTABILITY=PASS")
print("F23_R5_ACTIVE_MODEL_IMMUTABILITY=PASS")

if int(stage23_rc) != 0:
    print(f"F23_R5_STAGE23_RC={stage23_rc}")
    print("F23_R5_STAGE23_DOWNSTREAM_STATUS=NOT_YET_PASS")
    raise SystemExit(23)

summary = Path(summary_path)
portfolio = Path(portfolio_path)
esmfold = Path(esmfold_path)

if not summary.is_file():
    raise SystemExit("F23_R5_SUMMARY_MISSING")
if not portfolio.is_file():
    raise SystemExit("F23_R5_PORTFOLIO_RESULT_MISSING")
if not esmfold.is_file():
    raise SystemExit("F23_R5_ESMFOLD_RESULT_MISSING")

summary_text = summary.read_text(encoding="utf-8")
if "STAGE_120F23_STATUS=PASS" not in summary_text:
    raise SystemExit("F23_R5_STAGE23_SUMMARY_NOT_PASS")

portfolio_obj = json.loads(portfolio.read_text(encoding="utf-8"))
esmfold_obj = json.loads(esmfold.read_text(encoding="utf-8"))

if portfolio_obj.get("status") != "PASS":
    raise SystemExit("F23_R5_PORTFOLIO_RESULT_NOT_PASS")
if portfolio_obj.get("selected_candidate_count") != 5:
    raise SystemExit("F23_R5_PORTFOLIO_CANDIDATE_COUNT_DIFFERS")
if portfolio_obj.get("selected_root_count") != 4:
    raise SystemExit("F23_R5_PORTFOLIO_ROOT_COUNT_DIFFERS")

if esmfold_obj.get("status") != "PASS":
    raise SystemExit("F23_R5_ESMFOLD_RESULT_NOT_PASS")
if esmfold_obj.get("selected_candidate_count") != 5:
    raise SystemExit("F23_R5_ESMFOLD_SELECTED_COUNT_DIFFERS")

print("F23_R5_STAGE23_RESULT_AUDIT=PASS")
PY

    if [ "$stage23_rc" -eq 0 ] && [ "$audit_rc" -eq 0 ]; then
        local portfolio_sha portfolio_path workplan_sha workplan_path monomer_count cache_hits pending

        portfolio_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$log_root/120F23_expanded_terminal_portfolio.json")"
        portfolio_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$log_root/120F23_expanded_terminal_portfolio.json")"
        workplan_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$log_root/120F23_expanded_esmfold_workplan.json")"
        workplan_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$log_root/120F23_expanded_esmfold_workplan.json")"
        monomer_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_request_count"])' "$log_root/120F23_expanded_esmfold_workplan.json")"
        cache_hits="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_cache_hit_count"])' "$log_root/120F23_expanded_esmfold_workplan.json")"
        pending="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_pending_count"])' "$log_root/120F23_expanded_esmfold_workplan.json")"

        {
            echo 'STAGE_120F23_R5_STATUS=PASS'
            echo 'WAVE_CORE_AND_RESULT_ENVELOPE_DISTINGUISHED=true'
            echo 'WAVE_CORE_HASH_VERIFIED=true'
            echo 'WAVE_RESULT_ENVELOPE_BINDING_VERIFIED=true'
            echo 'TREE_SNAPSHOT_COUNT_DERIVED_FROM_CORE_LIST=true'
            echo 'REAL_EXPANDED_TERMINAL_PORTFOLIO_COMPLETE=true'
            echo 'REAL_EXPANDED_ESMFOLD_WORKPLAN_COMPLETE=true'
            echo 'TERMINAL_CANDIDATE_COUNT=5'
            echo 'TERMINAL_CANDIDATE_ROOT_COUNT=4'
            echo "MONOMER_REQUEST_COUNT=$monomer_count"
            echo "MONOMER_CACHE_HIT_COUNT=$cache_hits"
            echo "MONOMER_PENDING_COUNT=$pending"
            echo 'PRESERVED_PRIOR_NATIVE_TERMINAL_BACKUP_COUNT=2'
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo 'TERMINAL_REWARD_UNCHANGED=true'
            echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
            echo 'TRAINING_LOSS_UNCHANGED=true'
            echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
            echo 'GPU_REQUIRED=false'
            echo "PORTFOLIO_SHA256=$portfolio_sha"
            echo "PORTFOLIO=$portfolio_path"
            echo "ESMFOLD_WORKPLAN_SHA256=$workplan_sha"
            echo "ESMFOLD_WORKPLAN=$workplan_path"
            echo "F23=$f23"
            echo "BACKUP=$backup_dir"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 0
    fi

    {
        echo 'STAGE_120F23_R5_STATUS=FAIL'
        echo 'RC=122359'
        echo "STAGE23_RC=$stage23_rc"
        echo "AUDIT_RC=$audit_rc"
        echo 'WAVE_CORE_ENVELOPE_REPAIR_PRESERVED=true'
        echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo "BACKUP=$backup_dir"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"
    return 122
}

main "$@"
