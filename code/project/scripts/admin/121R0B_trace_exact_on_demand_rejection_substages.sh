#!/usr/bin/env bash
set -u

# Stage 121R0B -- exact, read-only replay of the 80 provider decisions.
# It installs one diagnostic CLI, then runs it without persistent decision cache.
# No production source, model, checkpoint, mask, threshold, reward, or tree is changed.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
CONFIG="${CONFIG:-$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json}"
INTERNAL="$PROJECT/cache/interleaved_internal_node_evidence/8132d52354d74b3d0baa23e59dacb946811f5b6b7997e0d3a6881a9e62f68bdb.json"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence/692139321729ce010ff5e78c1dc6f6875e03b1337b5fa2c661312070be38064e"
DEST="$PROJECT/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"
RESULT="$OUT_ROOT/121R0B_exact_on_demand_rejection_substages.json"
STDERR="$OUT_ROOT/121R0B_exact_on_demand_rejection_substages.stderr"
SUMMARY="$OUT_ROOT/121R0B_SUMMARY.txt"
LOG="$OUT_ROOT/121R0B_trace_exact_on_demand_rejection_substages.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0b_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p "$staged/scripts/diagnostics" "$backup"
: >"$LOG"

rollback() {
  if [ -f "$backup/audit_exact_on_demand_rejection_substages.py" ]; then
    install -m 750 "$backup/audit_exact_on_demand_rejection_substages.py" "$DEST"
  else
    rm -f "$DEST"
  fi
}

if [ -f "$DEST" ]; then
  cp -p "$DEST" "$backup/audit_exact_on_demand_rejection_substages.py"
fi

cat >"$staged/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import math
from collections import Counter
from dataclasses import asdict
from pathlib import Path
from typing import Any

import foldbindrl.mcts.on_demand_rotamer_packing as runtime_module
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.rotamer_library.bbdep_index import nearest_backbone_bin
from foldbindrl.rotamer_library.geometric_screen import PASS_STATUS
from foldbindrl.rotamer_library.directional_geometry import INTERACTION_PASS_STATUS
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def sha(value: object) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    return value


def project_path(project: Path, value: str) -> Path:
    path = Path(value).expanduser()
    if not path.is_absolute():
        path = project / path
    return path.resolve()


