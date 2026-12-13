"""Client timeouts shared by the table and user pool clients, and the budget of one call.

A function with an overall deadline (account deletion) must not start a call that could run
past it. ``CALL_WORST_CASE_SECONDS`` is derived from the very values the clients are built
with, so the two cannot drift apart: every attempt may spend the connect and the read timeout,
and between two attempts botocore's standard mode waits at most ``RETRY_BACKOFF_SECONDS``
(a random value up to ``2 ** (attempt - 1)`` seconds, so 1 s before the second attempt).
"""

import time

CONNECT_TIMEOUT_SECONDS = 2
READ_TIMEOUT_SECONDS = 3
TOTAL_ATTEMPTS = 2
RETRY_BACKOFF_SECONDS = 1.0

CALL_WORST_CASE_SECONDS = (
    TOTAL_ATTEMPTS * (CONNECT_TIMEOUT_SECONDS + READ_TIMEOUT_SECONDS)
    + (TOTAL_ATTEMPTS - 1) * RETRY_BACKOFF_SECONDS
)


class BudgetExhausted(Exception):
    """The time left before the deadline does not cover one more call.

    ``step`` is a fixed name of the call that was not started (empty when the caller names it).
    """

    def __init__(self, step: str = "") -> None:
        super().__init__(step)
        self.step = step


def now() -> float:
    """The monotonic clock of the deadline (replaced by a fake in tests)."""
    return time.monotonic()


def require_call_budget(deadline: float, step: str = "") -> None:
    """Raise ``BudgetExhausted`` unless a call started now is sure to end by ``deadline``."""
    if now() + CALL_WORST_CASE_SECONDS > deadline:
        raise BudgetExhausted(step)
