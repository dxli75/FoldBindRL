#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F27_R2
#
# Exact repair:
#   8 fresh-root task records come from the current expanded workplan.
#   2 backed-root task records come from the historical canary workplan,
#   proven by the historical exactly-once backup commit.
# All 10 CURRENT snapshots remain bound to the current expanded workplan.
#
# No terminal metric change, no backup-core change, no GPU, no replay/training.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F27_R2_patch_mixed_task_authority_and_commit.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local source_baseline_sha="7887def0655abe78add9fcbbb348082bff902057def4855224d03900c649bf76"
    local repaired_source_sha="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"

    local wave_sha="f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef"
    local workplan_sha="6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a"
    local old_workplan_sha="a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f"
    local old_commit_sha="f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79"
    local terminal_sha="d463ae38a39a6d04b4068d16e1a9294f0100da41a20916b102ab3192875c99eb"
    local packing_roots_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local field_sha="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
    local rotamer_sha="090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9"
    local geometry_sha="2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local production_cli="$project/scripts/data/commit_interleaved_native_terminal_backups.py"
    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$workplan_sha.json"
    local old_workplan="$project/cache/interleaved_mcts_canary_workplans/$old_workplan_sha.json"
    local old_commit="$project/cache/interleaved_native_terminal_backup_commits/$old_commit_sha.json"
    local terminal="$project/cache/mcts_portfolio_terminal_evaluations/$terminal_sha.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local log="$tmp/120F27_R2.log"
    local preflight="$tmp/120F27_R2_preflight.json"
    local dry_result="$tmp/120F27_R2_dry_result.json"
    local dry_stderr="$tmp/120F27_R2_dry.stderr"
    local write_result="$tmp/120F27_R2_write_result.json"
    local write_stderr="$tmp/120F27_R2_write.stderr"
    local report="$tmp/120F27_R2_report.json"
    local summary="$tmp/120F27_R2_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"; : > "$dry_stderr"; : > "$write_stderr"; : > "$summary"

    resolve_unique_sha() {
        local sha="$1" label="$2"
        local -a hits=()
        mapfile -t hits < <(find "$project/cache" -type f -name "${sha}.json" -print 2>/dev/null)
        if [ "${#hits[@]}" -ne 1 ]; then
            echo "AUTHORITY_${label}_HIT_COUNT=${#hits[@]}" >> "$log"
            printf '%s\n' "${hits[@]}" >> "$log"
            return 1
        fi
        printf '%s\n' "${hits[0]}"
    }

    local packing_roots context verified field rotamer geometry
    packing_roots="$(resolve_unique_sha "$packing_roots_sha" "PACKING_ROOTS")" || return 126
    context="$(resolve_unique_sha "$context_sha" "CONTEXT")" || return 126
    verified="$(resolve_unique_sha "$verified_sha" "VERIFIED")" || return 126
    field="$(resolve_unique_sha "$field_sha" "FIELD")" || return 126
    rotamer="$(resolve_unique_sha "$rotamer_sha" "ROTAMER")" || return 126
    geometry="$(resolve_unique_sha "$geometry_sha" "GEOMETRY")" || return 126

    local rc=0
    for p in "$python_bin" "$production_cli" "$wave" "$workplan" "$old_workplan"         "$old_commit" "$terminal" "$packing_roots" "$context" "$verified" "$field"         "$rotamer" "$geometry" "$checkpoint" "$registry" "$scaffold_root" "$receptor"
    do
        if [ ! -e "$p" ]; then echo "MISSING=$p" >> "$log"; rc=1; fi
    done
    if [ "$rc" -ne 0 ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=PREREQUISITE_MISSING"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126
    fi

    local source_sha
    source_sha="$(sha256sum "$production_cli" | awk '{print $1}')"
    if [ "$source_sha" != "$source_baseline_sha" ] && [ "$source_sha" != "$repaired_source_sha" ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"
        echo "REASON=PRODUCTION_CLI_SOURCE_SHA_NOT_RECOGNIZED"
        echo "BASELINE_SHA256=$source_baseline_sha"
        echo "REPAIRED_SHA256=$repaired_source_sha"
        echo "OBSERVED_SHA256=$source_sha"
        echo "MCTS_BACKUP_STARTED=false"
        return 126
    fi

    # Fail closed if a commit for this exact wave+terminal already exists.
    rc=0
    "$python_bin" - "$project" "$wave_sha" "$terminal_sha" >> "$log" 2>&1 <<'PY' || rc=$?
import json, sys
from pathlib import Path
project=Path(sys.argv[1]); wave_sha=sys.argv[2]; terminal_sha=sys.argv[3]
hits=[]
for p in sorted((project/"cache/interleaved_native_terminal_backup_commits").glob("*.json")):
    try: d=json.loads(p.read_text(encoding="utf-8"))
    except Exception: continue
    if d.get("source_wave_manifest_sha256")==wave_sha and d.get("source_terminal_evaluation_sha256")==terminal_sha:
        hits.append(str(p))
if hits:
    print("EXISTING_EXACT_F27_COMMIT_COUNT=", len(hits))
    for x in hits: print(x)
    raise SystemExit(2)
print("EXISTING_EXACT_F27_COMMIT_COUNT=0")
PY
    if [ "$rc" -ne 0 ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"
        echo "REASON=EXISTING_EXACT_F27_COMMIT_REQUIRES_AUDIT"
        echo "MCTS_BACKUP_STARTED=false"
        echo "LOG=$log"
        return 126
    fi

    # Read-only authority preflight, including exact 10-tree restoration.
    rc=0
    PYTHONPATH="$project/src" "$python_bin" -       "$project" "$wave" "$workplan" "$old_workplan" "$old_commit"       "$packing_roots" "$context" "$verified" "$field" "$rotamer" "$geometry"       "$scaffold_root" "$receptor" "$checkpoint_sha" "$preflight"       >> "$log" 2>&1 <<'PY' || rc=$?
import json, sys
from pathlib import Path
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree, snapshot_tree
from foldbindrl.mcts.persistent_on_demand_packing_cache import PersistentOnDemandPackingProvider
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

(project, wave_p, expanded_p, old_wp_p, old_commit_p, roots_p, context_p,
 verified_p, field_p, rotamer_p, geometry_p, scaffold_root, receptor,
 checkpoint_sha, out_p) = sys.argv[1:]
project=Path(project); wave_p=Path(wave_p); expanded_p=Path(expanded_p)
old_wp_p=Path(old_wp_p); old_commit_p=Path(old_commit_p); roots_p=Path(roots_p)
context_p=Path(context_p); verified_p=Path(verified_p); field_p=Path(field_p)
rotamer_p=Path(rotamer_p); geometry_p=Path(geometry_p)
scaffold_root=Path(scaffold_root); receptor=Path(receptor); out_p=Path(out_p)

def load(p): return json.loads(p.read_text(encoding="utf-8"))
wave=load(wave_p); expanded=load(expanded_p); old_wp=load(old_wp_p)
old_commit=load(old_commit_p); roots=load(roots_p); verified=load(verified_p)

wave_roots={str(x["root_id"]) for x in wave["tree_snapshot_artifacts"]}
fresh={str(x["root_id"]):x for x in expanded["tasks"]}
old_root_ids={str(x["root_id"]) for x in old_commit["output_tree_snapshots"]}
old_all={str(x["root_id"]):x for x in old_wp["tasks"]}
historical={rid:old_all[rid] for rid in old_root_ids}
if set(fresh)&set(historical): raise SystemExit("F27_R2_TASK_AUTHORITY_OVERLAP")
merged={**fresh, **historical}
root_by={str(x["root_id"]):x for x in roots["roots"]}
context_by={str(x["context_id"]):x for x in verified["contexts"]}
if set(merged)!=wave_roots: raise SystemExit("F27_R2_MERGED_TASK_COVERAGE_DIFFERS")
if not wave_roots<=set(root_by): raise SystemExit("F27_R2_PACKING_ROOT_COVERAGE_DIFFERS")
required={str(merged[r]["context_id"]) for r in wave_roots}
if not required<=set(context_by): raise SystemExit("F27_R2_CONTEXT_COVERAGE_DIFFERS")

resolver=StaticGeometryResolver(
    project_root=project, context_artifact=context_p,
    verified_context_artifact=verified_p, field_artifact=field_p,
    scaffold_root=scaffold_root, receptor_path=receptor,
)
raw=BBDepOnDemandPackingProvider(
    project_root=project, resolver=resolver, context_artifact=context_p,
    verified_context_artifact=verified_p, index_artifact=rotamer_p,
    geometry_audit_artifact=geometry_p,
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=8, cumulative_probability=0.95,
    ),
)
provider=PersistentOnDemandPackingProvider(
    raw, cache_root=project/"cache/on_demand_packing_decisions",
)
expected_provider="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"
if str(provider.provider_id)!=expected_provider:
    raise SystemExit("F27_R2_HISTORICAL_PROVIDER_AUTHORITY_DIFFERS")

restored=0; old_count=0; fresh_count=0
for rec in sorted(wave["tree_snapshot_artifacts"], key=lambda x:str(x["root_id"])):
    rid=str(rec["root_id"]); doc=load(Path(rec["cache_path"]))
    task=merged[rid]; cid=str(task["context_id"])
    tree=restore_tree(
        doc, task=task, root_record=root_by[rid], verified_context=context_by[cid],
        expected_search_workplan_sha256=expanded_p.stem,
        expected_checkpoint_sha256=checkpoint_sha, packing_provider=provider,
        static_geometry=resolver.resolve(cid),
    )
    reproduced=snapshot_tree(
        tree=tree, target_id=str(wave["target_id"]), cycle_id=str(wave["cycle_id"]),
        run_id=str(wave["run_id"]), wave_index=int(wave["wave_index"]),
        search_workplan_sha256=expanded_p.stem, checkpoint_sha256=checkpoint_sha,
    )
    if reproduced["snapshot_fingerprint"]!=doc["snapshot_fingerprint"]:
        raise SystemExit("F27_R2_TREE_ROUNDTRIP_DIFFERS:"+rid)
    restored+=1
    if rid in historical:
        if tree.native_terminal_backup_count!=1: raise SystemExit("F27_R2_HISTORICAL_BACKUP_LOST:"+rid)
        old_count+=1
    else:
        if tree.native_terminal_backup_count!=0: raise SystemExit("F27_R2_FRESH_ROOT_NATIVE_STATE_DIFFERS:"+rid)
        fresh_count+=1

if (restored,old_count,fresh_count)!=(10,2,8):
    raise SystemExit("F27_R2_RESTORE_COUNTS_DIFFER")
payload={
    "status":"PASS","tree_count":10,"fresh_task_count":8,"historical_task_count":2,
    "required_context_count":len(required),"historical_provider_id":str(provider.provider_id),
    "restored_tree_count":10,"restored_historical_tree_count":2,
    "restored_fresh_tree_count":8,"mcts_backup_applied":False,
}
out_p.write_text(json.dumps(payload,sort_keys=True,indent=2)+"\n",encoding="utf-8")
print("F27_R2_READ_ONLY_PREFLIGHT=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=READ_ONLY_PREFLIGHT_FAILED"
        echo "MCTS_BACKUP_STARTED=false"; echo "PREFLIGHT=$preflight"; echo "LOG=$log"; return 126
    fi

    local wave_before workplan_before old_wp_before old_commit_before terminal_before
    local roots_before context_before verified_before field_before rotamer_before geometry_before
    local checkpoint_before registry_before
    wave_before="$(sha256sum "$wave"|awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan"|awk '{print $1}')"
    old_wp_before="$(sha256sum "$old_workplan"|awk '{print $1}')"
    old_commit_before="$(sha256sum "$old_commit"|awk '{print $1}')"
    terminal_before="$(sha256sum "$terminal"|awk '{print $1}')"
    roots_before="$(sha256sum "$packing_roots"|awk '{print $1}')"
    context_before="$(sha256sum "$context"|awk '{print $1}')"
    verified_before="$(sha256sum "$verified"|awk '{print $1}')"
    field_before="$(sha256sum "$field"|awk '{print $1}')"
    rotamer_before="$(sha256sum "$rotamer"|awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry"|awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint"|awk '{print $1}')"
    registry_before="$(sha256sum "$registry"|awk '{print $1}')"

    local backup_cli="" backup_manifest="" stamp=""
    if [ "$source_sha" = "$source_baseline_sha" ]; then
        stamp="$(date -u +%Y%m%dT%H%M%SZ)"
        local backup_root="$project/backups/stage120F27_R2/$stamp"
        backup_cli="$backup_root/scripts/data/commit_interleaved_native_terminal_backups.py"
        backup_manifest="$backup_root/BACKUP_MANIFEST.txt"
        mkdir -p "$(dirname "$backup_cli")"
        cp -a "$production_cli" "$backup_cli"
        {
            echo "STAGE=120F27_R2"; echo "SOURCE=$production_cli"
            echo "SOURCE_SHA256_BEFORE=$source_baseline_sha"; echo "BACKUP=$backup_cli"
            echo "BACKUP_SHA256=$(sha256sum "$backup_cli"|awk '{print $1}')"
            echo "CREATED_UTC=$stamp"
        } > "$backup_manifest"
        [ "$(sha256sum "$backup_cli"|awk '{print $1}')" = "$source_baseline_sha" ] || return 126

        local tmp_source="$tmp/commit_interleaved_native_terminal_backups.R2.$$.py"
        cat > "$tmp_source" <<'PY_SOURCE'
#!/usr/bin/env python3
"""Restore real wave trees, commit terminal truths exactly once, and persist snapshots."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.gpu3_wave_runtime import INTERLEAVED_WAVE_ARTIFACT_CONTRACT
from foldbindrl.mcts.interleaved_canary_workplan import INTERLEAVED_CANARY_WORKPLAN_CONTRACT
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
    InterleavedNativeBackupCommitError,
    commit_terminal_evaluations,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, restore_tree, snapshot_tree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


TERMINAL_EVALUATION_CONTRACT = "mcts-portfolio-terminal-evaluation-v1"
BACKED_ROOT_COMMIT_CONTRACT = "interleaved-native-terminal-backup-commit-v1"
EXPANDED_ROOT_WORKPLAN_CONTRACT = "expanded-interleaved-root-workplan-v1"


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedNativeBackupCommitError("content-addressed backup collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedNativeBackupCommitError("written backup artifact hash differs")
    return output, digest


def _load_supported_workplan(path: Path):
    source = path.resolve()
    if not source.is_file():
        raise InterleavedNativeBackupCommitError("search workplan is absent")
    try:
        value = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InterleavedNativeBackupCommitError(
            f"search workplan is not valid JSON: {error}"
        ) from error
    contract = str(value.get("contract", ""))
    if contract not in {
        INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        EXPANDED_ROOT_WORKPLAN_CONTRACT,
    }:
        raise InterleavedNativeBackupCommitError("search workplan contract is unsupported")
    return load_content_addressed(source, contract)


def _load_snapshot(record, project: Path):
    path = Path(str(record.get("cache_path", ""))).resolve()
    expected = str(record.get("artifact_sha256", ""))
    root = (project / "cache" / "interleaved_mcts_tree_snapshots").resolve()
    if path != root / f"{expected}.json" or not path.is_file() \
            or sha256_file(path) != expected:
        raise InterleavedNativeBackupCommitError("input tree snapshot binding differs")
    loaded_path, document = load_content_addressed(
        path, PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
    )
    if loaded_path.stem != expected \
            or document.get("snapshot_fingerprint") != record.get("snapshot_fingerprint") \
            or document.get("root_id") != record.get("root_id"):
        raise InterleavedNativeBackupCommitError("input snapshot manifest differs")
    return path, document


def _task_inventory(
    *,
    workplan,
    backed_workplan,
    backed_commit,
    wave_root_ids: set[str],
    wave_target_id: str,
    wave_checkpoint_sha256: str,
    backed_workplan_sha256: str | None,
):
    tasks = workplan.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise InterleavedNativeBackupCommitError("search workplan task inventory is absent")
    primary = {str(value["root_id"]): value for value in tasks}
    if len(primary) != len(tasks):
        raise InterleavedNativeBackupCommitError("search workplan root identity is duplicated")

    if backed_workplan is None and backed_commit is None:
        if set(primary) != wave_root_ids:
            raise InterleavedNativeBackupCommitError("workplan task inventory does not cover wave")
        return primary, set()

    if backed_workplan is None or backed_commit is None:
        raise InterleavedNativeBackupCommitError(
            "backed-root workplan and commit must be provided together"
        )
    if backed_workplan.get("contract") != INTERLEAVED_CANARY_WORKPLAN_CONTRACT:
        raise InterleavedNativeBackupCommitError("backed-root workplan contract differs")
    if backed_commit.get("contract") != BACKED_ROOT_COMMIT_CONTRACT \
            or backed_commit.get("exactly_once_backup_status") != "COMPLETE" \
            or backed_commit.get("next_wave_status") != "READY":
        raise InterleavedNativeBackupCommitError("backed-root commit is incomplete")
    if str(backed_workplan.get("target_id")) != wave_target_id \
            or str(backed_commit.get("target_id")) != wave_target_id:
        raise InterleavedNativeBackupCommitError("backed-root target identity differs")
    if str(backed_commit.get("checkpoint_sha256")) != wave_checkpoint_sha256:
        raise InterleavedNativeBackupCommitError("backed-root checkpoint identity differs")
    if backed_commit.get("source_search_workplan_sha256") != backed_workplan_sha256:
        raise InterleavedNativeBackupCommitError("backed-root workplan provenance differs")

    output_rows = backed_commit.get("output_tree_snapshots")
    if not isinstance(output_rows, list) or not output_rows:
        raise InterleavedNativeBackupCommitError("backed-root snapshot inventory is absent")
    backed_rows = {str(value["root_id"]): value for value in output_rows}
    if len(backed_rows) != len(output_rows):
        raise InterleavedNativeBackupCommitError("backed-root identity is duplicated")

    source_tasks = backed_workplan.get("tasks")
    if not isinstance(source_tasks, list) or not source_tasks:
        raise InterleavedNativeBackupCommitError("backed-root task inventory is absent")
    source_by_root = {str(value["root_id"]): value for value in source_tasks}
    if len(source_by_root) != len(source_tasks):
        raise InterleavedNativeBackupCommitError("backed-root task identity is duplicated")
    if not set(backed_rows) <= set(source_by_root):
        raise InterleavedNativeBackupCommitError("backed-root task runtime is absent")

    backed = {root_id: source_by_root[root_id] for root_id in backed_rows}
    if set(primary) & set(backed):
        raise InterleavedNativeBackupCommitError("primary and backed-root task authorities overlap")
    merged = {**primary, **backed}
    if set(merged) != wave_root_ids:
        raise InterleavedNativeBackupCommitError("merged task authority does not cover wave")
    return merged, set(backed)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--wave-manifest", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--backed-root-workplan", type=Path)
    parser.add_argument("--backed-root-commit", type=Path)
    parser.add_argument("--terminal-evaluations", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--expected-event-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)

    try:
        project = args.project_root.resolve()
        wave_path, wave = load_content_addressed(
            args.wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        workplan_path, workplan = _load_supported_workplan(args.search_workplan)
        terminal_path, terminal = load_content_addressed(
            args.terminal_evaluations, TERMINAL_EVALUATION_CONTRACT,
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )

        backed_workplan_path = None
        backed_workplan = None
        backed_commit = None
        if args.backed_root_workplan is not None or args.backed_root_commit is not None:
            if args.backed_root_workplan is None or args.backed_root_commit is None:
                raise InterleavedNativeBackupCommitError(
                    "backed-root workplan and commit must be provided together"
                )
            backed_workplan_path, backed_workplan = load_content_addressed(
                args.backed_root_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
            )
            _, backed_commit = load_content_addressed(
                args.backed_root_commit, BACKED_ROOT_COMMIT_CONTRACT,
            )

        if wave.get("target_id") != terminal.get("target_id") \
                or wave.get("target_id") != workplan.get("target_id") \
                or wave.get("search_workplan_sha256") != workplan_path.stem \
                or terminal.get("source_search_run_sha256") != wave_path.stem:
            raise InterleavedNativeBackupCommitError("wave/terminal provenance differs")
        wave_index = wave.get("wave_index")
        if isinstance(wave_index, bool) or not isinstance(wave_index, int) or wave_index < 0:
            raise InterleavedNativeBackupCommitError("wave index is invalid")

        records = wave.get("tree_snapshot_artifacts")
        if not isinstance(records, list) or not records \
                or len(records) != int(wave.get("root_count", -1)):
            raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")
        wave_root_ids = {str(value["root_id"]) for value in records}
        if len(wave_root_ids) != len(records):
            raise InterleavedNativeBackupCommitError("wave snapshot root identity is duplicated")

        task_by_root, backed_root_ids = _task_inventory(
            workplan=workplan,
            backed_workplan=backed_workplan,
            backed_commit=backed_commit,
            wave_root_ids=wave_root_ids,
            wave_target_id=str(wave["target_id"]),
            wave_checkpoint_sha256=str(wave["checkpoint_sha256"]),
            backed_workplan_sha256=(
                None if backed_workplan_path is None else backed_workplan_path.stem
            ),
        )

        root_rows = roots.get("roots")
        if not isinstance(root_rows, list) or not root_rows:
            raise InterleavedNativeBackupCommitError("packing root inventory is absent")
        root_by_id = {str(value["root_id"]): value for value in root_rows}
        if len(root_by_id) != len(root_rows) or not wave_root_ids <= set(root_by_id):
            raise InterleavedNativeBackupCommitError("packing root runtime is incomplete")

        context_rows = verified.get("contexts")
        if not isinstance(context_rows, list) or not context_rows:
            raise InterleavedNativeBackupCommitError("verified context inventory is absent")
        context_by_id = {str(value["context_id"]): value for value in context_rows}
        if len(context_by_id) != len(context_rows):
            raise InterleavedNativeBackupCommitError("verified context identity is duplicated")
        required_context_ids = {
            str(task_by_root[root_id]["context_id"]) for root_id in wave_root_ids
        }
        if not required_context_ids <= set(context_by_id):
            raise InterleavedNativeBackupCommitError("verified context runtime is incomplete")

        backed_snapshot_by_root = {}
        if backed_commit is not None:
            backed_snapshot_by_root = {
                str(value["root_id"]): value
                for value in backed_commit["output_tree_snapshots"]
            }

        resolver = StaticGeometryResolver(
            project_root=project, context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw_provider = BBDepOnDemandPackingProvider(
            project_root=project, resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            ),
        )
        provider = PersistentOnDemandPackingProvider(
            raw_provider, cache_root=project / "cache" / "on_demand_packing_decisions",
        )

        trees = {}
        input_records = []
        for record in sorted(records, key=lambda value: str(value["root_id"])):
            input_path, document = _load_snapshot(record, project)
            root_id = str(document["root_id"])
            task = task_by_root.get(root_id)
            root_record = root_by_id.get(root_id)
            if task is None or root_record is None:
                raise InterleavedNativeBackupCommitError("snapshot root runtime is absent")
            context_id = str(task["context_id"])
            context = context_by_id.get(context_id)
            if context is None:
                raise InterleavedNativeBackupCommitError("snapshot context runtime is absent")

            if root_id in backed_root_ids:
                backed_row = backed_snapshot_by_root[root_id]
                expected_events = set(backed_row.get("applied_terminal_event_ids", ()))
                observed_events = set(document.get("applied_terminal_event_ids", ()))
                if int(document["counters"]["native_terminal_backup_count"]) \
                        < int(backed_row.get("native_terminal_backup_count", -1)) \
                        or not expected_events <= observed_events:
                    raise InterleavedNativeBackupCommitError(
                        "backed-root native terminal state was not preserved"
                    )

            tree = restore_tree(
                document, task=task, root_record=root_record,
                verified_context=context,
                expected_search_workplan_sha256=workplan_path.stem,
                expected_checkpoint_sha256=str(wave["checkpoint_sha256"]),
                packing_provider=provider,
                static_geometry=resolver.resolve(context_id),
            )
            trees[root_id] = tree
            input_records.append({
                "root_id": root_id, "artifact_sha256": input_path.stem,
                "snapshot_fingerprint": document["snapshot_fingerprint"],
                "root_visits": tree.root.visits,
                "root_value_sum": tree.root.value_sum,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            })

        commands, native_receipt = commit_terminal_evaluations(
            trees, terminal, terminal_evaluation_sha256=terminal_path.stem,
        )
        event_root_count = len({value.event.root_id for value in commands})
        continuous_reward_event_count = sum(
            value.event.terminal_status == "PASS_REWARD_READY" for value in commands
        )
        negative_hard_gate_event_count = len(commands) - continuous_reward_event_count
        if len(commands) != args.expected_event_count \
                or int(native_receipt.get("root_count", -1)) != event_root_count \
                or int(native_receipt.get("terminal_event_count", -1)) != len(commands) \
                or int(native_receipt.get("continuous_reward_event_count", -1)) \
                    != continuous_reward_event_count \
                or int(native_receipt.get("negative_hard_gate_event_count", -1)) \
                    != negative_hard_gate_event_count:
            raise InterleavedNativeBackupCommitError("native backup receipt differs")

        output_records = []
        for root_id in sorted(trees):
            tree = trees[root_id]
            document = snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )
            output_path = output_sha = None
            if args.write:
                output_path, output_sha = _write(
                    project / "cache" / "interleaved_mcts_tree_snapshots", document,
                )
            output_records.append({
                "root_id": root_id, "artifact_sha256": output_sha,
                "cache_path": None if output_path is None else str(output_path),
                "snapshot_fingerprint": document["snapshot_fingerprint"],
                "root_visits": tree.root.visits,
                "root_value_sum": tree.root.value_sum,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
                "applied_terminal_event_ids": sorted(tree.applied_terminal_event_ids),
            })

        fingerprints_before_retry = {
            root_id: snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )["snapshot_fingerprint"] for root_id, tree in trees.items()
        }
        duplicate_rejected = False
        try:
            from foldbindrl.mcts.multi_root_native_terminal import (
                apply_multi_root_native_terminal_microbatch,
            )
            apply_multi_root_native_terminal_microbatch(trees, commands)
        except ValueError:
            duplicate_rejected = True
        fingerprints_after_retry = {
            root_id: snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )["snapshot_fingerprint"] for root_id, tree in trees.items()
        }
        if not duplicate_rejected or fingerprints_before_retry != fingerprints_after_retry:
            raise InterleavedNativeBackupCommitError("exactly-once duplicate guard differs")

        core = {
            "contract": INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
            "target_id": wave["target_id"], "cycle_id": wave["cycle_id"],
            "run_id": wave["run_id"], "wave_index": wave["wave_index"],
            "checkpoint_sha256": wave["checkpoint_sha256"],
            "source_wave_manifest_sha256": wave_path.stem,
            "source_search_workplan_sha256": workplan_path.stem,
            "source_terminal_evaluation_sha256": terminal_path.stem,
            "source_packing_roots_sha256": roots_path.stem,
            "root_count": len(trees), "terminal_event_count": len(commands),
            "continuous_reward_event_count": continuous_reward_event_count,
            "negative_hard_gate_event_count": negative_hard_gate_event_count,
            "input_tree_snapshots": input_records,
            "output_tree_snapshots": output_records,
            "event_ids": sorted(value.event.event_id for value in commands),
            "command_fingerprints": sorted(value.command_fingerprint for value in commands),
            "native_receipt": native_receipt,
            "exactly_once_backup_status": "COMPLETE",
            "duplicate_retry_rejected": True,
            "cross_root_partial_commit_prevented": True,
            "same_run_q_visit_update_status": "COMPLETE",
            "next_wave_status": "READY",
            "model_and_checkpoint_unchanged": True,
        }
        receipt_path = receipt_sha = None
        if args.write:
            receipt_path, receipt_sha = _write(
                project / "cache" / "interleaved_native_terminal_backup_commits", core,
            )
        print(json.dumps({
            "status": "PASS", "target_id": core["target_id"],
            "root_count": core["root_count"],
            "updated_root_count": event_root_count,
            "backed_root_task_count": len(backed_root_ids),
            "terminal_event_count": core["terminal_event_count"],
            "continuous_reward_event_count": core["continuous_reward_event_count"],
            "negative_hard_gate_event_count": core["negative_hard_gate_event_count"],
            "native_terminal_backup_count": sum(
                int(value["native_terminal_backup_count"]) for value in output_records
            ),
            "updated_tree_snapshot_count": len(output_records),
            "root_visit_delta_total": sum(
                int(after["root_visits"]) - int(before["root_visits"])
                for before, after in zip(input_records, output_records, strict=True)
            ),
            "root_value_sum_delta_total": sum(
                float(after["root_value_sum"]) - float(before["root_value_sum"])
                for before, after in zip(input_records, output_records, strict=True)
            ),
            "exactly_once_backup_status": "COMPLETE",
            "duplicate_retry_rejected": True,
            "same_run_q_visit_update_status": "COMPLETE",
            "next_wave_status": "READY",
            "model_and_checkpoint_unchanged": True,
            "artifact_sha256": receipt_sha,
            "cache_path": None if receipt_path is None else str(receipt_path),
            "output_tree_snapshots": output_records,
            "roundtrip_verified": bool(
                receipt_path and receipt_sha and sha256_file(receipt_path) == receipt_sha
            ),
        }, sort_keys=True))
        return 0
    except (ValueError, KeyError, OSError, TypeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY_SOURCE
        local candidate_sha
        candidate_sha="$(sha256sum "$tmp_source"|awk '{print $1}')"
        if [ "$candidate_sha" != "$repaired_source_sha" ]; then
            echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=EMBEDDED_REPAIRED_SOURCE_SHA_DIFFERS"
            echo "MCTS_BACKUP_STARTED=false"; rm -f "$tmp_source"; return 126
        fi
        "$python_bin" - "$tmp_source" <<'PY' >> "$log" 2>&1 || rc=$?
import ast,sys
from pathlib import Path
p=Path(sys.argv[1]); ast.parse(p.read_text(encoding="utf-8"),filename=str(p))
print("F27_R2_REPLACEMENT_SOURCE_AST=PASS")
PY
        if [ "${rc:-0}" -ne 0 ]; then rm -f "$tmp_source"; return 126; fi
        chmod 750 "$tmp_source"
        mv "$tmp_source" "$production_cli"
    fi

    if [ "$(sha256sum "$production_cli"|awk '{print $1}')" != "$repaired_source_sha" ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=REPAIRED_SOURCE_INSTALL_DIFFERS"
        echo "MCTS_BACKUP_STARTED=false"
        if [ -n "$backup_cli" ] && [ -f "$backup_cli" ]; then cp -a "$backup_cli" "$production_cli"; fi
        return 126
    fi

    "$python_bin" "$production_cli" --help >/dev/null 2>>"$log" || {
        if [ -n "$backup_cli" ] && [ -f "$backup_cli" ]; then cp -a "$backup_cli" "$production_cli"; fi
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=REPAIRED_CLI_HELP_FAILED"
        echo "MCTS_BACKUP_STARTED=false"; return 126
    }

    rc=0
    PYTHONPATH="$project/src" "$python_bin" "$production_cli"       --project-root "$project" --wave-manifest "$wave" --search-workplan "$workplan"       --backed-root-workplan "$old_workplan" --backed-root-commit "$old_commit"       --terminal-evaluations "$terminal" --packing-root-artifact "$packing_roots"       --context-artifact "$context" --verified-context-artifact "$verified"       --field-artifact "$field" --rotamer-index-artifact "$rotamer"       --geometry-audit "$geometry" --scaffold-root "$scaffold_root" --receptor "$receptor"       --on-demand-candidate-limit 8 --on-demand-cumulative-probability 0.95       --expected-event-count 5 > "$dry_result" 2> "$dry_stderr" || rc=$?
    if [ "$rc" -ne 0 ]; then
        if [ -n "$backup_cli" ] && [ -f "$backup_cli" ]; then cp -a "$backup_cli" "$production_cli"; fi
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=INTERLEAVED_BACKUP_DRY_RUN_FAILED"
        echo "SOURCE_RESTORED_FROM_BACKUP=$([ -n "$backup_cli" ] && echo true || echo false)"
        echo "MCTS_BACKUP_STARTED=false"; echo "DRY_RESULT=$dry_result"; echo "DRY_STDERR=$dry_stderr"
        echo "LOG=$log"; return 126
    fi

    rc=0
    "$python_bin" - "$dry_result" >>"$log" 2>&1 <<'PY' || rc=$?
import json,sys
from pathlib import Path
d=json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
expected={
 "root_count":10,"updated_root_count":4,"backed_root_task_count":2,
 "terminal_event_count":5,"continuous_reward_event_count":2,
 "negative_hard_gate_event_count":3,"native_terminal_backup_count":7,
 "updated_tree_snapshot_count":10,"root_visit_delta_total":5,
}
if d.get("status")!="PASS": raise SystemExit("F27_R2_DRY_NOT_PASS")
for k,v in expected.items():
    if int(d.get(k,-1))!=v: raise SystemExit(f"F27_R2_DRY_{k}_DIFFERS:{d.get(k)}")
if d.get("artifact_sha256") is not None or d.get("cache_path") is not None:
    raise SystemExit("F27_R2_DRY_WROTE_COMMIT")
if d.get("duplicate_retry_rejected") is not True or d.get("next_wave_status")!="READY":
    raise SystemExit("F27_R2_DRY_EXACTLY_ONCE_STATUS_DIFFERS")
print("F27_R2_DRY_POST_AUDIT=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        if [ -n "$backup_cli" ] && [ -f "$backup_cli" ]; then cp -a "$backup_cli" "$production_cli"; fi
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=DRY_POST_AUDIT_FAILED"
        echo "MCTS_BACKUP_STARTED=false"; echo "DRY_RESULT=$dry_result"; echo "LOG=$log"; return 126
    fi

    rc=0
    PYTHONPATH="$project/src" "$python_bin" "$production_cli"       --project-root "$project" --wave-manifest "$wave" --search-workplan "$workplan"       --backed-root-workplan "$old_workplan" --backed-root-commit "$old_commit"       --terminal-evaluations "$terminal" --packing-root-artifact "$packing_roots"       --context-artifact "$context" --verified-context-artifact "$verified"       --field-artifact "$field" --rotamer-index-artifact "$rotamer"       --geometry-audit "$geometry" --scaffold-root "$scaffold_root" --receptor "$receptor"       --on-demand-candidate-limit 8 --on-demand-cumulative-probability 0.95       --expected-event-count 5 --write > "$write_result" 2> "$write_stderr" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=INTERLEAVED_NATIVE_BACKUP_WRITE_FAILED"
        echo "MCTS_BACKUP_STARTED=true"; echo "MCTS_BACKUP_COMPLETE=false"
        echo "RESULT=$write_result"; echo "STDERR=$write_stderr"; echo "LOG=$log"; return 126
    fi

    rc=0
    "$python_bin" - "$write_result" "$report" "$old_commit" >>"$log" 2>&1 <<'PY' || rc=$?
import hashlib,json,sys
from pathlib import Path
result_p=Path(sys.argv[1]); report_p=Path(sys.argv[2]); old_p=Path(sys.argv[3])
def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for c in iter(lambda:f.read(1<<20),b""): h.update(c)
    return h.hexdigest()
r=json.loads(result_p.read_text(encoding="utf-8"))
expected={
 "root_count":10,"updated_root_count":4,"backed_root_task_count":2,
 "terminal_event_count":5,"continuous_reward_event_count":2,
 "negative_hard_gate_event_count":3,"native_terminal_backup_count":7,
 "updated_tree_snapshot_count":10,"root_visit_delta_total":5,
}
if r.get("status")!="PASS": raise SystemExit("F27_R2_WRITE_NOT_PASS")
for k,v in expected.items():
    if int(r.get(k,-1))!=v: raise SystemExit(f"F27_R2_WRITE_{k}_DIFFERS:{r.get(k)}")
if r.get("roundtrip_verified") is not True or r.get("duplicate_retry_rejected") is not True:
    raise SystemExit("F27_R2_WRITE_EXACTLY_ONCE_STATUS_DIFFERS")
cp=Path(str(r["cache_path"])).resolve(); csha=str(r["artifact_sha256"])
if not cp.is_file() or cp.stem!=csha or sha(cp)!=csha: raise SystemExit("F27_R2_COMMIT_HASH_DIFFERS")
commit=json.loads(cp.read_text(encoding="utf-8"))
inputs={str(x["root_id"]):x for x in commit["input_tree_snapshots"]}
outputs={str(x["root_id"]):x for x in commit["output_tree_snapshots"]}
if len(inputs)!=10 or len(outputs)!=10 or set(inputs)!=set(outputs):
    raise SystemExit("F27_R2_TREE_INVENTORY_DIFFERS")
old=json.loads(old_p.read_text(encoding="utf-8"))
historical={str(x["root_id"]) for x in old["output_tree_snapshots"]}
increments={
 "10ff9f56d45d369dfda24f20f0278ae11501d93d5f31fd34f90f0756bb24d02c":1,
 "1215f6acaf08318e06317c109512d768f12bcd7a523eaa21fbb6c2b0dd22b220":1,
 "55bd46e6cf0fa7aa4cc5c43d3ff54672bbc5b459ad97b06008479cc05b1246a0":2,
 "8d8fa3730e223c6d4ddbf4762b5b6520771897cf0c24f8ca34eb2a7928e661ae":1,
}
total=0
for rid in sorted(inputs):
    a=inputs[rid]; b=outputs[rid]; inc=increments.get(rid,0)
    if int(b["native_terminal_backup_count"])!=int(a["native_terminal_backup_count"])+inc:
        raise SystemExit("F27_R2_NATIVE_DELTA_DIFFERS:"+rid)
    if int(b["root_visits"])!=int(a["root_visits"])+inc:
        raise SystemExit("F27_R2_VISIT_DELTA_DIFFERS:"+rid)
    if rid in historical and (int(a["native_terminal_backup_count"])!=1 or int(b["native_terminal_backup_count"])!=1):
        raise SystemExit("F27_R2_HISTORICAL_BACKUP_NOT_PRESERVED:"+rid)
    sp=Path(str(b["cache_path"])).resolve(); ssha=str(b["artifact_sha256"])
    if not sp.is_file() or sp.stem!=ssha or sha(sp)!=ssha:
        raise SystemExit("F27_R2_OUTPUT_SNAPSHOT_HASH_DIFFERS:"+rid)
    total+=int(b["native_terminal_backup_count"])
if total!=7: raise SystemExit("F27_R2_TOTAL_NATIVE_DIFFERS")
report={
 "status":"PASS","commit_sha256":csha,"commit_path":str(cp),
 "input_tree_count":10,"output_tree_count":10,"updated_root_count":4,
 "historical_backed_root_count":2,"new_terminal_event_count":5,
 "continuous_reward_event_count":2,"negative_hard_gate_event_count":3,
 "total_native_terminal_backup_count_after":7,"root_visit_delta_total":5,
 "root_value_sum_delta_total":float(r["root_value_sum_delta_total"]),
 "exactly_once_backup_status":"COMPLETE","next_wave_status":"READY",
}
report_p.write_text(json.dumps(report,sort_keys=True,indent=2)+"\n",encoding="utf-8")
print("F27_R2_POST_AUDIT=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=POST_AUDIT_FAILED"
        echo "MCTS_BACKUP_STARTED=true"; echo "MCTS_BACKUP_COMPLETE=UNKNOWN_REQUIRES_RESULT_AUDIT"
        echo "RESULT=$write_result"; echo "REPORT=$report"; echo "LOG=$log"; return 126
    fi

    local immutable_fail=0
    check_same() {
        local path="$1" before="$2" after
        after="$(sha256sum "$path"|awk '{print $1}')" || { immutable_fail=1; return; }
        [ "$before" = "$after" ] || immutable_fail=1
    }
    check_same "$wave" "$wave_before"; check_same "$workplan" "$workplan_before"
    check_same "$old_workplan" "$old_wp_before"; check_same "$old_commit" "$old_commit_before"
    check_same "$terminal" "$terminal_before"; check_same "$packing_roots" "$roots_before"
    check_same "$context" "$context_before"; check_same "$verified" "$verified_before"
    check_same "$field" "$field_before"; check_same "$rotamer" "$rotamer_before"
    check_same "$geometry" "$geometry_before"; check_same "$checkpoint" "$checkpoint_before"
    check_same "$registry" "$registry_before"
    if [ "$immutable_fail" -ne 0 ]; then
        echo "STAGE_120F27_R2_STATUS=FAIL"; echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
        echo "MCTS_BACKUP_COMPLETE=true"; echo "REPORT=$report"; return 126
    fi

    local commit_sha commit_path value_delta
    commit_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["commit_sha256"])' "$report")"
    commit_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["commit_path"])' "$report")"
    value_delta="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["root_value_sum_delta_total"])' "$report")"

    {
        echo "STAGE_120F27_R2_STATUS=PASS"
        echo "MIXED_TASK_AUTHORITY_REPAIRED=true"
        echo "PRODUCTION_CLI=$production_cli"
        echo "PRODUCTION_CLI_SHA256=$repaired_source_sha"
        echo "SOURCE_BACKUP=${backup_cli:-NONE_ALREADY_REPAIRED}"
        echo "FRESH_TASK_AUTHORITY_COUNT=8"
        echo "HISTORICAL_TASK_AUTHORITY_COUNT=2"
        echo "CURRENT_SNAPSHOT_LINEAGE_WORKPLAN_SHA256=$workplan_sha"
        echo "HISTORICAL_BACKUP_COMMIT_SHA256=$old_commit_sha"
        echo "MCTS_BACKUP_STARTED=true"
        echo "MCTS_BACKUP_COMPLETE=true"
        echo "COMMIT_SHA256=$commit_sha"
        echo "COMMIT=$commit_path"
        echo "INPUT_TREE_COUNT=10"
        echo "OUTPUT_TREE_COUNT=10"
        echo "UPDATED_ROOT_COUNT=4"
        echo "NEW_TERMINAL_EVENT_COUNT=5"
        echo "CONTINUOUS_REWARD_EVENT_COUNT=2"
        echo "NEGATIVE_HARD_GATE_EVENT_COUNT=3"
        echo "HISTORICAL_NATIVE_TERMINAL_EVENT_COUNT_PRESERVED=2"
        echo "TOTAL_NATIVE_TERMINAL_BACKUP_COUNT_AFTER=7"
        echo "ROOT_VISIT_DELTA_TOTAL=5"
        echo "ROOT_VALUE_SUM_DELTA_TOTAL=$value_delta"
        echo "EXACTLY_ONCE_BACKUP_STATUS=COMPLETE"
        echo "DUPLICATE_RETRY_REJECTED=true"
        echo "SAME_RUN_Q_VISIT_UPDATE_STATUS=COMPLETE"
        echo "NEXT_WAVE_STATUS=READY"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "PREFLIGHT=$preflight"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F28_SAME_TREE_CONTINUATION"
    } | tee "$summary"
}

main "$@"