class TraceSession:
    def __init__(self) -> None:
        self.queries: list[dict[str, Any]] = []
        self.query_queue: list[dict[str, Any]] = []
        self.query_index = 0
        self.active_query: dict[str, Any] | None = None
        self.active_candidate: dict[str, Any] | None = None
        self.packer_calls: list[dict[str, Any]] = []

    def prepare(self, provider: BBDepOnDemandPackingProvider, request: OnDemandPackingRequest) -> None:
        self.queries = []
        self.query_queue = []
        self.query_index = 0
        self.active_query = None
        self.active_candidate = None
        self.packer_calls = []

        _, source, static = provider._documents(request)
        bundle = provider.resolver.resolve_bundle(request.context_id)
        sequence = request.current_sequence
        proposed = (
            sequence[: request.position]
            + request.target_amino_acid
            + sequence[request.position + 1 :]
        )
        length = int(static.get("length", len(sequence)))
        order = str(static["amino_acid_order"])
        legal_mask = static["legal_action_mask"]
        opportunity = source["interaction_opportunity"]
        eligible = []
        for position, amino_acid in enumerate(proposed):
            index = order.index(amino_acid)
            if position <= 0 or position >= length - 1:
                continue
            if bool(legal_mask[position][index]) and float(opportunity[position][index]) > 0.0:
                eligible.append((float(opportunity[position][index]), position, amino_acid))
        eligible.sort(
            key=lambda value: (
                value[1] != request.position,
                -value[0],
                value[1],
                value[2],
            )
        )
        eligible = eligible[: provider.config.maximum_active_positions]
        for opportunity_value, position, amino_acid in eligible:
            residue = bundle.residues[position]
            phi = residue.phi_degrees
            psi = residue.psi_degrees
            query = {
                "position": int(position),
                "amino_acid": str(amino_acid),
                "is_proposed_action": (
                    int(position) == int(request.position)
                    and str(amino_acid) == str(request.target_amino_acid)
                ),
                "opportunity": float(opportunity_value),
                "phi_degrees": None if phi is None else float(phi),
                "psi_degrees": None if psi is None else float(psi),
                "phi_bin": None if phi is None else int(nearest_backbone_bin(float(phi))),
                "psi_bin": None if psi is None else int(nearest_backbone_bin(float(psi))),
                "backbone_angles_present": phi is not None and psi is not None,
                "query_attempted": False,
                "query_exception": None,
                "source_candidate_count": 0,
                "retained_candidate_count": 0,
                "candidate_events": [],
            }
            self.queries.append(query)
            if query["backbone_angles_present"]:
                self.query_queue.append(query)

    def next_query(self, amino_acid: str, phi: float, psi: float) -> dict[str, Any]:
        if self.query_index >= len(self.query_queue):
            raise RuntimeError("candidate provider received an unexpected extra query")
        query = self.query_queue[self.query_index]
        self.query_index += 1
        if query["amino_acid"] != str(amino_acid):
            raise RuntimeError("candidate query amino-acid order differs from provider loop")
        if not math.isclose(float(query["phi_degrees"]), float(phi), abs_tol=1e-9) \
                or not math.isclose(float(query["psi_degrees"]), float(psi), abs_tol=1e-9):
            raise RuntimeError("candidate query backbone angles differ from provider loop")
        self.active_query = query
        self.active_candidate = None
        return query


class CandidateProviderTrace:
    def __init__(self, base: Any, trace: TraceSession) -> None:
        self.base = base
        self.trace = trace

    def __getattr__(self, name: str) -> Any:
        return getattr(self.base, name)

    def select(self, amino_acid: str, phi: float, psi: float, **kwargs: Any) -> Any:
        query = self.trace.next_query(amino_acid, phi, psi)
        query["query_attempted"] = True
        try:
            collection = self.base.select(amino_acid, phi, psi, **kwargs)
        except Exception as error:
            query["query_exception"] = f"{type(error).__name__}:{error}"
            raise
        # The collection contract deliberately persists retained candidates,
        # not the raw SQLite row count. The retained count is the physical
        # screen input and is therefore the authoritative trace value here.
        query["source_candidate_count"] = None
        query["retained_candidate_count"] = len(collection.candidates)
        query["retained_probability_mass"] = float(collection.retained_probability_mass)
        return collection


class ExpanderTrace:
    def __init__(self, base: Any, trace: TraceSession) -> None:
        self.base = base
        self.trace = trace

    def __getattr__(self, name: str) -> Any:
        return getattr(self.base, name)

    def expand(self, candidate: Any, **kwargs: Any) -> Any:
        query = self.trace.active_query
        if query is None:
            raise RuntimeError("coordinate expansion occurred without an active BBDep query")
        event = {
            "candidate_id": str(candidate.candidate_id),
            "rank": int(candidate.rank),
            "probability": float(candidate.probability),
            "coordinate_expansion_attempted": True,
            "coordinate_expansion_exception": None,
            "sidechain_heavy_atom_count": 0,
            "coarse_status": None,
            "directional_status": None,
        }
        query["candidate_events"].append(event)
        self.trace.active_candidate = event
        try:
            expanded = self.base.expand(candidate, **kwargs)
            document = runtime_module._runtime_expanded_rotamer_document(expanded)
            event["sidechain_heavy_atom_count"] = len(document.get("atoms", ()))
            return expanded
        except Exception as error:
            event["coordinate_expansion_exception"] = f"{type(error).__name__}:{error}"
            raise


