#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F29A_R1"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_ROOT="$PROJECT/backups/stage${STAGE}/${STAMP}"
LOG="/tmp/a_x/${STAGE}_repair_on_demand_feature_semantics.log"
REPORT="/tmp/a_x/${STAGE}_repair_on_demand_feature_semantics.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TEST_AUTH="$PROJECT/tests/unit/training/test_policy_action_mask_authority.py"
TEST_NEW="$PROJECT/tests/unit/model/test_on_demand_packing_feature_semantics.py"

EXPECTED_MODEL_SHA="75027dab7449904f674947e4e7a3c2c3a2ff03e220b59f5f9affb440db3a03c7"
EXPECTED_EXECUTOR_SHA="f958ea7b4f778a983e4c7900efaad910102c55cab93be4e0775bb4b6e1f24785"
EXPECTED_AUTHORITY_SHA="780303ec3b832f91d93143cef9fccb79125d4bc9854052d01a8212ee45b6732a"
EXPECTED_TEST_AUTH_SHA="3f6e5e83bf8d650930db1f829555b0bae65d408f936eb87cbdd0cbc6b2188094"

WAVE="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"
BACKUP_COMMIT="$PROJECT/cache/interleaved_native_terminal_backup_commits/adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
CHECKPOINT="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="${SCAFFOLD_ROOT:-$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds}"

mkdir -p /tmp/a_x
: > "$LOG"

fail() {
    local reason="$1"
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=$reason"
    echo "LOG=$LOG"
    echo "BACKUP_ROOT=$BACKUP_ROOT"
    exit 1
}

sha_of() {
    sha256sum "$1" | awk '{print $1}'
}

require_sha() {
    local path="$1"
    local expected="$2"
    [ -f "$path" ] || fail "MISSING_FILE:$path"
    local observed
    observed="$(sha_of "$path")"
    [ "$observed" = "$expected" ] || fail "BASELINE_SHA_MISMATCH:$path:$observed"
}

rollback() {
    set +e
    if [ -d "$BACKUP_ROOT" ]; then
        [ -f "$BACKUP_ROOT/src/foldbindrl/model/packing_aware_policy_value.py" ] && \
            cp -p "$BACKUP_ROOT/src/foldbindrl/model/packing_aware_policy_value.py" "$MODEL"
        [ -f "$BACKUP_ROOT/src/foldbindrl/mcts/packing_puct_executor.py" ] && \
            cp -p "$BACKUP_ROOT/src/foldbindrl/mcts/packing_puct_executor.py" "$EXECUTOR"
        [ -f "$BACKUP_ROOT/src/foldbindrl/training/policy_action_mask_authority.py" ] && \
            cp -p "$BACKUP_ROOT/src/foldbindrl/training/policy_action_mask_authority.py" "$AUTHORITY"
        [ -f "$BACKUP_ROOT/tests/unit/training/test_policy_action_mask_authority.py" ] && \
            cp -p "$BACKUP_ROOT/tests/unit/training/test_policy_action_mask_authority.py" "$TEST_AUTH"
        if [ -f "$BACKUP_ROOT/TEST_NEW_ABSENT" ]; then
            rm -f "$TEST_NEW"
        elif [ -f "$BACKUP_ROOT/tests/unit/model/test_on_demand_packing_feature_semantics.py" ]; then
            cp -p "$BACKUP_ROOT/tests/unit/model/test_on_demand_packing_feature_semantics.py" "$TEST_NEW"
        fi
    fi
    echo "ROLLBACK_COMPLETE=true" | tee -a "$LOG"
}

trap 'rc=$?; if [ "$rc" -ne 0 ]; then rollback; fi' EXIT

cd "$PROJECT" || fail "PROJECT_NOT_FOUND"

require_sha "$MODEL" "$EXPECTED_MODEL_SHA"
require_sha "$EXECUTOR" "$EXPECTED_EXECUTOR_SHA"
require_sha "$AUTHORITY" "$EXPECTED_AUTHORITY_SHA"
require_sha "$TEST_AUTH" "$EXPECTED_TEST_AUTH_SHA"

for path in "$WAVE" "$BACKUP_COMMIT" "$LEDGER" "$CHECKPOINT" \
            "$CONTEXT" "$VERIFIED" "$ROOTS" "$FEATURES" "$FIELD"; do
    [ -f "$path" ] || fail "MISSING_AUTHORITY_OR_INPUT:$path"
done

mkdir -p \
    "$BACKUP_ROOT/src/foldbindrl/model" \
    "$BACKUP_ROOT/src/foldbindrl/mcts" \
    "$BACKUP_ROOT/src/foldbindrl/training" \
    "$BACKUP_ROOT/tests/unit/training" \
    "$BACKUP_ROOT/tests/unit/model"

