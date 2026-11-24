#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F4
# Wire the audited F3 real on-demand provider into Production PUCT behind an
# explicit CLI feature flag. Install and regression-test only; do not launch GPU.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report backup summary
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f4_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F4_SUMMARY.txt"
    mkdir -p "$backup" "$log_root"

    local executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local runner="$project/scripts/run/run_gpu3_packing_puct_search.py"
    local test_file="$project/tests/unit/mcts/test_on_demand_puct_wiring.py"
    local doc_file="$project/docs/architecture/on_demand_packing_production_puct_wiring_v1.md"
    for required in "$executor" "$runner" \
        "$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py" \
        "$project/src/foldbindrl/runtime/static_geometry_resolver.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F4_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary"
            return 44
        fi
    done
    if [ ! -x "$python_bin" ]; then
        echo 'STAGE_117F4_STATUS=FAIL' | tee "$summary"
        echo 'REASON=PYTHON_NOT_EXECUTABLE' | tee -a "$summary"
        return 45
    fi

    for relative in \
        src/foldbindrl/mcts/packing_puct_executor.py \
        scripts/run/run_gpu3_packing_puct_search.py; do
        mkdir -p "$backup/$(dirname "$relative")"
        cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
    done
    mkdir -p "$(dirname "$test_file")" "$(dirname "$doc_file")"
    if [ -f "$test_file" ]; then
        mkdir -p "$backup/tests/unit/mcts"
        cp -p "$test_file" "$backup/tests/unit/mcts/$(basename "$test_file")"
    else
        echo 'tests/unit/mcts/test_on_demand_puct_wiring.py' >> "$backup/CREATED_FILES.txt"
    fi
    if [ -f "$doc_file" ]; then
        mkdir -p "$backup/docs/architecture"
        cp -p "$doc_file" "$backup/docs/architecture/$(basename "$doc_file")"
    else
        echo 'docs/architecture/on_demand_packing_production_puct_wiring_v1.md' >> "$backup/CREATED_FILES.txt"
    fi

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1]).resolve()


def replace_once(path: Path, old: str, new: str, marker: str) -> None:
    text = path.read_text(encoding="utf-8")
    if marker in text:
        return
    if text.count(old) != 1:
        raise RuntimeError(f"patch anchor not recognized in {path}: {marker}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")


executor = project / "src/foldbindrl/mcts/packing_puct_executor.py"

replace_once(
    executor,
    "from foldbindrl.model.policy_value_input import PolicyValueInput\n",
    "from foldbindrl.model.policy_value_input import PolicyValueInput\n"
    "from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest\n",
    "from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest",
)

replace_once(
    executor,
    '''    def __init__(self) -> None:
        self.packing_encoder = PackingPolicyFeatureEncoder()
''',
    '''    def __init__(self, *, on_demand_mode: bool = False) -> None:
        self.packing_encoder = PackingPolicyFeatureEncoder()
        self.on_demand_mode = bool(on_demand_mode)
''',
    "self.on_demand_mode = bool(on_demand_mode)",
)

