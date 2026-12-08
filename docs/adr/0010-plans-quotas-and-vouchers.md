# ADR 0010: Plans, daily quotas, the plan guard and vouchers

## Status

Accepted (2026-12-06). Owner decisions E4 (2026-12-04), G2 (2026-12-06) and the Round 1 answers of spec 002.

## Date

2026-12-06 (spec 002-create-backend, task 1.7; requirement 18.1).

## Context

The product has three plans and the server must enforce them. Users are created by the owner only (no self sign-up until a later spec), so plans and vouchers are managed with a local script that uses the owner's AWS credentials and there is no admin API. Version 1 of the constitution said plan `max` was unlimited; that left cost unbounded.

## Decision

1. Plays per UTC day: `free` 3, `pro` 10, `max` up to a ceiling given by the parameter `MaxPlanDailySessions` (default 100, owner decision E4). The day resets at 00:00 UTC.
2. A play is counted when the session starts, not when it finishes.
3. Every plan can resolve at most 10 new songs per day. A failed resolution counts only after the Bedrock call was made; negative results are cached 24 hours.
4. The plan guard denies by default: a missing or expired plan means `free`, and a storage error answers `PLAN_UNAVAILABLE` 503. A deployment parameter selects `enforce` (default) or `log-only`; in `log-only` a request that would be denied is allowed, logged and counted in a metric. The first deployment of spec 003 uses `log-only` and moves to `enforce` after the metrics are checked (assumption A18).
5. Vouchers are issued by the local script. Only the HMAC-SHA256 of the code is stored, with a 32-byte random key kept in an SSM SecureString encrypted with the project CMK (owner decision E5). A code is 80 random bits shown as 16 Crockford base32 characters in four groups of four, printed once; case, spaces and hyphens are ignored when redeeming (A26). The stored value is the lower-case hexadecimal HMAC-SHA256 digest of the normalized code (upper case, no spaces or hyphens): exactly 64 characters `[0-9a-f]`; it is the key segment `VOUCHER#<hmac>`, and the table module refuses any other form.
6. A voucher has a redemption deadline set by the issuing script, default 30 days (owner decision G2); an expired or unknown code answers `VOUCHER_INVALID`.
7. Redeeming a voucher of the same plan extends the plan; one of a different plan needs a confirmation and answers `VOUCHER_CONFIRMATION_REQUIRED` 409 until it is given.

## Consequences

- The cost of plan `max` is bounded by a parameter, not by the code.
- A storage failure never opens the gate; the price is a 503 for the player.
- A leaked database copy does not reveal usable codes, but anyone with the key and the table can verify guesses; the 80-bit space and the voucher throttling make online guessing impractical (estimate, not measured).
- A new dev hash key invalidates unredeemed dev vouchers (inferred from the design: codes are stored only as HMAC values).
- Changing a quota is a configuration change; the values live in `limits.json` and the parameter above.

## Sources

- Project records (not versioned): requirements of spec 002 (plans, guard, vouchers, A18, A26) and the owner decisions E4, E5, G2, H4; `docs/architecture.md` (resource inventory, deployment inputs). No external service facts are stated.