cp -p "$MODEL" "$BACKUP_ROOT/src/foldbindrl/model/packing_aware_policy_value.py"
cp -p "$EXECUTOR" "$BACKUP_ROOT/src/foldbindrl/mcts/packing_puct_executor.py"
cp -p "$AUTHORITY" "$BACKUP_ROOT/src/foldbindrl/training/policy_action_mask_authority.py"
cp -p "$TEST_AUTH" "$BACKUP_ROOT/tests/unit/training/test_policy_action_mask_authority.py"
if [ -f "$TEST_NEW" ]; then
    cp -p "$TEST_NEW" "$BACKUP_ROOT/tests/unit/model/test_on_demand_packing_feature_semantics.py"
else
    : > "$BACKUP_ROOT/TEST_NEW_ABSENT"
fi

{
    echo "BACKUP_ROOT=$BACKUP_ROOT"
    echo "BASELINE_MODEL_SHA=$EXPECTED_MODEL_SHA"
    echo "BASELINE_EXECUTOR_SHA=$EXPECTED_EXECUTOR_SHA"
    echo "BASELINE_AUTHORITY_SHA=$EXPECTED_AUTHORITY_SHA"
} >> "$LOG"

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$MODEL" "$EXECUTOR" "$AUTHORITY" <<'PY' >>"$LOG" 2>&1
from pathlib import Path
import sys

model_path = Path(sys.argv[1])
executor_path = Path(sys.argv[2])
authority_path = Path(sys.argv[3])

def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected exactly one source anchor, observed {count}")
    return text.replace(old, new, 1)

text = model_path.read_text()

old = '''@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueSample:
    base: PolicyValueSample
    packing_action_mask: np.ndarray
    packing_action_features: np.ndarray
    packing_state_features: np.ndarray
    packing_feature_fingerprint: str
'''
new = '''@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueSample:
    base: PolicyValueSample
    packing_action_mask: np.ndarray
    packing_action_features: np.ndarray
    packing_state_features: np.ndarray
    packing_feature_fingerprint: str
    # Stage 120F29A: packing_action_mask remains packing-evidence support.
    # proposal_action_mask is the actual Policy proposal domain.
    proposal_action_mask: np.ndarray | None = None
    # True only when packing features describe this exact sequence/state.
    packing_features_current: bool = True
    # Separate identity for the Policy proposal-domain view.
    policy_action_view_fingerprint: str = ""
'''
text = replace_once(text, old, new, "sample dataclass")

old = '''@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueBatch:
    base: PolicyValueBatch
    packing_action_mask: torch.Tensor
    packing_action_features: torch.Tensor
    packing_state_features: torch.Tensor

    @property
    def batch_size(self) -> int:
        return self.base.batch_size

    def to(self, device: torch.device | str) -> "PackingAwarePolicyValueBatch":
        return PackingAwarePolicyValueBatch(
            self.base.to(device),
            self.packing_action_mask.to(device),
            self.packing_action_features.to(device),
            self.packing_state_features.to(device),
        )
'''
new = '''@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueBatch:
    base: PolicyValueBatch
    packing_action_mask: torch.Tensor
    packing_action_features: torch.Tensor
    packing_state_features: torch.Tensor
    proposal_action_mask: torch.Tensor | None = None
    packing_features_current: torch.Tensor | None = None

    @property
    def batch_size(self) -> int:
        return self.base.batch_size

    def to(self, device: torch.device | str) -> "PackingAwarePolicyValueBatch":
        return PackingAwarePolicyValueBatch(
            self.base.to(device),
            self.packing_action_mask.to(device),
            self.packing_action_features.to(device),
            self.packing_state_features.to(device),
            None if self.proposal_action_mask is None
            else self.proposal_action_mask.to(device),
            None if self.packing_features_current is None
            else self.packing_features_current.to(device),
        )
'''
text = replace_once(text, old, new, "batch dataclass")