replace_once(
    executor,
    '''        packing = self.packing_encoder.encode(
            context=context,
            sequence=node.sequence,
            viable_packing_fingerprints=node.viable_packing_fingerprints,
            rotamer_assignments=node.rotamer_assignments,
        )
        packing_mask = packing.packing_action_mask.copy()
        for position, _ in node.rotamer_assignments:
            packing_mask[position, :] = False
        effective = state_action & packing_mask
        if node.remaining_budget <= 0 or not bool(effective.any()):
            node.terminal_compatible_packing_fingerprints = \\
                packing.terminal_compatible_packing_fingerprints
            return None
''',
    '''        if self.on_demand_mode:
            # Preserve the trained tensor schema, but do not let the historical
            # packing inventory define the action universe. The real provider
            # validates a bounded Policy/PUCT proposal set during expansion.
            packing_mask = state_action.copy()
            for position, _ in node.rotamer_assignments:
                packing_mask[position, :] = False
            packing_action_features = initial_sample.packing_action_features.copy()
            packing_state_features = initial_sample.packing_state_features.copy()
            terminal_packings = node.viable_packing_fingerprints
            packing_feature_fingerprint = sha({
                "contract": "on-demand-dynamic-packing-feature-view-v1",
                "node_id": node.node_id,
                "packing_mask": packing_mask.tolist(),
                "runtime_packing_fingerprints": list(terminal_packings),
            })
        else:
            packing = self.packing_encoder.encode(
                context=context,
                sequence=node.sequence,
                viable_packing_fingerprints=node.viable_packing_fingerprints,
                rotamer_assignments=node.rotamer_assignments,
            )
            packing_mask = packing.packing_action_mask.copy()
            for position, _ in node.rotamer_assignments:
                packing_mask[position, :] = False
            packing_action_features = packing.packing_action_features
            packing_state_features = packing.packing_state_features
            terminal_packings = packing.terminal_compatible_packing_fingerprints
            packing_feature_fingerprint = packing.feature_fingerprint
        effective = state_action & packing_mask
        if node.remaining_budget <= 0 or not bool(effective.any()):
            node.terminal_compatible_packing_fingerprints = terminal_packings
            return None
''',
    '"on-demand-dynamic-packing-feature-view-v1"',
)

replace_once(
    executor,
    '''            "packing_feature_fingerprint": packing.feature_fingerprint,
''',
    '''            "packing_feature_fingerprint": packing_feature_fingerprint,
            "packing_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
''',
    '"packing_mode": "ON_DEMAND"',
)

replace_once(
    executor,
    '''        node.terminal_compatible_packing_fingerprints = \\
            packing.terminal_compatible_packing_fingerprints
        return PackingAwarePolicyValueSample(
''',
    '''        node.terminal_compatible_packing_fingerprints = terminal_packings
        return PackingAwarePolicyValueSample(
''',
    "node.terminal_compatible_packing_fingerprints = terminal_packings\n"
    "        return PackingAwarePolicyValueSample(",
)

replace_once(
    executor,
    '''            packing_action_features=packing.packing_action_features,
            packing_state_features=packing.packing_state_features,
''',
    '''            packing_action_features=packing_action_features,
            packing_state_features=packing_state_features,
''',
    "packing_action_features=packing_action_features",
)

replace_once(
    executor,
    '''        maximum_branching: int,
        c_puct: float,
    ) -> None:
''',
    '''        maximum_branching: int,
        c_puct: float,
        packing_provider: Any | None = None,
        static_geometry: Any | None = None,
        maximum_on_demand_proposals: int | None = None,
    ) -> None:
''',
    "maximum_on_demand_proposals: int | None = None",
)

replace_once(
    executor,
    '''        self.transition = PackingConstraintTransition()
        self.root = SearchNode(
''',
    '''        self.transition = PackingConstraintTransition()
        self.packing_provider = packing_provider
        self.static_geometry = static_geometry
        self.on_demand_mode = packing_provider is not None
        if self.on_demand_mode and static_geometry is None:
            raise PackingPUCTError("on-demand packing requires resolved static geometry")
        self.maximum_on_demand_proposals = int(
            maximum_on_demand_proposals
            if maximum_on_demand_proposals is not None
            else max(self.maximum_branching, self.maximum_branching * 4)
        )
        if self.maximum_on_demand_proposals < self.maximum_branching:
            raise PackingPUCTError("on-demand proposal budget is below branching budget")
        self.on_demand_request_count = 0
        self.on_demand_feasible_count = 0
        self.on_demand_rejection_count = 0
        self.root = SearchNode(
''',
    "self.on_demand_request_count = 0",
)

