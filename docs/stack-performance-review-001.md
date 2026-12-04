# Stack performance review, spec 001 (baseline)

- **Date:** 2026-12-02
- **For:** the project owner
- **Spec:** 001-create-baseline, task 6.1 (requirements 17.1, 17.2, 4.4)
- **Constitution commitment:** the owner reviews the performance of the Flutter web + Python stack for scalability at the closing of spec 001 and again after the first real usage data.

## Summary

- **Recommendation: keep Flutter web (Dart) for the frontend and Python for the backend**, with the conditions of the last section. Nothing in the measured data shows a failure that is certainly caused by the stack; the one open risk is the frame rate (criterion 1.5), which is not decided yet.
- **ADR 0001 gate result is NOT PASS** (criteria 1.5, 1.7 and 1.8 failed in the viability check); the owner accepted it as deviation VIAB-01. This review keeps that decision.
- **Not conclusive (as of 2026-12-04):** criteria 1.3 (key to paint), 1.5 (frame rate) and 1.9 (hidden tab) keep the values recorded from runs 1 to 6, because the owner decided on 2026-12-04 that the manual run will not be done (deviation MEASURE-MANUAL-03). 1.3 and 1.5 stay "not reliable" and 1.9 stays "provisional PASS from run 2". Firefox was never run (VIAB-FF-01, RELCHECK-FF-01, RELCHECK-FF-02). The recommendation rests on that evidence and should be re-checked with the first real usage data.
- **Nothing changes until the owner approves a constitution amendment and an ADR** (requirement 17.2). This document is a review, not a decision.

## 1. Viability measurements and re-measurement on the game screen

Full detail, method and caveats are in `docs/adr/0001-frontend-stack-flutter-web.md`. The values below are copied from it.

**How to read the numbers.** The viability check (2026-11-19, Chrome 157, 180 s) and runs 4 to 6 of the re-measurement were driven by browser automation through the debugger protocol, not by a person at a keyboard. That method distorts frame rate and timing and gives synthetic keys. Runs 1 to 3 were played by hand by the owner. The re-measurement (2026-12-02) used a temporary instrumented release build of the game screen (branch `measure/5-12`, not merged), Chrome only, default non-WebAssembly build mode, served from a local static server. Firefox: **not run**, so every Firefox value is missing for that reason.