old = '''        if batch.packing_action_mask.dtype != torch.bool:
            raise ValueError("packing action mask must be boolean")
        effective_mask = base.state_action_mask & batch.packing_action_mask
        effective_mask = effective_mask & base.binder_valid_mask.unsqueeze(-1)
        if not effective_mask.flatten(1).any(dim=1).all():
            raise ValueError("one or more samples have no topology-and-packing legal action")
        base_output = self.geometry_network(base)
        state_embedding = self.packing_state_encoder(batch.packing_state_features)
        action_embedding = self.packing_action_encoder(batch.packing_action_features)
        action_embedding = action_embedding + state_embedding[:, None, None, :]
        packing_policy_delta = self.packing_action_head(action_embedding).squeeze(-1)
        policy_logits = base_output["policy_logits"] + packing_policy_delta
        policy_logits = policy_logits.masked_fill(~effective_mask, -1e9)
        flat_probability = torch.softmax(policy_logits.flatten(1), dim=-1)
        flat_probability = flat_probability * effective_mask.flatten(1).to(flat_probability.dtype)
        flat_probability = flat_probability / flat_probability.sum(dim=-1, keepdim=True).clamp_min(1e-12)
        policy_probability = flat_probability.view_as(policy_logits)
        packing_value_delta = self.packing_value_head(state_embedding).squeeze(-1)
        base_value_logit = torch.atanh(base_output["value"].clamp(-0.999999, 0.999999))
        value = torch.tanh(base_value_logit + packing_value_delta)
        return {
            "policy_logits": policy_logits,
            "policy_probability": policy_probability,
            "value": value,
            "base_value": base_output["value"],
            "packing_value_delta": packing_value_delta,
            "packing_policy_delta": packing_policy_delta,
            "effective_action_mask": effective_mask,
        }
'''
new = '''        if batch.packing_action_mask.dtype != torch.bool:
            raise ValueError("packing action mask must be boolean")
        proposal_action_mask = (
            batch.packing_action_mask
            if batch.proposal_action_mask is None
            else batch.proposal_action_mask
        )
        if proposal_action_mask.shape != base.state_action_mask.shape \\
                or proposal_action_mask.dtype != torch.bool:
            raise ValueError("proposal action mask axes or dtype differ")
        packing_features_current = (
            torch.ones(
                (base.batch_size,), dtype=torch.bool,
                device=base.state_action_mask.device,
            )
            if batch.packing_features_current is None
            else batch.packing_features_current
        )
        if packing_features_current.shape != (base.batch_size,) \\
                or packing_features_current.dtype != torch.bool:
            raise ValueError("packing feature-validity gate axes or dtype differ")
        effective_mask = base.state_action_mask & proposal_action_mask
        effective_mask = effective_mask & base.binder_valid_mask.unsqueeze(-1)
        if not effective_mask.flatten(1).any(dim=1).all():
            if batch.proposal_action_mask is None:
                raise ValueError(
                    "one or more samples have no topology-and-packing legal action"
                )
            raise ValueError("one or more samples have no current proposal action")
        base_output = self.geometry_network(base)
        state_embedding = self.packing_state_encoder(batch.packing_state_features)
        action_embedding = self.packing_action_encoder(batch.packing_action_features)
        action_embedding = action_embedding + state_embedding[:, None, None, :]
        raw_packing_policy_delta = self.packing_action_head(action_embedding).squeeze(-1)
        packing_gate = packing_features_current.to(raw_packing_policy_delta.dtype)
        packing_policy_delta = (
            raw_packing_policy_delta * packing_gate[:, None, None]
        )
        policy_logits = base_output["policy_logits"] + packing_policy_delta
        policy_logits = policy_logits.masked_fill(~effective_mask, -1e9)
        flat_probability = torch.softmax(policy_logits.flatten(1), dim=-1)
        flat_probability = flat_probability * effective_mask.flatten(1).to(flat_probability.dtype)
        flat_probability = flat_probability / flat_probability.sum(dim=-1, keepdim=True).clamp_min(1e-12)
        policy_probability = flat_probability.view_as(policy_logits)
        raw_packing_value_delta = self.packing_value_head(state_embedding).squeeze(-1)
        packing_value_delta = raw_packing_value_delta * packing_gate
        base_value_logit = torch.atanh(base_output["value"].clamp(-0.999999, 0.999999))
        value = torch.tanh(base_value_logit + packing_value_delta)
        return {
            "policy_logits": policy_logits,
            "policy_probability": policy_probability,
            "value": value,
            "base_value": base_output["value"],
            "packing_value_delta": packing_value_delta,
            "packing_policy_delta": packing_policy_delta,
            "raw_packing_value_delta": raw_packing_value_delta,
            "raw_packing_policy_delta": raw_packing_policy_delta,
            "packing_features_current": packing_features_current,
            "proposal_action_mask": proposal_action_mask,
            "effective_action_mask": effective_mask,
        }
'''
text = replace_once(text, old, new, "forward semantics")