old_expand = '''        candidates.sort(key=lambda value: (-value[0], value[1], value[2]))
        candidates = candidates[:self.maximum_branching]
        prior_total = sum(value[0] for value in candidates)
        for probability, position, amino_acid in candidates:
            packing_state = ViablePackingState(
                node.context_id, node.viable_packing_fingerprints, node.rotamer_assignments,
            )
            next_packing = self.transition.transition(
                self.context, packing_state, position, amino_acid,
            )
            previous = node.sequence[position]
            sequence = node.sequence[:position] + amino_acid + node.sequence[position + 1:]
            action = SearchAction(position, amino_acid, probability / max(prior_total, 1e-12))
            child = SearchNode(
                context_id=node.context_id, sequence=sequence,
                mutation_history=node.mutation_history + ((position, previous, amino_acid),),
                remaining_budget=node.remaining_budget - 1,
                viable_packing_fingerprints=next_packing.viable_packing_fingerprints,
                rotamer_assignments=next_packing.rotamer_assignments,
                prior=action.prior, parent=node, action_from_parent=action,
            )
            if child.node_id in self.nodes:
                continue
            node.children[action.key] = child
            self.nodes[child.node_id] = child
        node.expanded = True
'''
new_expand = '''        candidates.sort(key=lambda value: (-value[0], value[1], value[2]))
        proposal_limit = (
            self.maximum_on_demand_proposals if self.on_demand_mode
            else self.maximum_branching
        )
        candidates = candidates[:proposal_limit]
        accepted = []
        for probability, position, amino_acid in candidates:
            previous = node.sequence[position]
            if self.on_demand_mode:
                request = OnDemandPackingRequest.create(
                    context_id=node.context_id,
                    scaffold_id=str(self.task["scaffold_id"]),
                    pose_id=str(self.task["pose_id"]),
                    current_sequence=node.sequence,
                    position=position,
                    target_amino_acid=amino_acid,
                    remaining_budget=node.remaining_budget,
                    mutation_history=node.mutation_history,
                )
                decision = self.packing_provider.evaluate(request, self.static_geometry)
                self.on_demand_request_count += 1
                if not decision.feasible:
                    self.on_demand_rejection_count += 1
                    continue
                self.on_demand_feasible_count += 1
                next_fingerprints = decision.packing_fingerprints
                assignment_map = dict(node.rotamer_assignments)
                assignment_map[position] = amino_acid
                next_assignments = tuple(sorted(assignment_map.items()))
            else:
                packing_state = ViablePackingState(
                    node.context_id, node.viable_packing_fingerprints,
                    node.rotamer_assignments,
                )
                next_packing = self.transition.transition(
                    self.context, packing_state, position, amino_acid,
                )
                next_fingerprints = next_packing.viable_packing_fingerprints
                next_assignments = next_packing.rotamer_assignments
            accepted.append((
                probability, position, amino_acid, previous,
                next_fingerprints, next_assignments,
            ))
            if len(accepted) >= self.maximum_branching:
                break
        prior_total = sum(value[0] for value in accepted)
        for probability, position, amino_acid, previous, next_fingerprints, next_assignments in accepted:
            sequence = node.sequence[:position] + amino_acid + node.sequence[position + 1:]
            action = SearchAction(position, amino_acid, probability / max(prior_total, 1e-12))
            child = SearchNode(
                context_id=node.context_id, sequence=sequence,
                mutation_history=node.mutation_history + ((position, previous, amino_acid),),
                remaining_budget=node.remaining_budget - 1,
                viable_packing_fingerprints=tuple(next_fingerprints),
                rotamer_assignments=tuple(next_assignments),
                prior=action.prior, parent=node, action_from_parent=action,
                terminal_compatible_packing_fingerprints=tuple(next_fingerprints),
            )
            if child.node_id in self.nodes:
                continue
            node.children[action.key] = child
            self.nodes[child.node_id] = child
        node.expanded = True
'''
replace_once(executor, old_expand, new_expand, "proposal_limit = (")

