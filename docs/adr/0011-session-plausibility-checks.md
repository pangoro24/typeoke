# ADR 0011: Plausibility checks on a finished session

## Status

Accepted (2026-12-06). Replaces the checks of section 8.5 of the original brief, which is not available (Round 1, Q1 of spec 002).

## Date

2026-12-06 (spec 002-create-backend, task 1.7; requirement 18.1).

## Context

The server recomputes the score from the event log sent by the browser (ADR 0006). A player could send a log that scores well without playing. The server cannot see the keyboard, so it can only check that the log is possible within the time the session was open.

## Decision

After the scoring accepts a log, the server also checks, with thresholds taken from configuration (assumption A13):

1. The wall-clock time between session start and finish is at least 90 % of the forward playhead progress of the log (seek jumps excluded), minus a tolerance of 5 seconds.
2. The typing speed does not exceed 20 characters per second over any 10-second window.
3. Pause and resume sequences are not checked (`docs/scoring.md`, D11).

A log that fails a check is rejected as implausible and recorded; it does not count toward the total. A body that is not readable JSON answers `VALIDATION_ERROR` 400 and nothing is recorded; every structural error of the log goes to the scoring engine as a `MALFORMED_EVENT_LOG` rejection (owner decision I1, 2026-12-06; `docs/scoring.md` section 1.5 and D22).

## Consequences

- Accepted limit W5 of the threat model of spec 002 (a project record, not versioned): a scripted, human-paced fake log passes. The checks stop careless fabrication, not a determined cheater. A leaderboard is deferred to a later spec, so in this spec the exposure is the player's own history and total.
- The thresholds are configuration, so a false positive can be fixed without a code change; they are not measured against real play yet (not verified).
- Because pause and resume are not checked, a long pause does not make a log implausible.

## Sources

- Project records (not versioned): requirements of spec 002, A13; threat model, W5; `docs/scoring.md` D11 and D22. No external service facts are stated.