old = '''    mask = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    action = np.zeros((batch_size, maximum_length, 20, 4), dtype=np.float32)
    state = np.zeros((batch_size, 7), dtype=np.float32)
    for row, sample in enumerate(samples):
        length = sample.packing_action_mask.shape[0]
        if sample.packing_action_mask.shape != (length, 20) \\
                or sample.packing_action_features.shape != (length, 20, 4) \\
                or sample.packing_state_features.shape != (7,):
            raise PolicyValueInputError("packing-aware sample has invalid feature axes")
        if length != sample.base.encoded.binder_features.shape[0]:
            raise PolicyValueInputError("base and packing sequence axes differ")
        mask[row, :length] = sample.packing_action_mask
        action[row, :length] = sample.packing_action_features
        state[row] = sample.packing_state_features
    return PackingAwarePolicyValueBatch(
        base=base,
        packing_action_mask=torch.from_numpy(mask),
        packing_action_features=torch.from_numpy(action),
        packing_state_features=torch.from_numpy(state),
    )
'''
new = '''    mask = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    proposal = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    action = np.zeros((batch_size, maximum_length, 20, 4), dtype=np.float32)
    state = np.zeros((batch_size, 7), dtype=np.float32)
    current = np.zeros((batch_size,), dtype=np.bool_)
    for row, sample in enumerate(samples):
        length = sample.packing_action_mask.shape[0]
        if sample.packing_action_mask.shape != (length, 20) \\
                or sample.packing_action_features.shape != (length, 20, 4) \\
                or sample.packing_state_features.shape != (7,):
            raise PolicyValueInputError("packing-aware sample has invalid feature axes")
        if length != sample.base.encoded.binder_features.shape[0]:
            raise PolicyValueInputError("base and packing sequence axes differ")
        proposal_value = (
            sample.packing_action_mask
            if sample.proposal_action_mask is None
            else np.asarray(sample.proposal_action_mask, dtype=np.bool_)
        )
        if proposal_value.shape != (length, 20):
            raise PolicyValueInputError("proposal action mask axes differ")
        mask[row, :length] = sample.packing_action_mask
        proposal[row, :length] = proposal_value
        action[row, :length] = sample.packing_action_features
        state[row] = sample.packing_state_features
        current[row] = bool(sample.packing_features_current)
    return PackingAwarePolicyValueBatch(
        base=base,
        packing_action_mask=torch.from_numpy(mask),
        packing_action_features=torch.from_numpy(action),
        packing_state_features=torch.from_numpy(state),
        proposal_action_mask=torch.from_numpy(proposal),
        packing_features_current=torch.from_numpy(current),
    )
'''
text = replace_once(text, old, new, "collate semantics")
model_path.write_text(text)

text = executor_path.read_text()
old = '''        if self.on_demand_mode:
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
'''
new = '''        if self.on_demand_mode:
            # Stage 120F29A: Policy proposal domain and packing evidence are
            # separate. Root evidence is current only for the exact root
            # sequence. Mutated internal nodes must not inherit it as current.
            proposal_action_mask = state_action.copy()
            for position, _ in node.rotamer_assignments:
                proposal_action_mask[position, :] = False
            initial_sequence = "".join(
                AMINO_ACID_ORDER[int(np.argmax(source.binder_features[position, :20]))]
                for position in range(length)
            )
            packing_features_current = node.sequence == initial_sequence
            if packing_features_current:
                packing_mask = initial_sample.packing_action_mask.copy()
                packing_action_features = initial_sample.packing_action_features.copy()
                packing_state_features = initial_sample.packing_state_features.copy()
                source_packing_feature_fingerprint = (
                    initial_sample.packing_feature_fingerprint
                )
            else:
                packing_mask = np.zeros_like(
                    initial_sample.packing_action_mask, dtype=np.bool_,
                )
                packing_action_features = np.zeros_like(
                    initial_sample.packing_action_features, dtype=np.float32,
                )
                packing_state_features = np.zeros_like(
                    initial_sample.packing_state_features, dtype=np.float32,
                )
                source_packing_feature_fingerprint = None
            terminal_packings = node.viable_packing_fingerprints
            packing_feature_fingerprint = sha({
                "contract": "on-demand-dynamic-packing-feature-evidence-v2",
                "node_id": node.node_id,
                "packing_features_current": packing_features_current,
                "source_packing_feature_fingerprint":
                    source_packing_feature_fingerprint,
                "packing_action_mask": packing_mask.tolist(),
                "packing_action_features": np.round(
                    packing_action_features, decimals=8,
                ).tolist(),
                "packing_state_features": np.round(
                    packing_state_features, decimals=8,
                ).tolist(),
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
            proposal_action_mask = packing_mask.copy()
            packing_action_features = packing.packing_action_features
            packing_state_features = packing.packing_state_features
            packing_features_current = True
            terminal_packings = packing.terminal_compatible_packing_fingerprints
            packing_feature_fingerprint = packing.feature_fingerprint
        effective = state_action & proposal_action_mask
'''
text = replace_once(text, old, new, "dynamic encoder branch")

old = '''        identity = {
            "contract": "dynamic-packing-policy-value-input-v1",
            "root_input_fingerprint": source.input_fingerprint,
            "node_id": node.node_id,
            "packing_feature_fingerprint": packing_feature_fingerprint,
            "packing_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
        }
'''
new = '''        policy_action_view_fingerprint = sha({
            "contract": "dynamic-policy-action-view-v1",
            "node_id": node.node_id,
            "packing_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
            "proposal_action_mask": proposal_action_mask.tolist(),
        })
        identity = {
            "contract": "dynamic-packing-policy-value-input-v2",
            "root_input_fingerprint": source.input_fingerprint,
            "node_id": node.node_id,
            "packing_feature_fingerprint": packing_feature_fingerprint,
            "policy_action_view_fingerprint": policy_action_view_fingerprint,
            "packing_features_current": packing_features_current,
            "packing_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
        }
'''
text = replace_once(text, old, new, "dynamic identity")

