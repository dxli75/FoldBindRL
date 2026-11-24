#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 119
# Persist deterministic BBDep on-demand packing decisions across MCTS runs.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 static_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage119_${stamp}"
    backup="$report/backup"
    summary="$log_root/119_SUMMARY.txt"
    log_file="$log_root/119_initialize_persistent_on_demand_packing_cache.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local runner="$project/scripts/run/run_gpu3_packing_puct_search.py"
    local module="$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
    local test_file="$project/tests/unit/mcts/test_persistent_on_demand_packing_cache.py"
    local doc_file="$project/docs/architecture/persistent_on_demand_packing_cache_v1.md"
    for required in "$project/pyproject.toml" "$runner" \
            "$project/src/foldbindrl/mcts/on_demand_packing_contract.py" \
            "$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_119_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 1191
        fi
    done
    if [ ! -x "$python_bin" ]; then
        echo 'STAGE_119_STATUS=FAIL' | tee "$summary" "$log_file"
        echo 'REASON=PYTHON_NOT_EXECUTABLE' | tee -a "$summary" "$log_file"
        return 1192
    fi

    mkdir -p "$backup/scripts/run"
    cp -p "$runner" "$backup/scripts/run/$(basename "$runner")" || patch_rc=1
    for target in "$module" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || patch_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$module")" "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$module" <<'PY'
