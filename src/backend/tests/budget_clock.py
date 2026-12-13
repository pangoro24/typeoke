"""A scripted deadline clock for the budget tests (FN-TIMEOUT-01).

The first reading is the start of the request (the deadline is computed from it). Every later
reading is one budget check, made right before a call: the check number ``refuse_at`` (counted
from zero) and every later one see no time left, so the call it guards is not started.
"""

import pytest

from typeoke_core import call_budget

PAST_ANY_DEADLINE = 1_000.0


class StepClock:
    """Readings of ``call_budget.now``: zero until ``refuse_at`` checks, then past the deadline."""

    def __init__(self, refuse_at: int | None) -> None:
        self.refuse_at = refuse_at
        self.readings = 0

    @property
    def checks(self) -> int:
        """The budget checks made so far (the request start is not one)."""
        return max(self.readings - 1, 0)

    def now(self) -> float:
        index = self.readings - 1
        self.readings += 1
        if self.refuse_at is not None and index >= self.refuse_at:
            return PAST_ANY_DEADLINE
        return 0.0


def install(refuse_at: int | None, monkeypatch: pytest.MonkeyPatch) -> StepClock:
    """Replace the deadline clock with a ``StepClock``."""
    clock = StepClock(refuse_at)
    monkeypatch.setattr(call_budget, "now", clock.now)
    return clock