old = '''            packing_action_mask=packing_mask,
            packing_action_features=packing_action_features,
            packing_state_features=packing_state_features,
            packing_feature_fingerprint=sha(identity),
        )
'''
new = '''            packing_action_mask=packing_mask,
            packing_action_features=packing_action_features,
            packing_state_features=packing_state_features,
            packing_feature_fingerprint=packing_feature_fingerprint,
            proposal_action_mask=proposal_action_mask,
            packing_features_current=packing_features_current,
            policy_action_view_fingerprint=policy_action_view_fingerprint,
        )
'''
text = replace_once(text, old, new, "dynamic sample return")
executor_path.write_text(text)

text = authority_path.read_text()
text = replace_once(
    text,
    'from dataclasses import replace\nfrom typing import Any, Mapping, Sequence\n\nimport numpy as np\n',
    'from dataclasses import replace\nimport hashlib\nimport json\nfrom typing import Any, Mapping, Sequence\n\nimport numpy as np\n',
    "authority imports",
)
old = '''SUPPORTED_POLICY_ACTION_MASK_SEMANTICS = frozenset({
    PRECOMPUTED_PACKING_MASK,
    ON_DEMAND_RUNTIME_PACKING,
})
'''
new = '''SUPPORTED_POLICY_ACTION_MASK_SEMANTICS = frozenset({
    PRECOMPUTED_PACKING_MASK,
    ON_DEMAND_RUNTIME_PACKING,
})

RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT = (
    "record-level-policy-action-view-v1"
)
'''
text = replace_once(text, old, new, "authority constant")

marker = '''def effective_policy_action_mask(sample: Any, semantics: str) -> np.ndarray:
'''
addition = '''def replay_record_policy_action_mask_semantics(record: Mapping[str, Any]) -> str:
    if not isinstance(record, Mapping):
        raise PolicyActionMaskAuthorityError("replay record is not a mapping")
    semantics = str(record.get(
        "policy_action_mask_semantics", PRECOMPUTED_PACKING_MASK,
    ))
    if semantics not in SUPPORTED_POLICY_ACTION_MASK_SEMANTICS:
        raise PolicyActionMaskAuthorityError(
            f"unsupported replay record action-mask semantics: {semantics}"
        )
    return semantics


def _mask_digest(mask: np.ndarray) -> str:
    value = np.ascontiguousarray(mask, dtype=np.uint8)
    return hashlib.sha256(value.tobytes()).hexdigest()


def _policy_action_view_fingerprint(sample: Any, semantics: str, mask: np.ndarray) -> str:
    identity = {
        "contract": RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
        "root_id": str(getattr(sample.base, "root_id", "")),
        "input_fingerprint": str(
            getattr(sample.base.encoded, "input_fingerprint", "")
        ),
        "packing_feature_fingerprint": str(
            getattr(sample, "packing_feature_fingerprint", "")
        ),
        "semantics": semantics,
        "proposal_action_mask_sha256": _mask_digest(mask),
    }
    payload = json.dumps(
        identity, sort_keys=True, separators=(",", ":"), ensure_ascii=True,
    ).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


'''
text = replace_once(text, marker, addition + marker, "record semantics functions")

old = '''def adapt_samples_for_policy_action_mask_semantics(
    samples: Sequence[Any], semantics: str,
) -> list[Any]:
    if semantics == PRECOMPUTED_PACKING_MASK:
        return list(samples)
    if semantics != ON_DEMAND_RUNTIME_PACKING:
        raise PolicyActionMaskAuthorityError("policy action-mask semantics is unsupported")
    adapted = []
    for sample in samples:
        mask = effective_policy_action_mask(sample, semantics)
        if not bool(mask.any()):
            raise PolicyActionMaskAuthorityError(
                "on-demand replay sample has no topology/state proposal action"
            )
        adapted.append(replace(sample, packing_action_mask=mask))
    return adapted
'''
new = '''def adapt_sample_for_policy_action_mask_semantics(
    sample: Any, semantics: str,
) -> Any:
    mask = effective_policy_action_mask(sample, semantics)
    if not bool(mask.any()):
        raise PolicyActionMaskAuthorityError(
            "replay sample has no action under its record-level semantics"
        )
    # Do not rewrite packing_action_mask or packing_feature_fingerprint:
    # those fields describe packing evidence, not Policy proposal authority.
    return replace(
        sample,
        proposal_action_mask=mask,
        packing_features_current=True,
        policy_action_view_fingerprint=_policy_action_view_fingerprint(
            sample, semantics, mask,
        ),
    )


def adapt_samples_for_policy_action_mask_semantics(
    samples: Sequence[Any], semantics: str,
) -> list[Any]:
    # Backward-compatible homogeneous-dataset helper. Mixed cumulative replay
    # must adapt each observation using its own record-level semantics.
    return [
        adapt_sample_for_policy_action_mask_semantics(sample, semantics)
        for sample in samples
    ]
'''
text = replace_once(text, old, new, "authority adapter")
authority_path.write_text(text)
PY