replace_once(
    executor,
    '''            "native_terminal_backup_count": 0,
            "root_policy_target_status": "PROVISIONAL_PENDING_NATIVE_TERMINAL",
''',
    '''            "native_terminal_backup_count": 0,
            "packing_runtime_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
            "on_demand_packing_request_count": self.on_demand_request_count,
            "on_demand_packing_feasible_count": self.on_demand_feasible_count,
            "on_demand_packing_rejection_count": self.on_demand_rejection_count,
            "root_policy_target_status": "PROVISIONAL_PENDING_NATIVE_TERMINAL",
''',
    '"on_demand_packing_request_count": self.on_demand_request_count',
)

runner = project / "scripts/run/run_gpu3_packing_puct_search.py"
replace_once(
    runner,
    "import torch\n",
    '''import torch

from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
''',
    "from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver",
)

replace_once(
    runner,
    '''    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
''',
    '''    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--on-demand-packing", action="store_true")
    parser.add_argument("--rotamer-index-artifact", type=Path)
    parser.add_argument("--geometry-audit", type=Path)
    parser.add_argument("--receptor", type=Path)
    parser.add_argument("--on-demand-candidate-limit", default=16, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.99, type=float)
    parser.add_argument("--on-demand-proposal-multiplier", default=4, type=int)
    parser.add_argument("--task-limit", default=0, type=int)
    parser.add_argument("--simulation-limit", default=0, type=int)
''',
    'parser.add_argument("--on-demand-packing", action="store_true")',
)

replace_once(
    runner,
    '''        config = workplan["search_config"]
        trees = []
        for task in workplan["tasks"]:
''',
    '''        config = workplan["search_config"]
        if args.task_limit < 0 or args.simulation_limit < 0 \\
                or args.on_demand_proposal_multiplier < 1:
            raise PackingPUCTError("canary limits or proposal multiplier are invalid")
        resolver = None
        raw_packing_provider = None
        packing_provider = None
        if args.on_demand_packing:
            if args.rotamer_index_artifact is None or args.geometry_audit is None \\
                    or args.receptor is None:
                raise PackingPUCTError("on-demand packing runtime assets are incomplete")
            resolver = StaticGeometryResolver(
                project_root=args.project_root,
                context_artifact=args.context_artifact,
                verified_context_artifact=args.verified_context_artifact,
                field_artifact=args.field_artifact,
                scaffold_root=args.scaffold_root,
                receptor_path=args.receptor,
            )
            raw_packing_provider = BBDepOnDemandPackingProvider(
                project_root=args.project_root,
                resolver=resolver,
                context_artifact=args.context_artifact,
                verified_context_artifact=args.verified_context_artifact,
                index_artifact=args.rotamer_index_artifact,
                geometry_audit_artifact=args.geometry_audit,
                config=OnDemandRotamerPackingConfig(
                    maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                    cumulative_probability=args.on_demand_cumulative_probability,
                ),
            )
            packing_provider = CachedOnDemandPackingProvider(raw_packing_provider)
        task_values = list(workplan["tasks"])
        if args.task_limit:
            task_values = task_values[:args.task_limit]
        trees = []
        for task in task_values:
''',
    "raw_packing_provider = None",
)

replace_once(
    runner,
    '''                maximum_branching=int(config["maximum_branching"]), c_puct=float(config["c_puct"]),
            ))
        encoder = DynamicPackingSampleEncoder()
''',
    '''                maximum_branching=int(config["maximum_branching"]), c_puct=float(config["c_puct"]),
                packing_provider=packing_provider,
                static_geometry=(resolver.resolve(str(task["context_id"])) if resolver else None),
                maximum_on_demand_proposals=(
                    int(config["maximum_branching"]) * args.on_demand_proposal_multiplier
                ),
            ))
        encoder = DynamicPackingSampleEncoder(on_demand_mode=args.on_demand_packing)
''',
    "DynamicPackingSampleEncoder(on_demand_mode=args.on_demand_packing)",
)

