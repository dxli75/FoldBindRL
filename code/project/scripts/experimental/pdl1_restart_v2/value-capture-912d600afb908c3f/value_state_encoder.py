"""Private Value tensor encoder; never used to select MCTS actions."""
from foldbindrl.mcts.packing_puct_executor import *
class ValueStateEncoder:
    """Update sequence/dynamic channels while preserving audited static geometry."""

    def __init__(self, *, on_demand_mode: bool = False) -> None:
        self.packing_encoder = PackingPolicyFeatureEncoder()
        self.on_demand_mode = bool(on_demand_mode)

    def encode(
        self,
        *,
        initial_sample: PackingAwarePolicyValueSample,
        parent_sequence: str,
        context: Mapping[str, Any],
        node: SearchNode,
        initial_budget: int,
    ) -> PackingAwarePolicyValueSample | None:
        if initial_budget < 1 or node.remaining_budget < 0 \
                or len(node.sequence) != len(parent_sequence):
            raise PackingPUCTError("dynamic MCTS sequence or budget is invalid")
        source = initial_sample.base.encoded
        length = len(node.sequence)
        binder = source.binder_features.copy()
        binder[:, :20] = 0.0
        for position, amino_acid in enumerate(node.sequence):
            binder[position, AMINO_ACID_ORDER.index(amino_acid)] = 1.0
        # Stage 9N binder scalar index 46 is mutated_from_parent.
        binder[:, 46] = np.asarray([
            float(value != parent_sequence[position])
            for position, value in enumerate(node.sequence)
        ], dtype=np.float32)
        state_action = source.legal_action_mask.copy()
        for position, amino_acid in enumerate(node.sequence):
            state_action[position, AMINO_ACID_ORDER.index(amino_acid)] = False
        state_features = np.asarray((
            node.remaining_budget / initial_budget,
            min(1.0, len(node.mutation_history) / initial_budget),
        ), dtype=np.float32)
        if self.on_demand_mode:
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
        if False:  # Value-only materialization must retain terminal states.
            node.terminal_compatible_packing_fingerprints = terminal_packings
            return None
        policy_action_view_fingerprint = sha({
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
        encoded = PolicyValueInput(
            binder_features=binder,
            binder_coordinates=source.binder_coordinates,
            target_anchor_features=source.target_anchor_features,
            target_anchor_coordinates=source.target_anchor_coordinates,
            interaction_opportunity=source.interaction_opportunity,
            legal_action_mask=source.legal_action_mask,
            state_action_mask=state_action,
            pose_features=source.pose_features,
            state_features=state_features,
            binder_valid_mask=source.binder_valid_mask,
            target_anchor_valid_mask=source.target_anchor_valid_mask,
            input_fingerprint=sha(identity),
        )
        node.terminal_compatible_packing_fingerprints = terminal_packings
        return PackingAwarePolicyValueSample(
            base=PolicyValueSample(
                initial_sample.base.root_id, node.context_id,
                initial_sample.base.scaffold_id, initial_sample.base.pose_id, encoded,
            ),
            packing_action_mask=packing_mask,
            packing_action_features=packing_action_features,
            packing_state_features=packing_state_features,
            packing_feature_fingerprint=packing_feature_fingerprint,
            proposal_action_mask=proposal_action_mask,
            packing_features_current=packing_features_current,
            policy_action_view_fingerprint=policy_action_view_fingerprint,
        )