class CoarseTrace:
    def __init__(self, base: Any, trace: TraceSession) -> None:
        self.base = base
        self.trace = trace

    def __getattr__(self, name: str) -> Any:
        return getattr(self.base, name)

    def screen(self, expanded: Any, **kwargs: Any) -> Any:
        event = self.trace.active_candidate
        if event is None:
            raise RuntimeError("coarse screen occurred without an active candidate")
        decision = self.base.screen(expanded, **kwargs)
        event["coarse_status"] = str(decision.status)
        event["coarse_decision"] = asdict(decision)
        return decision


class DirectionalTrace:
    def __init__(self, base: Any, trace: TraceSession) -> None:
        self.base = base
        self.trace = trace

    def __getattr__(self, name: str) -> Any:
        return getattr(self.base, name)

    def evaluate(self, record: Any, **kwargs: Any) -> Any:
        event = self.trace.active_candidate
        query = self.trace.active_query
        if event is None or query is None:
            raise RuntimeError("directional screen occurred without an active candidate")
        if int(record["residue_index_zero_based"]) != int(query["position"]):
            raise RuntimeError("directional record position differs from active query")
        decision = self.base.evaluate(record, **kwargs)
        event["directional_status"] = str(decision["status"])
        event["directional_evaluation"] = decision
        return decision


class PackerTrace:
    def __init__(self, base: Any, trace: TraceSession) -> None:
        self.base = base
        self.trace = trace

    def __getattr__(self, name: str) -> Any:
        return getattr(self.base, name)

    def pack_context(self, records: Any) -> Any:
        packed = self.base.pack_context(records)
        self.trace.packer_calls.append(
            {
                "input_record_count": len(records),
                "node_count": len(packed.get("nodes", ())),
                "solution_count": len(packed.get("solutions", ())),
            }
        )
        return packed


def summarize_query(query: dict[str, Any]) -> dict[str, Any]:
    events = query["candidate_events"]
    coarse = Counter(
        str(event["coarse_status"])
        for event in events
        if event["coarse_status"] is not None
    )
    directional = Counter(
        str(event["directional_status"])
        for event in events
        if event["directional_status"] is not None
    )
    return {
        "position": query["position"],
        "amino_acid": query["amino_acid"],
        "is_proposed_action": query["is_proposed_action"],
        "opportunity": query["opportunity"],
        "phi_degrees": query["phi_degrees"],
        "psi_degrees": query["psi_degrees"],
        "phi_bin": query["phi_bin"],
        "psi_bin": query["psi_bin"],
        "backbone_angles_present": query["backbone_angles_present"],
        "query_attempted": query["query_attempted"],
        "query_exception": query["query_exception"],
        "source_candidate_count": query["source_candidate_count"],
        "retained_candidate_count": query["retained_candidate_count"],
        "coordinate_expansion_count": len(events),
        "coordinate_expansion_exception_count": sum(
            event["coordinate_expansion_exception"] is not None for event in events
        ),
        "nonempty_sidechain_expansion_count": sum(
            int(event["sidechain_heavy_atom_count"]) > 0 for event in events
        ),
        "empty_sidechain_expansion_count": sum(
            int(event["sidechain_heavy_atom_count"]) == 0 for event in events
        ),
        "coarse_status_counts": dict(sorted(coarse.items())),
        "coarse_pass_count": int(coarse.get(PASS_STATUS, 0)),
        "directional_status_counts": dict(sorted(directional.items())),
        "directional_pass_count": int(directional.get(INTERACTION_PASS_STATUS, 0)),
    }