| Criterion | Threshold | Viability check (prototype) | Game screen (runs 1 to 6) | Status |
|---|---|---|---|---|
| 1.3 key to paint | median <= 33 ms, p95 <= 50 ms, 500 keys | median 24.8 ms, p95 35.3 ms (PASS) | synthetic keys (runs 4 to 6, 48 to 73 keys): median 21.3 to 26.0 ms, p95 26.2 to 48.4 ms; the only 500-key hand run (run 3: 272.3 / 449.4 ms) is most likely an artefact of the old key pairing and is not used | **Not reliable** (fewer than 500 reliable keys; values within limits; manual run cancelled 2026-12-04, MEASURE-MANUAL-03) |
| 1.4 burst 15 chars/s, 10 s | none lost, duplicated or reordered | 150 sent, 0 lost, 0 duplicated, 0 out of order (PASS) | same result in runs 1, 4, 5, 6 | PASS |
| 1.5 frame rate | average >= 50 fps (the screen repaints on a 33 ms tick, about 30 fps by design); judged by frame span p95 < 16.7 ms and < 1 % of frames over 50 ms (MEASURE-FPS-01) | 33.6 fps, 5.58 % slow frames (FAIL, distorted method) | span p95 per run 15.1 to 20.2 ms (above 16.7 ms in five of six runs, including the hand-played runs 1 and 3); span median 3.4 to 10.5 ms; share of frames over 50 ms not recorded | **Not reliable** (not decided; manual run cancelled 2026-12-04, MEASURE-MANUAL-03) |
| 1.6 playhead drift | p95 <= 50 ms, max <= 150 ms | p95 1.1 ms, max 51.2 ms (PASS) | p95 1 ms in all runs, max 2 to 5 ms | PASS |
| 1.7 pause, buffering, resume | <= 250 ms | pause 13.9 ms, buffering not seen, resume 298.3 ms (FAIL) | 0 ms in runs 2, 4, 5, 6 (a lower bound; excludes the player's own click-to-event time) | Within limits as measured, not conclusive |
| 1.8 seek detection | <= 500 ms | 2 098.2 ms to an unloaded part of the video (FAIL) | 0 ms in runs 2, 4, 5, 6 (lower bound; buffered or unbuffered target not recorded) | Within limits as measured, not conclusive |
| 1.9 hidden tab pauses the player | <= 500 ms | 8 ms (PASS) | run 2: 12.6 ms (one hand sample); no real tab switch in the other runs | **Provisional PASS from run 2** (manual run cancelled 2026-12-04, MEASURE-MANUAL-03) |
| 1.10 player size | >= 480 x 270 CSS px | 640 x 360 (PASS) | not re-measured in the six runs | PASS |
| 1.11 focus restored by one click | one click | worked (PASS) | unchanged code path | PASS |
| 1.12 content security policy | no violation, no `unsafe-eval` or inline script | PASS | 0 violations in the release-build run of task 5.11 | PASS |

Reading: the page-dependent criteria pass (1.4, 1.6, 1.10 to 1.12). The two viability failures that depend mainly on the YouTube player and the network (1.7 resume, 1.8 seek to an unbuffered position) are neither confirmed nor ruled out on the game screen. The frame rate (1.5) is the only failure tied to Flutter and it is still undecided.

## 2. Release build size (measured 2026-12-02)

Note: the release build of this session was made on 2026-12-02. `main.dart.js` keeps the file date of the earlier build (2026-12-01) because its content was identical and the build kept the earlier file.

**Build:** a normal release build, no `MEASURE` define, branch `develop` at the merge of PR #4, Flutter 3.50.1 / Dart 3.14.0, from `src/frontend` through `cmd` with an uppercase drive letter (see problem 1):

```
cmd /c "cd /d C:\<repository>\src\frontend && flutter build web --release --csp --no-web-resources-cdn"
```

`build/web/assets/FontManifest.json` exists (Roboto and the tree-shaken icon font). Compression was computed with the Node.js `zlib` module (gzip level 9, brotli quality 11 for the folder, default quality for the loaded set); the local server sends the files uncompressed.

**Whole `build/web` folder (39 files):** 42 777 667 bytes raw, 14 337 281 gzip, 10 903 517 brotli. It is large because Flutter copies every engine variant (six Wasm files and their JavaScript loaders and symbol maps) into the output; a browser loads only one of them. A deployment can leave the unused variants out (decision for spec 003, not made here).

**What a browser loads (Chrome, default mode, 12 requests plus `index.html`):** 8 825 610 bytes raw (file sizes of the build; the cold-load runs in section 3 counted 8 828 429 bytes as loaded by the browser, and the two counts were not reconciled, so they come from different measurements); **3 162 821 bytes gzip; 2 383 910 bytes brotli.**

| File | Raw | gzip | brotli |
|---|---|---|---|
| `canvaskit/chromium/canvaskit.wasm` | 5 463 539 | 2 093 201 | 1 551 043 |
| `main.dart.js` | 2 900 830 | 848 072 | 649 292 |
| `canvaskit/chromium/canvaskit.js` | 86 270 | 27 470 | 24 184 |
| `flutter_bootstrap.js` | 14 152 | 5 569 | 4 839 |
| Fonts (Roboto regular and medium, icon subset) | 346 204 | 185 420 | 152 049 |
| Fixtures, manifests, favicon, `index.html` | 14 615 | about 3 100 | about 2 500 |

Other engine files in the folder that this browser does not load: `canvaskit/canvaskit.wasm` 7 315 452 raw, `skwasm.wasm` 3 612 593, `skwasm_heavy.wasm` 5 232 730, `wimp.wasm` 3 604 775, `webparagraph/canvaskit.wasm` 3 753 480.

The build prints that a WebAssembly build (`--wasm`) would succeed (dry run); it was not tried, so its size and speed are not known. The viability check recorded 8 245 478 bytes transferred (uncompressed, an older build); the figure is now 8 825 610 bytes with the game screen.

## 3. Cold and warm load time of the final game (measured 2026-12-02)

**Method:** headless Chrome 158.0.8127.91 on the development PC (Windows 10, 16 GB), driven through the debugger protocol; window 1280 x 800. Page: the release build above, served by a Python static server on `127.0.0.1:8099` (`py -3 -m http.server`, no compression, no cache headers). A script injected before the page registers a `flutter-first-frame` listener and a mutation observer for the `flt-glass-pane` element and records `performance.now()`. Three samples each, median reported.

- **Cold:** a fresh browser profile per sample (empty cache) with the cache disabled.
- **Warm:** the second navigation in the same profile with the cache enabled (files served from the browser cache, no service-worker involvement tested separately).
- A screenshot after each load shows the song list with both fixtures (the Spanish title with its accent renders).

| Measure | Sample 1 | Sample 2 | Sample 3 | Median |
|---|---|---|---|---|
| Cold: first Flutter frame (song list shown) | 1 047 ms | 924 ms | 975 ms | **975 ms** |
| Cold: Flutter view element created | 770 ms | 657 ms | 702 ms | 702 ms |
| Cold: bytes loaded | 8 828 429 | 8 828 429 | 8 828 429 | 8.8 MB (uncompressed) |
| Warm: first Flutter frame | 289 ms | 278 ms | 296 ms | **289 ms** |
| Warm: bytes from the network | 0 | 0 | 0 | 0 |

**Limits of these numbers.** A local server on the loopback interface excludes network latency and bandwidth; on a real connection the cold load is dominated by the download of about 3.2 MB (gzip) or 2.4 MB (brotli) if the host compresses, or 8.8 MB if it does not. The run was done on a development PC with other programs open; three samples are enough for an order of magnitude, not for a statistic. The viability check measured 1 580.6 ms for the first frame of an earlier, smaller prototype on Flutter 3.47.5; the two values are not a like-for-like comparison. Real networks, other browsers, low-end devices and the hosting setup (compression, cache headers, CDN) were not measured and belong to spec 003.

## 4. Duration of the last CI runs (GitHub Actions, measured from the API)

Source: `gh run list` and `gh run view --json jobs` on the repository, the last five successful runs (two on `develop`, three on `feature/game-screen` pull requests; all conclusions `success`). Duration of a job is `completedAt - startedAt`. Jobs run on GitHub-hosted Linux runners; `parity` waits for `python` and `flutter`.

| Run (event, branch) | python | flutter | security | parity |
|---|---|---|---|---|
| 47007497096 (push, develop, merge of PR #4) | 15 s | 145 s | 17 s | 9 s |
| 47004839802 (pull request, feature/game-screen) | 19 s | 172 s | 14 s | 12 s |
| 46798760081 (pull request, feature/game-screen) | 14 s | 173 s | 13 s | 14 s |
| 46792506767 (pull request, feature/game-screen) | 16 s | 170 s | 13 s | 21 s |
| 46774430942 (pull request, feature/game-screen) | 22 s | 165 s | 12 s | 13 s |
| **Median** | 16 s | **170 s** | 13 s | 13 s |
| **Maximum** | 22 s | **173 s** | 17 s | 21 s |

The longest job is always `flutter` (analyze, format check, tests with goldens, Chrome scoring tests, coverage check, release build). An older `develop` run (46552302556, merge of PR #3) took 203 s for `flutter`, the highest value seen. Because `parity` runs after both, a run takes roughly the `flutter` time plus the `parity` time (about 155 to 190 s, an estimate from the job durations, queueing not included). The Python job is short and is not a scaling concern.

## 5. Problems met with Flutter web during the baseline

| # | Problem | Impact | Workaround or state |
|---|---|---|---|
| 1 | `flutter build web` started from a lowercase `c:\` working directory reports success but leaves `build/web/assets` empty | no fonts, manifests or service worker; the page renders without text | build through `cmd` with an uppercase drive letter and check that `FontManifest.json` exists; noted in ADR 0001. CI on Linux is not affected |
| 2 | Content Security Policy: the engine fetched Roboto and fallback fonts from `fonts.gstatic.com`, which the strict policy refuses | no text at all under the policy | Roboto bundled from the SDK (Apache-2.0); build flags `--csp` and `--no-web-resources-cdn`; bootstrap as an external script. A latent `fonts.gstatic.com` fallback string remains in `main.dart.js`; it would be refused if a glyph were missing from the bundled font (not seen). `style-src 'unsafe-inline'` and `wasm-unsafe-eval` stay in the policy, whether they can be removed was not tested |
| 3 | DOM focus stayed in the YouTube iframe after a click on the player | typed keys were lost | the iframe is blurred and focus goes to the Flutter view on the next click (criterion 1.11 passes) |
| 4 | A missing `WidgetsFlutterBinding.ensureInitialized()` in `main()` | the release build showed "No songs found" because the load error was shown as an empty list; unit and widget tests passed, only a release-build run in a real browser showed it | fixed (the call is in `main()`); the error state was later separated from the empty list ("songs could not be loaded", review finding F2 of task 5.6), which removes the masking. Such a run in a real browser is part of the checklist |
| 5 | Coverage tooling: the Flutter tools give no per-directory threshold; the coverage file uses backslash paths on Windows; interop files cannot be covered by unit tests | needed an own script | `scripts/check_dart_coverage.py` (normalizes paths, thresholds per directory, excludes the browser-interop files); 100 % for `lib/scoring/`, at least 85 % for the rest of the logic |
| 6 | Number semantics on the web: `1.0` decodes as the integer 1, so Dart on the web cannot reject whole-number floats in the vector files | five scoring tests are skipped on the web and run on the VM; a parity risk for the scoring rule book | accepted; the vectors are run on both the VM and Chrome in CI, and the parity job compares them |
| 7 | (Not Flutter-specific.) Service-worker and browser cache serve a stale build after a rebuild | a rebuilt page can show the previous build; the owner was advised to use a private window for the measurement runs | open in a private window or clear site data when testing a new build |
| 8 | Frame rate: the screen repaints on a 33 ms tick (cap of about 30 fps by design); automation stalls the page and distorts the frame intervals | criterion 1.5 cannot be decided from automated runs; span p95 was above 16.7 ms in five of six runs | decision MEASURE-FPS-01; the manual run was cancelled on 2026-12-04 (MEASURE-MANUAL-03), so it stays undecided |
| 9 | Typed accents and dead keys: text typed through automation lost the accented letters; the typing buffer was extended to accept a base letter plus combining marks | unconfirmed; matters for Spanish and Portuguese | not checked on a real keyboard; the manual run was cancelled on 2026-12-04 (MEASURE-MANUAL-03) |
| 10 | Large release output: 8.8 MB loaded raw (3.2 MB gzip) and a 42.8 MB folder because every engine variant is copied | slow first visit on slow networks; larger deployment artefact | compression and pruning at deployment (spec 003); `--wasm` not tried |
| 11 | (Not Flutter-specific; framework version change.) Framework changes during the baseline: the move from Flutter 3.47.5 to 3.50.1 replaced the `package:flutter/material.dart` import with `package:material_ui` (a new direct dependency needing the owner's approval); the viability check was not repeated on the new version | extra review and one unrepeated measurement | accepted; no manual run on 3.50.1 will be done (MEASURE-MANUAL-03) |
| 12 | (Not Flutter-specific.) The YouTube player caused several of the early failures: the player was polled before `onReady`, several videos tried did not allow embedding, resume and seek reactions depend on the player and the network | false failures in the first runs | polling starts after `onReady`; both fixtures use a public embeddable video (FIXVIDEO-01) |
| 13 | Firefox was not available for any run | no cross-browser evidence | open (VIAB-FF-01, RELCHECK-FF-01, RELCHECK-FF-02) |

## 6. What could not be measured, and why

| Item | Reason | When |
|---|---|---|
| 1.3 with at least 500 hand-typed keys after the pairing fix | no hand-typed run after the fix; synthetic keys are not a hand latency | not scheduled: manual run cancelled 2026-12-04 (MEASURE-MANUAL-03) |
| 1.5 frame span p95 and share of frames over 50 ms, without automation | automated runs distort it; the share over 50 ms is not recorded by the overlay | not scheduled (MEASURE-MANUAL-03) |
| 1.9 real tab switch | the page did not become hidden while automation was attached | not scheduled (MEASURE-MANUAL-03) |
| Accented letters and n-tilde on a real keyboard | needs a real keyboard | not scheduled (MEASURE-MANUAL-03) |
| Every Firefox value | no Firefox available to the owner | not scheduled |
| Load time over a real network, on other devices, with compression and cache headers | local loopback server only | spec 003 (deployment) |
| Size and speed of the WebAssembly build mode | not built | optional, if the frame rate decision needs it |
| Buffered versus unbuffered seek targets in 1.8 | not recorded in the run files | not scheduled (MEASURE-MANUAL-03) |

The manual run will not be done (MEASURE-MANUAL-03, 2026-12-04); the values above are the final ones for spec 001.

## 7. Recommendation

**Keep Flutter web for the frontend and Python for the backend through spec 002.**

Reasons:

1. The criteria that depend on the page itself pass (burst, playhead drift, player size, focus, policy), and key-to-paint is within its limits on every synthetic sample. It is not proven by a hand run: the only 500-key hand run (run 3) gave a median of 272 ms, which stays unexplained (see criterion 1.3 in section 1), so 1.3 must not be read as safe.
2. The two failures that depend mainly on the YouTube player and the network (resume, seek) would likely appear in any frontend; on the game screen they are within limits as measured, with the caveats above.
3. The scoring rules live in Dart and Python and are tied by shared golden vectors that run in CI, so the scoring does not depend on the UI toolkit; a later change of UI stack would not reopen the scoring rules, although a TypeScript UI would need a third copy of the live scoring or a different split.
4. CI is short (about 3 minutes, dominated by the `flutter` job) and the build, tests and goldens are reproducible.
5. Load time is acceptable on a local server (975 ms cold, 289 ms warm); the real cost is the download size, which compression, pruning of unused engine variants and cache headers can reduce at deployment.

Risks and conditions:

- **Frame rate (1.5) is the open risk.** If a later hand-played measurement gives a frame span p95 above 16.7 ms or more than 1 % of frames over 50 ms, the screen should first be optimized (the 33 ms repaint tick and the line animation are the first suspects) and re-measured. If it still fails, the stack should be reviewed again, with Svelte + TypeScript as the fallback named in ADR 0001.
- If the real-keyboard check shows that accented letters or dead keys are lost, that is a blocker for Spanish and Portuguese and needs a fix before spec 002 depends on it.
- Firefox remains unverified; this stays a gap in the evidence.
- The review will be repeated after the first real usage data, as the constitution commits.

**Nothing changes until the owner approves a constitution amendment and an ADR.** This recommendation proposes no change of stack; if the owner later decides to change it, the change needs both.