replace_once(
    runner,
    '''        simulations = int(config["simulations_per_root"])
''',
    '''        simulations = (
            args.simulation_limit if args.simulation_limit
            else int(config["simulations_per_root"])
        )
''',
    "args.simulation_limit if args.simulation_limit",
)

replace_once(
    runner,
    '''        requests = [request for result in results for request in result["terminal_requests"]]
        expected = len(trees) * simulations
''',
    '''        requests = [request for result in results for request in result["terminal_requests"]]
        on_demand_request_count = sum(
            int(value.get("on_demand_packing_request_count", 0)) for value in results
        )
        on_demand_feasible_count = sum(
            int(value.get("on_demand_packing_feasible_count", 0)) for value in results
        )
        on_demand_rejection_count = sum(
            int(value.get("on_demand_packing_rejection_count", 0)) for value in results
        )
        expected = len(trees) * simulations
''',
    "on_demand_request_count = sum(",
)

text = runner.read_text(encoding="utf-8")
metadata_marker = '"on_demand_packing_provider_id": ('
if text.count(metadata_marker) < 2:
    old = '''            "native_terminal_tree_backup_count": 0,
            "provisional_policy_target_count": len(results),
'''
    new = '''            "native_terminal_tree_backup_count": 0,
            "packing_runtime_mode": "ON_DEMAND" if args.on_demand_packing else "PRECOMPUTED",
            "on_demand_packing_provider_id": (
                packing_provider.provider_id if packing_provider is not None else None
            ),
            "on_demand_packing_request_count": on_demand_request_count,
            "on_demand_packing_feasible_count": on_demand_feasible_count,
            "on_demand_packing_rejection_count": on_demand_rejection_count,
            "execution_scope": (
                "CANARY" if args.task_limit or args.simulation_limit else "FULL"
            ),
            "provisional_policy_target_count": len(results),
'''
    match_count = text.count(old)
    if match_count != 2:
        raise RuntimeError(
            f"runner artifact/stdout metadata anchors differ: expected=2, observed={match_count}"
        )
    text = text.replace(old, new)
    runner.write_text(text, encoding="utf-8", newline="\n")

replace_once(
    runner,
    '''        expected = len(trees) * simulations
''',
    '''        if args.on_demand_packing and (
            on_demand_request_count < 1 or on_demand_feasible_count < 1
        ):
            raise PackingPUCTError(
                "on-demand packing canary observed no requests or no feasible child"
            )
        expected = len(trees) * simulations
''',
    "on-demand packing canary observed no requests or no feasible child",
)
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$project" > "$report/patch.log" 2>&1 || patch_rc=$?
    fi

    cat > "$test_file" <<'PY'
from types import SimpleNamespace
import numpy as np

from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree


class FakeProvider:
    provider_id = "fake-positive-control"

    def evaluate(self, request, geometry):
        feasible = request.position == 1 and request.target_amino_acid == "K"
        return SimpleNamespace(
            feasible=feasible,
            packing_fingerprints=(("f" * 64,) if feasible else ()),
        )


def test_on_demand_tree_only_creates_provider_verified_child():
    task = {
        "task_id": "task", "root_id": "root", "context_id": "ctx",
        "scaffold_id": "HHH", "pose_id": "pose",
        "initial_state": {
            "context_id": "ctx", "sequence": "AAAA", "mutation_history": [],
            "remaining_budget": 3, "viable_packing_fingerprints": ["old"],
            "rotamer_assignments": [],
        },
    }
    tree = PackingPUCTTree(
        task=task, root_record={}, verified_context={}, maximum_branching=2,
        c_puct=1.5, packing_provider=FakeProvider(), static_geometry=object(),
        maximum_on_demand_proposals=4,
    )
    policy = np.zeros((4, 20), dtype=np.float32)
    order = "ACDEFGHIKLMNPQRSTVWY"
    policy[1, order.index("K")] = 0.9
    policy[2, order.index("E")] = 0.8
    tree.expand(tree.root, policy)
    assert list(tree.root.children) == ["1:K"]
    child = tree.root.children["1:K"]
    assert child.viable_packing_fingerprints == ("f" * 64,)
    assert child.terminal_compatible_packing_fingerprints == ("f" * 64,)
    assert tree.on_demand_request_count == 2
    assert tree.on_demand_feasible_count == 1
    assert tree.on_demand_rejection_count == 1
