"""Tests of timing, points, combo and line bonus (sections 7 to 10 of docs/scoring.md)."""

import pytest

from typeoke_core.config import ScoringConfig
from typeoke_core.models import Accuracy, Timing
from typeoke_core.scoring import (
    combo_multiplier_pct,
    line_bonus,
    line_points,
    meets_accuracy_pct,
    next_combo,
    round_half_up,
    timing_pct,
)

CONFIG = ScoringConfig()


def test_timing_percentages() -> None:
    assert [timing_pct(timing, CONFIG) for timing in Timing] == [100, 80, 0]


def test_accuracy_threshold_is_inclusive_and_exact() -> None:
    assert meets_accuracy_pct(Accuracy(3, 5), 60)
    assert not meets_accuracy_pct(Accuracy(4, 7), 60)
    assert meets_accuracy_pct(Accuracy(4, 5), 80)
    assert not meets_accuracy_pct(Accuracy(79, 100), 80)


@pytest.mark.parametrize(
    ("combo", "pct"),
    [(0, 100), (3, 100), (4, 125), (8, 150), (12, 175), (16, 200), (20, 200), (1000, 200)],
)
def test_combo_multiplier(combo: int, pct: int) -> None:
    assert combo_multiplier_pct(combo, CONFIG) == pct


@pytest.mark.parametrize(
    ("timing", "accuracy", "expected"),
    [
        (Timing.ON_TIME, Accuracy(5, 5), 8),
        (Timing.LATE, Accuracy(4, 5), 8),
        (Timing.ON_TIME, Accuracy(4, 6), 7),
        (Timing.MISS, Accuracy(2, 5), 0),
    ],
)
def test_next_combo(timing: Timing, accuracy: Accuracy, expected: int) -> None:
    assert next_combo(7, timing, accuracy, CONFIG) == expected


def test_round_half_up_examples() -> None:
    assert round_half_up(125, 2) == 63
    assert round_half_up(4347, 2) == 2174  # 2173.5
    assert round_half_up(2500000, 60000) == 42  # 41.67
    assert round_half_up(0, 7) == 0


@pytest.mark.parametrize(
    ("lexp", "accuracy", "timing", "combo", "points"),
    [
        (15, Accuracy(15, 15), Timing.ON_TIME, 0, 150),
        (15, Accuracy(15, 15), Timing.LATE, 0, 120),
        (15, Accuracy(13, 15), Timing.ON_TIME, 0, 130),
        (5, Accuracy(5, 6), Timing.ON_TIME, 0, 42),  # helloo
        (5, Accuracy(5, 5), Timing.ON_TIME, 4, 63),  # 62.5 rounds up
        (5, Accuracy(4, 5), Timing.LATE, 4, 40),
        (7, Accuracy(7, 8), Timing.ON_TIME, 0, 61),
        (7, Accuracy(6, 8), Timing.ON_TIME, 0, 53),  # 52.5
        (5, Accuracy(5, 5), Timing.MISS, 0, 0),
    ],
)
def test_line_points_worked_examples(
    lexp: int, accuracy: Accuracy, timing: Timing, combo: int, points: int
) -> None:
    assert line_points(lexp, accuracy, timing, combo, CONFIG) == points


def test_bonus_needs_on_time_and_accuracy_one() -> None:
    assert line_bonus(Timing.ON_TIME, Accuracy(5, 5), CONFIG) == 50
    assert line_bonus(Timing.LATE, Accuracy(5, 5), CONFIG) == 0
    assert line_bonus(Timing.ON_TIME, Accuracy(14, 15), CONFIG) == 0
    assert line_bonus(Timing.MISS, Accuracy(0, 1), CONFIG) == 0