"""Persistent, query-addressed cache for deterministic on-demand packing decisions."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.on_demand_packing_contract import (
    OnDemandPackingDecision,
    OnDemandPackingError,
    OnDemandPackingRequest,
)
from foldbindrl.runtime.static_geometry import StaticGeometryContext


PERSISTENT_PACKING_CACHE_CONTRACT = "persistent-on-demand-packing-decision-v1"


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _query_identity(
    request: OnDemandPackingRequest,
    geometry: StaticGeometryContext,
    provider_id: str,
) -> dict[str, Any]:
    if geometry.context_id != request.context_id \
            or geometry.scaffold_id != request.scaffold_id \
            or geometry.pose_id != request.pose_id:
        raise OnDemandPackingError("persistent cache request/static geometry identity differs")
    return {
        "contract": "persistent-on-demand-packing-query-identity-v1",
        "provider_id": provider_id,
        "geometry_fingerprint": geometry.geometry_fingerprint,
        "context_id": request.context_id,
        "scaffold_id": request.scaffold_id,
        "pose_id": request.pose_id,
        "current_sequence": request.current_sequence,
        "position": request.position,
        "target_amino_acid": request.target_amino_acid,
    }


class PersistentOnDemandPackingProvider:
    """Cross-run cache whose key contains all physical decision authority."""

    def __init__(self, provider: Any, *, cache_root: str | Path) -> None:
        self.provider = provider
        self.cache_root = Path(cache_root).expanduser().resolve(strict=False)
        self.cache_root.mkdir(parents=True, exist_ok=True)
        self._provider_directory = self.cache_root / _sha({
            "contract": "persistent-packing-provider-directory-v1",
            "provider_id": self.provider_id,
        })
        self._provider_directory.mkdir(parents=True, exist_ok=True)
        self._memory: dict[str, Mapping[str, Any]] = {}
        self.memory_hit_count = 0
        self.disk_hit_count = 0
        self.miss_count = 0
        self.write_count = 0

    @property
    def provider_id(self) -> str:
        return str(self.provider.provider_id)

    @property
    def persistent_cache_enabled(self) -> bool:
        return True

    def _record(
        self,
        *,
        query_key: str,
        query_identity: Mapping[str, Any],
        decision: OnDemandPackingDecision,
    ) -> dict[str, Any]:
        core = {
            "contract": PERSISTENT_PACKING_CACHE_CONTRACT,
            "query_key": query_key,
            "query_identity": dict(query_identity),
            "provider_id": self.provider_id,
            "feasible": bool(decision.feasible),
            "reason": str(decision.reason),
            "packing_fingerprints": list(decision.packing_fingerprints),
            "evaluated_candidate_count": int(decision.evaluated_candidate_count),
            "source_decision_fingerprint": str(decision.decision_fingerprint),
        }
        return {**core, "record_fingerprint": _sha(core)}

    def _validate_record(
        self,
        value: Any,
        *,
        query_key: str,
        query_identity: Mapping[str, Any],
    ) -> Mapping[str, Any]:
        if not isinstance(value, Mapping) \
                or value.get("contract") != PERSISTENT_PACKING_CACHE_CONTRACT \
                or value.get("query_key") != query_key \
                or value.get("query_identity") != dict(query_identity) \
                or value.get("provider_id") != self.provider_id:
            raise OnDemandPackingError("persistent packing cache record identity differs")
        core = {key: item for key, item in value.items() if key != "record_fingerprint"}
        if value.get("record_fingerprint") != _sha(core):
            raise OnDemandPackingError("persistent packing cache record fingerprint differs")
        packings = value.get("packing_fingerprints")
        if not isinstance(packings, list) \
                or bool(value.get("feasible")) != bool(packings) \
                or any(not isinstance(item, str) or len(item) != 64 for item in packings):
            raise OnDemandPackingError("persistent packing cache physical result differs")
        return value

    def _rebind(
        self, request: OnDemandPackingRequest, record: Mapping[str, Any],
    ) -> OnDemandPackingDecision:
        # request_fingerprint contains search-path bookkeeping. Recreate the
        # decision so an identical physical query can be reused across paths/runs.
        return OnDemandPackingDecision.create(
            request=request,
            provider_id=self.provider_id,
            feasible=bool(record["feasible"]),
            reason=str(record["reason"]),
            packing_fingerprints=tuple(str(value) for value in record["packing_fingerprints"]),
            evaluated_candidate_count=int(record["evaluated_candidate_count"]),
        )

    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision:
        identity = _query_identity(request, geometry, self.provider_id)
        query_key = _sha(identity)
        incumbent = self._memory.get(query_key)
        if incumbent is not None:
            self.memory_hit_count += 1
            return self._rebind(request, incumbent)
        path = self._provider_directory / f"{query_key}.json"
        if path.is_file():
            try:
                value = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as error:
                raise OnDemandPackingError(
                    f"persistent packing cache is unreadable: {error}"
                ) from error
            record = self._validate_record(
                value, query_key=query_key, query_identity=identity,
            )
            self._memory[query_key] = record
            self.disk_hit_count += 1
            return self._rebind(request, record)

        self.miss_count += 1
        decision = self.provider.evaluate(request, geometry)
        if decision.request_fingerprint != request.request_fingerprint \
                or decision.provider_id != self.provider_id:
            raise OnDemandPackingError("persistent cache provider decision identity differs")
        record = self._record(
            query_key=query_key, query_identity=identity, decision=decision,
        )
        payload = canonical(record)
        if path.exists():
            existing = self._validate_record(
                json.loads(path.read_text(encoding="utf-8")),
                query_key=query_key, query_identity=identity,
            )
            if canonical(existing) != payload:
                raise OnDemandPackingError("conflicting persistent packing decision")
            record = existing
        else:
            temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            try:
                os.replace(temporary, path)
            finally:
                if temporary.exists():
                    temporary.unlink()
            self.write_count += 1
        self._memory[query_key] = record
        return decision

    def statistics(self) -> dict[str, Any]:
        return {
            "persistent_packing_cache_enabled": True,
            "persistent_packing_cache_root": str(self.cache_root),
            "persistent_packing_memory_hit_count": self.memory_hit_count,
            "persistent_packing_disk_hit_count": self.disk_hit_count,
            "persistent_packing_miss_count": self.miss_count,
            "persistent_packing_write_count": self.write_count,
            "persistent_packing_resident_entry_count": len(self._memory),
        }


__all__ = [
    "PERSISTENT_PACKING_CACHE_CONTRACT", "PersistentOnDemandPackingProvider",
]
PY

    cat > "$test_file" <<'PY'
from dataclasses import dataclass

from foldbindrl.mcts.on_demand_packing_contract import (
    OnDemandPackingDecision,
    OnDemandPackingRequest,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)


@dataclass(frozen=True)
class Geometry:
    context_id: str = "ctx"
    scaffold_id: str = "HHH"
    pose_id: str = "pose"
    geometry_fingerprint: str = "g" * 64


class Provider:
    provider_id = "bbdep2010-on-demand-packing-provider-v1:" + "p" * 64

    def __init__(self):
        self.calls = 0

    def evaluate(self, request, geometry):
        self.calls += 1
        return OnDemandPackingDecision.create(
            request=request, provider_id=self.provider_id, feasible=True,
            reason="PASS", packing_fingerprints=("f" * 64,),
            evaluated_candidate_count=7,
        )


def _request(*, budget=3, history=()):
    return OnDemandPackingRequest.create(
        context_id="ctx", scaffold_id="HHH", pose_id="pose",
        current_sequence="AAAA", position=1, target_amino_acid="K",
        remaining_budget=budget, mutation_history=history,
    )


def test_persistent_cache_reuses_physical_query_across_path_bookkeeping(tmp_path):
    raw = Provider()
    first = PersistentOnDemandPackingProvider(raw, cache_root=tmp_path)
    one = first.evaluate(_request(budget=3), Geometry())
    assert raw.calls == 1 and first.write_count == 1 and one.feasible

    second = PersistentOnDemandPackingProvider(raw, cache_root=tmp_path)
    two = second.evaluate(
        _request(budget=2, history=((0, "A", "E"),)), Geometry(),
    )
    assert raw.calls == 1
    assert second.disk_hit_count == 1
    assert two.request_fingerprint != one.request_fingerprint
    assert two.feasible and two.packing_fingerprints == one.packing_fingerprints


def test_provider_identity_namespaces_persistent_entries(tmp_path):
    raw = Provider()
    first = PersistentOnDemandPackingProvider(raw, cache_root=tmp_path)
    first.evaluate(_request(), Geometry())
    raw.provider_id = "bbdep2010-on-demand-packing-provider-v1:" + "q" * 64
    second = PersistentOnDemandPackingProvider(raw, cache_root=tmp_path)
    second.evaluate(_request(), Geometry())
    assert raw.calls == 2
PY

    cat > "$doc_file" <<'MD'
# Persistent On-demand Packing Decision Cache v1

Stage 119 adds a cross-run cache around the deterministic BBDep2010 physical-feasibility
provider. The query identity contains provider configuration, immutable geometry,
context/scaffold/pose, the full current sequence and the proposed position/amino acid.

Mutation history and remaining search budget are intentionally excluded from the
physical query key. When two search paths reach the same sequence and propose the same
mutation in the same geometry, the physical packing question is identical. A cached
result is rebound to the current request fingerprint before it is returned.

Provider identity contains the BBDep index, coordinate geometry source, interaction
field and all packing thresholds. Any change automatically creates a separate cache
namespace. Cache records are fingerprinted, immutable after creation and validated on
every disk read. Both feasible and infeasible deterministic decisions are cached.

The cache never stores neural priors, PUCT values, terminal rewards, ESMFold/Boltz2
outputs, replay targets or checkpoints. It therefore improves runtime without turning
historical model output into physical truth.
MD

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1]).resolve()
text = path.read_text(encoding="utf-8")


def replace_once(old: str, new: str, marker: str) -> None:
    global text
    if marker in text:
        return
    count = text.count(old)
    if count != 1:
        raise RuntimeError(
            f"persistent-cache patch anchor differs: expected=1 observed={count} marker={marker}"
        )
    text = text.replace(old, new, 1)


replace_once(
    '''from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
''',
    '''from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
''',
    "from foldbindrl.mcts.persistent_on_demand_packing_cache import (",
)

replace_once(
    '''    parser.add_argument("--on-demand-proposal-multiplier", default=4, type=int)
''',
    '''    parser.add_argument("--on-demand-proposal-multiplier", default=4, type=int)
    parser.add_argument("--persistent-packing-cache-root", type=Path)
''',
    'parser.add_argument("--persistent-packing-cache-root", type=Path)',
)

replace_once(
    '''            packing_provider = CachedOnDemandPackingProvider(raw_packing_provider)
''',
    '''            persistent_cache_root = (
                args.persistent_packing_cache_root.resolve()
                if args.persistent_packing_cache_root is not None
                else args.project_root.resolve() / "cache" / "on_demand_packing_decisions"
            )
            packing_provider = PersistentOnDemandPackingProvider(
                raw_packing_provider, cache_root=persistent_cache_root,
            )
''',
    "packing_provider = PersistentOnDemandPackingProvider(",
)

old = '''            "on_demand_packing_rejection_count": on_demand_rejection_count,
            "execution_scope": (
'''
new = '''            "on_demand_packing_rejection_count": on_demand_rejection_count,
            **(
                packing_provider.statistics()
                if packing_provider is not None else {
                    "persistent_packing_cache_enabled": False,
                }
            ),
            "execution_scope": (
'''
if "persistent_packing_cache_enabled" not in text:
    count = text.count(old)
    if count != 2:
        raise RuntimeError(
            f"search artifact cache-stat anchors differ: expected=2 observed={count}"
        )
    text = text.replace(old, new)

path.write_text(text, encoding="utf-8", newline="\n")
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$runner" >> "$log_file" 2>&1 || patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$module" "$runner" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" "$runner" --help \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            "$project/tests/unit/mcts/test_on_demand_puct_wiring.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
        "$python_bin" - "$runner" <<'PY' \
            >> "$log_file" 2>&1 || static_rc=$?
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_text(encoding="utf-8")
checks = {
    "provider": "PersistentOnDemandPackingProvider" in source,
    "cache_root": "on_demand_packing_decisions" in source,
    "cli_override": "--persistent-packing-cache-root" in source,
    "artifact_statistics": "persistent_packing_cache_enabled" in source,
}
if not all(checks.values()):
    raise SystemExit(f"persistent packing cache wiring failed: {checks}")
print(checks)
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ] \
            || [ "$static_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/scripts/run/$(basename "$runner")" "$runner"
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$module" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_119_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "STATIC_RC=$static_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 1199
    fi

    {
        echo 'STAGE_119_STATUS=PASS'
        echo 'PERSISTENT_ON_DEMAND_PACKING_CACHE_READY=true'
        echo 'CROSS_RUN_PHYSICAL_QUERY_REUSE_READY=true'
        echo 'FULL_SEQUENCE_AND_GEOMETRY_KEY_READY=true'
        echo 'PROVIDER_CONFIG_NAMESPACE_READY=true'
        echo 'FEASIBLE_AND_INFEASIBLE_DECISION_REUSE_READY=true'
        echo 'SEARCH_ARTIFACT_CACHE_STATISTICS_READY=true'
        echo 'NEURAL_POLICY_NOT_CACHED=true'
        echo 'TERMINAL_REWARD_NOT_CACHED=true'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo "CACHE_ROOT=$project/cache/on_demand_packing_decisions"
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "STATIC_RC=$static_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