PY

    cat > "$doc_file" <<'MD'
# Production PUCT On-demand Packing Wiring v1

Stage 117F4 replaces the historical precomputed packing inventory as the Production
MCTS action-universe boundary only when the explicit `--on-demand-packing` flag is used.
Legacy mode remains available and unchanged.

In on-demand mode the dynamic encoder preserves the trained `Lx20x4` and `D7` tensor
shapes, exposes the topology/state action mask to neural ranking, and does not treat the
old packing mask as legal-action authority. PUCT ranks a bounded proposal pool. The real
BBDep2010 provider then rebuilds sequence-conditioned rotamers and simultaneous packing;
only feasible decisions create children. Runtime packing fingerprints are attached to
the exact resulting sequence and become terminal-portfolio evidence.

The GPU3 canary limits roots and simulations and does not write a production search
artifact. It must observe provider requests, both real decisions and at least one
feasible child before the full learning cycle is resumed. Root Dirichlet Noise and
Cross-generation Portfolio Exclusion remain orthogonal and intact.
MD

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$executor" "$runner" "$test_file" \
            > "$report/syntax.log" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            > "$report/import.log" 2>&1 || import_rc=$?
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder, PackingPUCTTree
assert DynamicPackingSampleEncoder(on_demand_mode=True).on_demand_mode is True
print("ON_DEMAND_PRODUCTION_PUCT_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/mcts/test_packing_puct_executor.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            "$project/tests/unit/mcts/test_on_demand_rotamer_packing.py" \
            "$project/tests/unit/mcts/test_on_demand_rotamer_runtime_document.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_positive_control.py" \
            "$test_file" -p no:cacheprovider \
            > "$report/tests.log" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/src/foldbindrl/mcts/packing_puct_executor.py" "$executor"
        cp -p "$backup/scripts/run/run_gpu3_packing_puct_search.py" "$runner"
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        [ -f "$backup/tests/unit/mcts/$(basename "$test_file")" ] && \
            cp -p "$backup/tests/unit/mcts/$(basename "$test_file")" "$test_file"
        [ -f "$backup/docs/architecture/$(basename "$doc_file")" ] && \
            cp -p "$backup/docs/architecture/$(basename "$doc_file")" "$doc_file"
        {
            echo 'STAGE_117F4_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
        } | tee "$summary"
        return 46
    fi

    {
        echo 'STAGE_117F4_STATUS=PASS'
        echo 'ON_DEMAND_PACKING_PRODUCTION_PUCT_WIRING_READY=true'
        echo 'NEURAL_BOUNDED_PROPOSAL_RANKING_READY=true'
        echo 'REAL_PROVIDER_CHILD_ADMISSION_READY=true'
        echo 'SEQUENCE_BOUND_RUNTIME_PACKING_STATE_READY=true'
        echo 'LEGACY_PRECOMPUTED_MODE_PRESERVED=true'
        echo 'ROOT_DIRICHLET_WIRING_PRESERVED=true'
        echo 'CROSS_GENERATION_EXCLUSION_PRESERVED=true'
        echo 'GPU3_CANARY_PENDING=true'
        echo 'FULL_EXPLORE02_RESUMED=false'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
    } | tee "$summary"
}

main "$@"
exit $?