def classify(decision_reason: str, proposed: dict[str, Any]) -> str:
    if not proposed["backbone_angles_present"]:
        return "REJECT_MISSING_BACKBONE_ANGLES"
    if not proposed["query_attempted"]:
        return "ERROR_PROPOSED_BBDEP_QUERY_NOT_ATTEMPTED"
    if proposed["query_exception"] is not None:
        return "ERROR_BBDEP_QUERY"
    if proposed["retained_candidate_count"] == 0:
        return "REJECT_BBDEP_ZERO_CANDIDATES"
    if proposed["coordinate_expansion_exception_count"]:
        return "ERROR_COORDINATE_EXPANSION"
    if proposed["nonempty_sidechain_expansion_count"] == 0:
        return "REJECT_COORDINATE_EXPANSION_EMPTY"
    if proposed["coarse_pass_count"] == 0:
        return "REJECT_COARSE_GEOMETRY"
    if proposed["directional_pass_count"] == 0:
        return "REJECT_DIRECTIONAL_GEOMETRY"
    mapping = {
        "REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS": (
            "REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS"
        ),
        "REJECT_NO_PROPOSAL_CONTAINING_SIMULTANEOUS_PACKING": (
            "REJECT_NO_PROPOSAL_CONTAINING_SIMULTANEOUS_PACKING"
        ),
        "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING": (
            "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
        ),
    }
    return mapping.get(decision_reason, "ERROR_UNCLASSIFIED_POST_DIRECTIONAL_DECISION")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--internal-node-evidence", required=True, type=Path)
    parser.add_argument("--provider-evidence-root", required=True, type=Path)
    parser.add_argument("--expected-proposal-count", type=int, default=80)
    args = parser.parse_args()

    project = args.project_root.resolve()
    config = load_json(args.config.resolve())
    artifacts = config["artifacts"]
    on_demand = config["on_demand_packing"]
    context = project_path(project, artifacts["context"])
    verified = project_path(project, artifacts["verified_contexts"])
    field = project_path(project, artifacts["field"])
    scaffold_root = project_path(project, artifacts["scaffold_root"])
    receptor = project_path(project, on_demand["receptor"])
    index_artifact = project_path(project, on_demand["rotamer_index_artifact"])
    geometry_audit = project_path(project, on_demand["geometry_audit"])

    internal = load_json(args.internal_node_evidence.resolve())
    evidence_docs: dict[str, dict[str, Any]] = {}
    for path in sorted(args.provider_evidence_root.resolve().glob("*.json")):
        document = load_json(path)
        if document.get("evidence_fingerprint") != path.stem:
            raise RuntimeError(f"provider evidence filename differs: {path}")
        evidence_docs[path.stem] = document

    linked: list[tuple[dict[str, Any], dict[str, Any]]] = []
    expected_provider_ids = set()
    for record in internal["records"]:
        for proposal in record["proposals"]:
            fingerprint = str(proposal["provider_evidence_fingerprint"])
            document = evidence_docs.get(fingerprint)
            if document is None:
                raise RuntimeError(f"linked provider evidence is absent: {fingerprint}")
            linked.append((record, document))
            expected_provider_ids.add(str(document["decision_evidence"]["provider_id"]))
    if len(linked) != args.expected_proposal_count:
        raise RuntimeError(f"proposal count differs: {len(linked)}")
    if len(expected_provider_ids) != 1:
        raise RuntimeError("linked requests reference multiple provider identities")
    expected_provider_id = next(iter(expected_provider_ids))

    resolver = StaticGeometryResolver(
        project_root=project,
        context_artifact=context,
        verified_context_artifact=verified,
        field_artifact=field,
        scaffold_root=scaffold_root,
        receptor_path=receptor,
    )

    configs = [OnDemandRotamerPackingConfig()]
    configured = OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=int(on_demand["candidate_limit"]),
        cumulative_probability=float(on_demand["cumulative_probability"]),
    )
    if configured != configs[0]:
        configs.append(configured)
    provider = None
    attempted_provider_ids = []
    for provider_config in configs:
        candidate = BBDepOnDemandPackingProvider(
            project_root=project,
            resolver=resolver,
            context_artifact=context,
            verified_context_artifact=verified,
            index_artifact=index_artifact,
            geometry_audit_artifact=geometry_audit,
            config=provider_config,
        )
        attempted_provider_ids.append(candidate.provider_id)
        if candidate.provider_id == expected_provider_id:
            provider = candidate
            break
        candidate.close()
    if provider is None:
        raise RuntimeError(
            "historical provider configuration cannot be reproduced: "
            + repr(attempted_provider_ids)
        )

    trace = TraceSession()
    provider._candidate_provider = CandidateProviderTrace(provider._candidate_provider, trace)
    provider._expander = ExpanderTrace(provider._expander, trace)
    provider._coarse = CoarseTrace(provider._coarse, trace)
    provider._directional = DirectionalTrace(provider._directional, trace)
    provider._packer = PackerTrace(provider._packer, trace)

    results = []
    stage_counts = Counter()
    proposed_coarse_failures = Counter()
    proposed_directional_failures = Counter()
    exact_decision_match_count = 0
    try:
        for node_record, document in linked:
            action = document["request_action_identity"]
            historical = document["decision_evidence"]
            request = OnDemandPackingRequest.create(
                context_id=str(action["context_id"]),
                scaffold_id=str(action["scaffold_id"]),
                pose_id=str(action["pose_id"]),
                current_sequence=str(action["current_sequence"]),
                position=int(action["position"]),
                target_amino_acid=str(action["target_amino_acid"]),
                remaining_budget=int(action["remaining_budget"]),
                mutation_history=action["mutation_history"],
            )
            if request.request_fingerprint != str(action["request_fingerprint"]):
                raise RuntimeError("reconstructed request fingerprint differs")
            trace.prepare(provider, request)
            geometry = resolver.resolve(request.context_id)
            if geometry.geometry_fingerprint != str(action["geometry_fingerprint"]):
                raise RuntimeError("reconstructed static geometry fingerprint differs")
            decision = provider.evaluate(request, geometry)
            if trace.query_index != len(trace.query_queue):
                raise RuntimeError("provider did not consume the expected query inventory")
            exact = (
                decision.decision_fingerprint == str(historical["decision_fingerprint"])
                and decision.reason == str(historical["reason"])
                and bool(decision.feasible) == bool(historical["feasible"])
                and decision.evaluated_candidate_count
                == int(historical["evaluated_candidate_count"])
            )
            if not exact:
                raise RuntimeError(
                    "exact provider decision replay differs for request "
                    + request.request_fingerprint
                )
            exact_decision_match_count += 1
            query_summaries = [summarize_query(value) for value in trace.queries]
            proposed_values = [
                value for value in query_summaries if value["is_proposed_action"]
            ]
            if len(proposed_values) != 1:
                raise RuntimeError("exactly one proposed query trace is required")
            proposed = proposed_values[0]
            stage = classify(decision.reason, proposed)
            stage_counts[stage] += 1
            for status, count in proposed["coarse_status_counts"].items():
                if status != PASS_STATUS:
                    proposed_coarse_failures[status] += int(count)
            for status, count in proposed["directional_status_counts"].items():
                if status != INTERACTION_PASS_STATUS:
                    proposed_directional_failures[status] += int(count)
            results.append(
                {
                    "node_id": str(node_record["node_id"]),
                    "root_id": str(node_record["root_id"]),
                    "request_fingerprint": request.request_fingerprint,
                    "provider_evidence_fingerprint": str(document["evidence_fingerprint"]),
                    "context_id": request.context_id,
                    "scaffold_id": request.scaffold_id,
                    "position": request.position,
                    "target_amino_acid": request.target_amino_acid,
                    "mutation_depth": len(request.mutation_history),
                    "historical_reason": str(historical["reason"]),
                    "replayed_reason": decision.reason,
                    "exact_decision_reproduced": exact,
                    "rejection_substage": stage,
                    "proposed_action_trace": proposed,
                    "eligible_query_count": len(query_summaries),
                    "packer_calls": trace.packer_calls,
                }
            )
    finally:
        provider.close()

    payload = {
        "status": "PASS",
        "contract": "stage121r0b-exact-on-demand-rejection-substage-trace-v1",
        "source_processing": "READ_ONLY_EXACT_REPLAY",
        "historical_provider_id": expected_provider_id,
        "historical_provider_configuration_reproduced": True,
        "audited_proposal_count": len(results),
        "exact_decision_reproduction_count": exact_decision_match_count,
        "rejection_substage_counts": dict(sorted(stage_counts.items())),
        "proposed_coarse_failure_status_counts": dict(
            sorted(proposed_coarse_failures.items())
        ),
        "proposed_directional_failure_status_counts": dict(
            sorted(proposed_directional_failures.items())
        ),
        "records": results,
        "model_and_checkpoint_changed": False,
        "policy_changed": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
    }
    payload["audit_fingerprint"] = sha(payload)
    print(json.dumps(payload, sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    main()
PY

PATCH_RC=0
install -m 750 \
  "$staged/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py" \
  "$DEST" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$DEST" || SYNTAX_RC=$?

HELP_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" --help >/dev/null || HELP_RC=$?

RUN_RC=1
if [ "$PATCH_RC" -eq 0 ] && [ "$SYNTAX_RC" -eq 0 ] && [ "$HELP_RC" -eq 0 ]; then
  PYTHONPATH="$PROJECT/src" \
  "$PYTHON" "$DEST" \
    --project-root "$PROJECT" \
    --config "$CONFIG" \
    --internal-node-evidence "$INTERNAL" \
    --provider-evidence-root "$EVIDENCE_ROOT" \
    --expected-proposal-count 80 \
    >"$RESULT" 2>"$STDERR"
  RUN_RC=$?
fi

AUDIT_RC=1
if [ "$RUN_RC" -eq 0 ]; then
  "$PYTHON" - "$RESULT" <<'PY' >"$SUMMARY"
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)

print("STAGE_121R0B_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY_EXACT_REPLAY")
print(f"AUDITED_PROPOSAL_COUNT={value['audited_proposal_count']}")
print(f"EXACT_DECISION_REPRODUCTION_COUNT={value['exact_decision_reproduction_count']}")
for name, count in value["rejection_substage_counts"].items():
    print(f"SUBSTAGE_{name}={count}")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("POLICY_CHANGED=false")
print("ACTION_MASK_CHANGED=false")
print("PHYSICAL_THRESHOLDS_CHANGED=false")
print("TERMINAL_REWARD_CHANGED=false")
print("PERSISTENT_PACKING_CACHE_WRITTEN=false")
print("GPU_REQUIRED=false")
print("NEXT_ACTION=REVIEW_SUBSTAGE_COUNTS_BEFORE_ANY_PRODUCTION_PATCH")
PY
  AUDIT_RC=$?
fi

cat "$STDERR" >>"$LOG" 2>/dev/null || true
cat "$RESULT" >>"$LOG" 2>/dev/null || true
printf '\n' >>"$LOG"
cat "$SUMMARY" >>"$LOG" 2>/dev/null || true

if [ "$PATCH_RC" -ne 0 ] || [ "$SYNTAX_RC" -ne 0 ] \
    || [ "$HELP_RC" -ne 0 ] || [ "$RUN_RC" -ne 0 ] || [ "$AUDIT_RC" -ne 0 ]; then
  rollback
  cat >"$SUMMARY" <<EOF
STAGE_121R0B_STATUS=FAIL
PATCH_RC=$PATCH_RC
SYNTAX_RC=$SYNTAX_RC
HELP_RC=$HELP_RC
RUN_RC=$RUN_RC
AUDIT_RC=$AUDIT_RC
ROLLBACK_APPLIED=true
MODEL_AND_CHECKPOINT_CHANGED=false
RESULT=$RESULT
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 121
fi

cat "$SUMMARY"
printf 'DIAGNOSTIC=%s\nRESULT=%s\nSTDERR=%s\nLOG=%s\n' \
  "$DEST" "$RESULT" "$STDERR" "$LOG"