cat > "$TEST_AUTH" <<'PY'
from dataclasses import dataclass
from types import SimpleNamespace

import numpy as np

from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
    PRECOMPUTED_PACKING_MASK,
    adapt_sample_for_policy_action_mask_semantics,
    effective_policy_action_mask,
    replay_dataset_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
    search_policy_action_mask_semantics,
)


@dataclass(frozen=True)
class _Sample:
    base: object
    packing_action_mask: np.ndarray
    packing_feature_fingerprint: str = "packing-feature"
    proposal_action_mask: np.ndarray | None = None
    packing_features_current: bool = True
    policy_action_view_fingerprint: str = ""


def _sample():
    state = np.zeros((2, 20), dtype=np.bool_)
    state[0, 1] = True
    state[0, 2] = True
    state[1, 3] = True
    packing = np.zeros_like(state)
    packing[0, 1] = True
    encoded = SimpleNamespace(
        state_action_mask=state,
        binder_valid_mask=np.asarray([True, True], dtype=np.bool_),
        input_fingerprint="input",
    )
    return _Sample(
        base=SimpleNamespace(root_id="root", encoded=encoded),
        packing_action_mask=packing,
    )


def test_on_demand_action_domain_is_state_proposal_mask_not_old_packing_mask():
    sample = _sample()
    old = effective_policy_action_mask(sample, PRECOMPUTED_PACKING_MASK)
    new = effective_policy_action_mask(sample, ON_DEMAND_RUNTIME_PACKING)
    assert int(old.sum()) == 1
    assert int(new.sum()) == 3


def test_hash_bound_search_mode_requires_real_positive_provider_evidence():
    semantics = search_policy_action_mask_semantics({
        "packing_runtime_mode": "ON_DEMAND",
        "on_demand_packing_provider_id": "bbdep2010-on-demand-packing-provider-v1:abc",
        "on_demand_packing_request_count": 10,
        "on_demand_packing_feasible_count": 2,
    })
    assert semantics == ON_DEMAND_RUNTIME_PACKING


def test_dataset_summary_is_backward_compatible_but_records_are_individual():
    dataset = {"records": [
        {"policy_action_mask_semantics": PRECOMPUTED_PACKING_MASK},
        {"policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING},
    ]}
    assert replay_dataset_policy_action_mask_semantics(dataset) == ON_DEMAND_RUNTIME_PACKING
    assert replay_record_policy_action_mask_semantics(
        dataset["records"][0]
    ) == PRECOMPUTED_PACKING_MASK
    assert replay_record_policy_action_mask_semantics(
        dataset["records"][1]
    ) == ON_DEMAND_RUNTIME_PACKING


def test_record_adapter_does_not_mutate_packing_evidence_or_fingerprint():
    sample = _sample()
    original_mask = sample.packing_action_mask.copy()
    adapted = adapt_sample_for_policy_action_mask_semantics(
        sample, ON_DEMAND_RUNTIME_PACKING,
    )
    np.testing.assert_array_equal(adapted.packing_action_mask, original_mask)
    assert adapted.packing_feature_fingerprint == sample.packing_feature_fingerprint
    assert int(adapted.proposal_action_mask.sum()) == 3
    assert adapted.packing_features_current is True
    assert len(adapted.policy_action_view_fingerprint) == 64
PY

cat > "$TEST_NEW" <<'PY'
import inspect

from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueBatch,
    PackingAwarePolicyValueSample,
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
)


def test_sample_schema_separates_evidence_and_proposal_domain():
    fields = PackingAwarePolicyValueSample.__dataclass_fields__
    assert "packing_action_mask" in fields
    assert "proposal_action_mask" in fields
    assert "packing_features_current" in fields
    assert "policy_action_view_fingerprint" in fields


def test_batch_schema_carries_proposal_domain_and_feature_validity_gate():
    fields = PackingAwarePolicyValueBatch.__dataclass_fields__
    assert "proposal_action_mask" in fields
    assert "packing_features_current" in fields
    source = inspect.getsource(collate_packing_policy_value_inputs)
    assert "sample.proposal_action_mask" in source
    assert "sample.packing_features_current" in source


def test_forward_gates_stale_packing_delta_without_new_parameters():
    source = inspect.getsource(PackingAwarePolicyValueNetwork.forward)
    assert "proposal_action_mask" in source
    assert "packing_features_current" in source
    assert "raw_packing_policy_delta * packing_gate" in source
    assert "raw_packing_value_delta * packing_gate" in source


def test_on_demand_internal_nodes_zero_stale_packing_features():
    source = inspect.getsource(DynamicPackingSampleEncoder.encode)
    assert "packing_features_current = node.sequence == initial_sequence" in source
    assert "np.zeros_like" in source
    assert "proposal_action_mask" in source
    assert "on-demand-dynamic-packing-feature-evidence-v2" in source
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile \
    "$MODEL" "$EXECUTOR" "$AUTHORITY" "$TEST_AUTH" "$TEST_NEW" \
    >>"$LOG" 2>&1

PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
    "$TEST_AUTH" \
    "$TEST_NEW" \
    "$PROJECT/tests/unit/model/test_packing_aware_policy_value.py" \
    "$PROJECT/tests/unit/mcts/test_on_demand_puct_wiring.py" \
    >>"$LOG" 2>&1

echo "UNIT_TEST_COMPATIBILITY=PASS" >>"$LOG"

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
    "$CONTEXT" "$VERIFIED" "$ROOTS" "$FEATURES" "$FIELD" "$SCAFFOLD_ROOT" \
    "$CHECKPOINT" "$REPORT" <<'PY' >>"$LOG" 2>&1
import json
from pathlib import Path
import sys

import numpy as np
import torch

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder, SearchNode
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)

context_path = Path(sys.argv[1])
verified_path = Path(sys.argv[2])
roots_path = Path(sys.argv[3])
features_path = Path(sys.argv[4])
field_path = Path(sys.argv[5])
scaffold_root = Path(sys.argv[6])
checkpoint_path = Path(sys.argv[7])
report_path = Path(sys.argv[8])

samples = load_real_packing_policy_value_samples(
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=roots_path,
    packing_feature_artifact=features_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
    sample_limit=1,
)
sample = samples[0]

_, roots = load_content_addressed(
    roots_path, "packing-bound-mcts-seed-root-collection-v1",
)
_, verified = load_content_addressed(
    verified_path, "rotamer-verified-mcts-context-collection-v1",
)
root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
root_record = root_by_id[str(sample.base.root_id)]
state = root_record["initial_mcts_state"]
context = verified_by_id[str(root_record["context_id"])]

root_node = SearchNode(
    context_id=str(state["context_id"]),
    sequence=str(state["sequence"]),
    mutation_history=tuple(tuple(value) for value in state["mutation_history"]),
    remaining_budget=int(state["remaining_budget"]),
    viable_packing_fingerprints=tuple(state["viable_packing_fingerprints"]),
    rotamer_assignments=tuple(tuple(value) for value in state.get("rotamer_assignments", [])),
)

encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
root_dynamic = encoder.encode(
    initial_sample=sample,
    parent_sequence=str(root_record["parent_sequence"]),
    context=context,
    node=root_node,
    initial_budget=initial_budget,
)
if root_dynamic is None:
    raise RuntimeError("real root dynamic encoding unexpectedly returned None")
if root_dynamic.packing_features_current is not True:
    raise RuntimeError("root packing features are not marked current")
if root_dynamic.proposal_action_mask is None:
    raise RuntimeError("root proposal action mask is missing")
if int(root_dynamic.proposal_action_mask.sum()) < int(root_dynamic.packing_action_mask.sum()):
    raise RuntimeError("root proposal domain is narrower than packing evidence")

state_action = root_dynamic.base.encoded.state_action_mask
sequence = root_node.sequence
order = "ACDEFGHIKLMNPQRSTVWY"
chosen = None
for position in range(len(sequence)):
    for column, amino_acid in enumerate(order):
        if bool(state_action[position, column]) and amino_acid != sequence[position]:
            chosen = (position, amino_acid)
            break
    if chosen is not None:
        break
if chosen is None:
    raise RuntimeError("real root has no legal mutation for child semantic audit")

position, amino_acid = chosen
child_sequence = sequence[:position] + amino_acid + sequence[position + 1:]
child_node = SearchNode(
    context_id=root_node.context_id,
    sequence=child_sequence,
    mutation_history=tuple(root_node.mutation_history) + ((position, amino_acid),),
    remaining_budget=max(0, root_node.remaining_budget - 1),
    viable_packing_fingerprints=root_node.viable_packing_fingerprints,
    rotamer_assignments=((position, amino_acid),),
)
child_dynamic = encoder.encode(
    initial_sample=sample,
    parent_sequence=str(root_record["parent_sequence"]),
    context=context,
    node=child_node,
    initial_budget=initial_budget,
)
if child_dynamic is None:
    raise RuntimeError("child dynamic encoding unexpectedly returned None")
if child_dynamic.packing_features_current is not False:
    raise RuntimeError("mutated child incorrectly marks root packing features current")
if bool(child_dynamic.packing_action_mask.any()):
    raise RuntimeError("mutated child exposes stale packing evidence mask")
if bool(np.asarray(child_dynamic.packing_action_features).any()):
    raise RuntimeError("mutated child exposes stale packing action features")
if bool(np.asarray(child_dynamic.packing_state_features).any()):
    raise RuntimeError("mutated child exposes stale packing state features")
if bool(child_dynamic.proposal_action_mask[position].any()):
    raise RuntimeError("committed child position remains in proposal domain")

payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
model = PackingAwarePolicyValueNetwork()
model.load_state_dict(payload["model_state_dict"], strict=True)
model.eval()

batch = collate_packing_policy_value_inputs([root_dynamic, child_dynamic])
with torch.inference_mode():
    output = model(batch)

if not torch.isfinite(output["policy_probability"]).all():
    raise RuntimeError("CPU repaired-semantics policy output is non-finite")
if not torch.isfinite(output["value"]).all():
    raise RuntimeError("CPU repaired-semantics value output is non-finite")
if bool(torch.count_nonzero(output["packing_policy_delta"][1])):
    raise RuntimeError("stale child packing policy delta is not zero")
if abs(float(output["packing_value_delta"][1])) > 1e-12:
    raise RuntimeError("stale child packing value delta is not zero")

report = {
    "contract": "stage120F29A-on-demand-feature-semantics-repair-audit-v1",
    "status": "PASS",
    "checkpoint_sha256": checkpoint_path.stem,
    "checkpoint_strict_load": True,
    "model_parameter_schema_changed": False,
    "root_packing_features_current": bool(root_dynamic.packing_features_current),
    "root_packing_evidence_action_count": int(root_dynamic.packing_action_mask.sum()),
    "root_proposal_action_count": int(root_dynamic.proposal_action_mask.sum()),
    "child_packing_features_current": bool(child_dynamic.packing_features_current),
    "child_packing_evidence_action_count": int(child_dynamic.packing_action_mask.sum()),
    "child_proposal_action_count": int(child_dynamic.proposal_action_mask.sum()),
    "child_packing_policy_delta_nonzero_count": int(
        torch.count_nonzero(output["packing_policy_delta"][1]).item()
    ),
    "child_packing_value_delta": float(output["packing_value_delta"][1]),
    "production_code_modified": True,
    "training_started": False,
    "gpu_used": False,
}
report_path.write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")
print(json.dumps(report, sort_keys=True))
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$REPORT" <<'PY' >>"$LOG" 2>&1
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
if not path.is_file():
    raise SystemExit("F29A_REPORT_MISSING")
value = json.loads(path.read_text())
if value.get("status") != "PASS":
    raise SystemExit("F29A_REAL_ARTIFACT_AUDIT_NOT_PASS")
if value.get("checkpoint_strict_load") is not True:
    raise SystemExit("F29A_GEN3_STRICT_LOAD_NOT_PASS")
if value.get("child_packing_features_current") is not False:
    raise SystemExit("F29A_CHILD_STALE_FEATURE_GATE_NOT_PASS")
if int(value.get("child_packing_policy_delta_nonzero_count", -1)) != 0:
    raise SystemExit("F29A_CHILD_POLICY_DELTA_NOT_ZERO")
PY

[ "$(sha_of "$WAVE")" = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99" ] \
    || fail "WAVE2_AUTHORITY_CHANGED"
[ "$(sha_of "$BACKUP_COMMIT")" = "adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c" ] \
    || fail "F27_BACKUP_AUTHORITY_CHANGED"
[ "$(sha_of "$LEDGER")" = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d" ] \
    || fail "TERMINAL_LEDGER_CHANGED"
[ "$(sha_of "$CHECKPOINT")" = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a" ] \
    || fail "GEN3_CHECKPOINT_CHANGED"

MODEL_SHA="$(sha_of "$MODEL")"
EXECUTOR_SHA="$(sha_of "$EXECUTOR")"
AUTHORITY_SHA="$(sha_of "$AUTHORITY")"
TEST_AUTH_SHA="$(sha_of "$TEST_AUTH")"
TEST_NEW_SHA="$(sha_of "$TEST_NEW")"

trap - EXIT

echo "STAGE_${STAGE}_STATUS=PASS"
echo "CLASSIFICATION=ON_DEMAND_PACKING_EVIDENCE_AND_POLICY_PROPOSAL_DOMAIN_SEPARATED"
echo "PACKING_STALE_INTERNAL_NODE_DELTA_GATED=true"
echo "GEN3_CHECKPOINT_STRICT_LOAD_COMPATIBLE=true"
echo "MODEL_PARAMETER_SCHEMA_CHANGED=false"
echo "TRAINING_STARTED=false"
echo "GPU_USED=false"
echo "OLD_WAVE_RESUME_ALLOWED=false"
echo "NEW_SEARCH_TREE_REQUIRED_BEFORE_GENERATION4_TRAINING=true"
echo "MODEL_SHA256=$MODEL_SHA"
echo "EXECUTOR_SHA256=$EXECUTOR_SHA"
echo "AUTHORITY_SHA256=$AUTHORITY_SHA"
echo "TEST_AUTHORITY_SHA256=$TEST_AUTH_SHA"
echo "TEST_NEW_SHA256=$TEST_NEW_SHA"
echo "BACKUP_ROOT=$BACKUP_ROOT"
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=120F29B_RECORD_LEVEL_REPLAY_AND_TRAINING_REPAIR"
