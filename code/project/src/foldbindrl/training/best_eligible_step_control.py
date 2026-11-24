"""Fail-closed selection of the best eligible state for staged RL training."""
from __future__ import annotations

import copy
import math
from dataclasses import dataclass, field
from typing import Any


class BestEligibleStepError(RuntimeError):
    pass


@dataclass(frozen=True, slots=True)
class StageControl:
    name: str
    maximum_steps: int
    evaluation_interval_steps: int
    no_improvement_evaluations: int
    fallback_allowed: bool = False

    def __post_init__(self) -> None:
        if self.maximum_steps < 1:
            raise ValueError("maximum_steps must be positive")
        if self.evaluation_interval_steps < 1:
            raise ValueError("evaluation_interval_steps must be positive")
        if self.no_improvement_evaluations < 1:
            raise ValueError("no_improvement_evaluations must be positive")


@dataclass(slots=True)
class BestEligibleStepSelector:
    control: StageControl
    best_step: int | None = None
    best_objective: float | None = None
    best_state: Any = None
    evaluation_count: int = 0
    evaluations_without_improvement: int = 0
    history: list[dict[str, Any]] = field(default_factory=list)

    def evaluation_due(self, step: int) -> bool:
        # Step zero is the immutable parent/stage-entry baseline.  It is a valid
        # observation, but it is never produced by an optimizer iteration.
        if step == 0:
            return True
        if step < 1 or step > self.control.maximum_steps:
            raise BestEligibleStepError(f"{self.control.name}: step outside configured range")
        return step % self.control.evaluation_interval_steps == 0 or step == self.control.maximum_steps

    def observe(self, *, step: int, eligible: bool, objective: float, state: Any, metrics: dict[str, Any]) -> bool:
        if not self.evaluation_due(step):
            raise BestEligibleStepError(f"{self.control.name}: observation outside evaluation boundary")
        if not math.isfinite(float(objective)):
            raise BestEligibleStepError(f"{self.control.name}: nonfinite objective")
        improved = bool(eligible) and (self.best_objective is None or float(objective) < self.best_objective)
        self.evaluation_count += 1
        if improved:
            self.best_step = int(step)
            self.best_objective = float(objective)
            self.best_state = copy.deepcopy(state)
            self.evaluations_without_improvement = 0
        elif self.best_state is not None:
            self.evaluations_without_improvement += 1
        self.history.append({
            "step": int(step), "eligible": bool(eligible), "objective": float(objective),
            "improved": improved, "metrics": copy.deepcopy(metrics),
            "evaluations_without_improvement": self.evaluations_without_improvement,
        })
        return improved

    @property
    def should_stop(self) -> bool:
        return self.best_state is not None and self.evaluations_without_improvement >= self.control.no_improvement_evaluations

    def finalize(self, *, fallback_state: Any = None) -> dict[str, Any]:
        if self.best_state is not None:
            return {"selection": "BEST_ELIGIBLE", "state": self.best_state, "best_step": self.best_step,
                    "best_objective": self.best_objective, "history": self.history}
        if self.control.fallback_allowed and fallback_state is not None:
            return {"selection": "FALLBACK", "state": copy.deepcopy(fallback_state), "best_step": None,
                    "best_objective": None, "history": self.history}
        raise BestEligibleStepError(f"{self.control.name}: no eligible state; promotion forbidden")


STAGE_A = StageControl("STAGE_A_VALUE_AND_SHARED", 150, 10, 5, False)
STAGE_B = StageControl("STAGE_B_POLICY_ADAPTER_AND_HEAD", 150, 10, 5, False)
STAGE_C = StageControl("STAGE_C_CONTROLLED_SHARED_JOINT", 50, 10, 3, True)
