"""Strict zero-validity-pass terminal mapping for an interleaved MCTS wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


ZERO_PASS_TERMINAL_PATH_CONTRACT = "interleaved-zero-pass-terminal-path-v1"


class InterleavedZeroPassError(ValueError):
    """Raised when the zero-pass path is used outside its narrow authority."""


def validate_zero_pass_gate(gate: Mapping[str, Any]) -> list[Mapping[str, Any]]:
    """Return decisions only when the gate truthfully contains zero passing rows."""
    decisions = gate.get("decisions")
    if not isinstance(decisions, list) or not decisions:
        raise InterleavedZeroPassError("complex-validity decisions are absent")
    if int(gate.get("candidate_count", -1)) != len(decisions):
        raise InterleavedZeroPassError("complex-validity candidate accounting differs")
    if int(gate.get("validity_pass_count", -1)) != 0:
        raise InterleavedZeroPassError(
            "zero-pass terminal path cannot consume a passing candidate"
        )
    if int(gate.get("validity_fail_count", -1)) != len(decisions):
        raise InterleavedZeroPassError("zero-pass failure accounting differs")
    for decision in decisions:
        if decision.get("validity_status") != "FAIL":
            raise InterleavedZeroPassError("non-failing validity decision is present")
        reasons = decision.get("failure_reasons")
        if not isinstance(reasons, list) or not reasons:
            raise InterleavedZeroPassError("failed decision lacks failure reasons")
        if decision.get("native_terminal_backup_status") != "PENDING_HARD_GATE_BACKUP":
            raise InterleavedZeroPassError("failed decision lacks pending backup state")
    return decisions


def validate_negative_terminal_decisions(
    decisions: Sequence[Mapping[str, Any]], *, expected_count: int,
) -> None:
    if len(decisions) != expected_count or expected_count < 1:
        raise InterleavedZeroPassError("negative terminal decision count differs")
    for decision in decisions:
        if decision.get("terminal_status") not in {
            "FAIL_MONOMER_GATE", "FAIL_COMPLEX_VALIDITY_GATE",
        }:
            raise InterleavedZeroPassError("zero-pass path emitted a rewarded decision")
        if float(decision.get("terminal_reward", 1.0)) != 0.0:
            raise InterleavedZeroPassError("hard-gate terminal reward must be zero")
        if float(decision.get("backup_value", 0.0)) != -1.0:
            raise InterleavedZeroPassError("hard-gate backup value must be negative one")
        if decision.get("backup_ready") is not True \
                or decision.get("backup_applied") is not False:
            raise InterleavedZeroPassError("negative terminal backup state differs")
        payload = decision.get("pending_backup_payload")
        if not isinstance(payload, Mapping) \
                or float(payload.get("target_value", 0.0)) != -1.0:
            raise InterleavedZeroPassError("negative pending backup payload differs")
