# ADR 0001: Frontend stack, Flutter web

- **Status:** Accepted (2026-11-19). Gate result NOT PASS (see "Result"); the owner chose to keep Flutter web with the failures accepted (deviation VIAB-01).
- **Date:** 2026-11-19
- **Spec:** 001-create-baseline, milestone 1 (tasks 1.5 and 1.6)

## Result

**NOT PASS.** On Chrome, criteria 1.5 (frame rate), 1.7 (resume reaction) and 1.8 (seek detection) failed; Firefox was NOT RUN (deviation VIAB-FF-01, accepted). The owner accepted this result and kept Flutter web (2026-11-19, see "Decision"). The prototype in `src/frontend/lib/viability/` is kept as is.

The game screen was re-measured afterwards: partial, see section "Re-measurement on the game screen".

## Context

The brief proposed TypeScript end to end. The owner chose Flutter web for the frontend and Python for the backend (deviation STACK-01), with scoring written twice (Dart for live scoring, Python as the authority) and kept equal by shared golden vectors. Because a Flutter web canvas app might not meet the latency and frame-rate needs of a typing game next to the official YouTube IFrame player, milestone 1 is a gate: a disposable release-build prototype is measured against the thresholds of requirements 1.3 to 1.12 before any game code is written.

## Method

- **Prototype:** release build, default (non-WebAssembly) build mode, served from a local static server on `127.0.0.1` so the page runs under its own-origin Content Security Policy (a meta tag). The official YouTube IFrame player (640 x 360 CSS px) sits beside a typing area and scrolling synthetic lyric lines.
- **Video (A22):** a public Blender Foundation video, embeddable; its id was typed at run time and is not stored in any file. The owner's own video was not yet available. No advertisement was recorded in the run notes; this was not checked explicitly.
- **How the run was done (read this before the numbers).** The run was an automated browser-driven run: a browser automation tool drove the page through the browser debugger protocol, not a person at a keyboard. The owner accepted this second automated run as the evidence for this ADR instead of a manual run. This approach distorts frame rate and timing, so criteria 1.5, 1.7 and 1.8 in particular are not clean measurements (the debugger protocol adds work to the page and the window was not driven as a user would). Their failures may be partly or wholly artefacts of the method, or real; this run cannot tell. Generated keystrokes (criteria 1.3 and 1.4) go through the same keyboard path as real keys, but physical keyboard delay is not included.
- **Hand-typed latency excluded.** The run also recorded text typed through the automation tool (75 keystrokes, median 882.8 ms, p95 910.9 ms). That number comes from the automation tool's synthetic input and is not meaningful; it is excluded from every verdict.
- **Earlier run:** a first automated run (same method, measurement bugs since fixed, not valid for the verdict) saw the player resume in 283.8 ms after `playVideo()`, which corroborates the 1.7 resume failure of the second run (298.3 ms). Its 1.3 values (median 34.3 ms, p95 56.5 ms) were over the limits, unlike the second run; the difference is not explained and shows how method-sensitive the numbers are.
- **Duration:** 180 s continuous run, as required by 1.2.
- **Repetition:** the 1.7 resume was measured four times through the API inside the run; 1.5 and 1.8 were measured once per run (two runs in total, both failing). The measurement is unreliable for 1.5, 1.7 and 1.8 in the sense above; they are recorded as FAIL, never as passing.

## Environment

| Item | Value |
|---|---|
| Date | 2026-11-19 |
| Machine | Windows 10 desktop (development PC), 6-core laptop-class CPU, 16 GB RAM |
| Chrome | 157 (from the user agent of the run; devicePixelRatio 1) |
| Firefox | NOT RUN, accepted (VIAB-FF-01) |
| Flutter | 3.47.5, stable channel, framework revision 6a19cca564 (2026-09-17), engine revision af7e796e16, Dart 3.13.4 (`flutter --version` on 2026-11-19) |
| Renderer | the default web renderer of that Flutter version, without the WebAssembly option; the exact renderer name was not verified in the documentation |

The project moved to Flutter 3.50.1 / Dart 3.14.0 on 2026-11-30; the viability check was not repeated on that version.

## Measured values (Chrome 157, 180 s run, against thresholds)

| Criterion | Measure | Threshold | Value | Outcome |
|---|---|---|---|---|
| 1.3 | key-to-paint latency, 500 generated keystrokes | median <= 33 ms, p95 <= 50 ms | median 24.8 ms, p95 35.3 ms | PASS |
| 1.4 | burst 15 chars/s for 10 s | none lost, duplicated or reordered | 150 sent, 10 008.6 ms, 0 lost, 0 duplicated, 0 out of order, 0 unexpected | PASS |
| 1.5 | frame rate while lines scroll | average >= 50 fps, < 1 % frames over 50 ms | 33.6 fps average, 5.58 % slow frames (about 49 fps mid-run, falling during seeks and the end credits) | FAIL (distorted method) |
| 1.6 | playhead drift | p95 <= 50 ms, max <= 150 ms | p95 1.1 ms, max 51.2 ms | PASS |
| 1.7 | pause / buffering / resume reaction | <= 250 ms | pause 13.9 ms, buffering 0 ms (no buffering event observed), resume 298.3 ms | FAIL (resume; distorted method; corroborated by 283.8 ms in the earlier run) |
| 1.8 | seek detection | <= 500 ms | 2 098.2 ms (jump to a part of the video not yet loaded) | FAIL (distorted method) |
| 1.9 | hidden tab pauses the player | <= 500 ms | 8 ms | PASS |
| 1.10 | player size and visibility | >= 480 x 270 CSS px, not covered | 640 x 360 | PASS |
| 1.11 | focus: one click on the typing area restores typing | one click | worked | PASS |
| 1.12 | CSP | no violation, no `unsafe-inline` or `unsafe-eval` for scripts | meta tag present, no violation reported | PASS |

The buffering value of 0 ms means no buffering transition was seen during the run; it is not evidence that buffering reacts quickly.

### Informational values (A3)

| Value | Result |
|---|---|
| Release build transferred | 8 245 478 bytes encoded (served by a plain static server, probably uncompressed; a compressed figure was not measured) |
| First frame, cold load | 1 580.6 ms (page not served from cache) |
| Warm load time | not measured |
| JS heap after 3 minutes | 80 983 847 bytes (about 81 MB; 73 368 231 bytes at the end of the sample taken earlier) |

## Content Security Policy

Used (meta tag in `web/index.html`): `default-src 'none'; script-src 'self' 'wasm-unsafe-eval' https://www.youtube.com; frame-src https://www.youtube.com https://www.youtube-nocookie.com; connect-src 'self' https://www.youtube.com; img-src 'self' data: blob: https://i.ytimg.com; style-src 'self' 'unsafe-inline'; font-src 'self' data:; worker-src 'self' blob:; manifest-src 'self'; object-src 'none'; base-uri 'self'; form-action 'none'`.

- No `unsafe-eval`, no inline scripts. `wasm-unsafe-eval` is present as allowed by A4; whether the default build mode runs without it was not tested, so "needed" is not verified.
- `style-src 'unsafe-inline'` is present because the engine sets inline styles; whether it can be removed was not tested.
- Build flags: `--csp` (avoids code that needs `unsafe-eval`) and `--no-web-resources-cdn` (engine assets served from our origin). Not re-verified against the Flutter documentation on 2026-11-19; they are the flags found and used during task 1.2.
- The bootstrap is an external `flutter_bootstrap.js` loaded with a script tag, so no inline script is needed.

## Findings from the prototype

1. **DOM focus stayed in the YouTube iframe** after a click on the player, so typing was lost. Fixed: the iframe is blurred and focus goes to the Flutter view on the next click (criterion 1.11 passes).
2. **`getCurrentTime` was polled before the player's `onReady`** and failed. Fixed: polling starts after `onReady`.
3. **No text rendered under the CSP**, because Flutter fetched Roboto and fallback fonts from `fonts.gstatic.com`. Fixed: Roboto is bundled from the Flutter SDK (Apache-2.0, with its license file). `fonts.gstatic.com` stays unlisted in the CSP; a glyph outside the bundled font falls back to the engine's default, and enabling the `fonts.gstatic.com` fallback only for such glyphs remains a decision for the game screen.
4. **Accented characters (open item, unconfirmed).** Text typed through the automation tool with o-acute, n-tilde and u-umlaut arrived without those characters. This could be the synthetic key events of the automation tool or a real defect in the typing capture. It is NOT marked as passing. The owner must type accented letters and n-tilde once on a real keyboard to confirm. This matters for a typing game in Spanish and Portuguese.

## Decision

**Keep Flutter web (owner decision, 2026-11-19), accepting the NOT PASS result** (deviation VIAB-01). Reading of the evidence: the criteria that depend on the page itself (latency, burst, drift, focus, CSP, player size, hidden tab) pass; resume (1.7) and seek to an unbuffered position (1.8) depend mainly on the YouTube player and the network, and would likely be similar in another frontend stack; frame rate (1.5) is the one failure tied to Flutter, and it is the measurement the automated method distorts most (about 49 fps mid-run).

Flutter web (Dart) for the frontend, Python for the backend (replacing the brief's TypeScript stack, STACK-01), scoring in both languages tied by golden vectors. Fallback if the open checks below fail badly: Svelte + TypeScript.

Open checks, to run before game code relies on them: frame rate with the window in front on a real run, accented letters and n-tilde typed on a real keyboard, and Firefox (VIAB-FF-01).

The owner commits to review stack performance for scalability at the closing of spec 001 and after the first real usage data.

## Consequences

- **Build must not run from a lowercase `c:\` working directory.** `flutter build web` started from a `c:\...` path (as an editor terminal may give) reports success but leaves `build/web/assets` empty: no FontManifest, fonts, shaders or service worker, and the page renders without text. Build through `cmd /c "cd /d C:\...\src\frontend && flutter build web --release --csp --no-web-resources-cdn"` (uppercase drive letter), and check that `build/web/assets` is not empty. CI on Linux is not affected.
- Frontend assets (Roboto and any other font) are bundled; the app does not depend on a font CDN, and the CSP stays strict.
- The release build is large (about 8 MB uncompressed transfer), which matters for the cold load time; compression and the stack review will revisit it.
- Firefox is not covered. Until it runs, the result cannot be PASS (criteria 1.14 and 1.15 require every browser of A1).
- `src/frontend/lib/viability/` stays in the repository until the open checks above have run (it is the tool that runs them); its removal or reuse (A2) is decided then.
- Facts about Flutter web (CSP flags, renderer defaults) and the YouTube IFrame API (state events, `getCurrentTime`) were taken from the prototype work and not re-checked against the documentation pages on the date of this ADR: not verified.

## Re-measurement on the game screen

**Status:** final for spec 001 (measured 2026-12-02, task 5.12; closed 2026-12-04). The game screen was measured in Chrome only. The final run by the owner, by hand and without automation (at least 500 hand-typed keys for 1.3, frame rate for 1.5, a real tab switch for 1.9), was planned for the end of the project (deviation MEASURE-MANUAL-01) and will not be done: on 2026-12-04 the owner decided to close the spec with the values of runs 1 to 6 (deviation MEASURE-MANUAL-03). Criteria 1.3 and 1.5 stay "not reliable" and 1.9 stays "provisional PASS from run 2". The verdict of this ADR (NOT PASS, Flutter web kept) is unchanged by this section.

**Firefox: not run.** The Verify line of task 5.12 asks for both browsers; Firefox was not run (deviation RELCHECK-FF-02, together with VIAB-FF-01). Every Firefox value is "not run".

### How the runs were done

- **Build:** a temporary instrumented release build of the game screen. A `MEASURE` compile-time define adds a measurement overlay that reuses the viability metrics code. It lives on the branch `measure/5-12`, which exists locally and on origin and is not merged; commit 479018e (the pairing fix) is only on that branch. It was kept for a manual run that will not be done (MEASURE-MANUAL-03, 2026-12-04); deleting it needs the owner's authorization. Default (non-WebAssembly) release build, served from a local static server on `127.0.0.1`.
- **Browser:** Chrome only (version 158 in the headers of runs 1 to 3; not recorded in runs 4 to 6).
- **Video:** the public embeddable fixture video `aqz-KE-bpKQ` (deviation FIXVIDEO-01), for both fixtures (English and Spanish line sets).
- **Runs 1 to 3:** played by hand by the owner, UI in English, English fixture. Run 1 is a partial paste of the results. Only run 3 reached 500 keystrokes (503); runs 2 and 3 played 23.2 s and 59.7 s.
- **Runs 4 to 6:** driven by browser automation through the debugger protocol (UI en with the Spanish fixture, UI es with the English fixture, UI es with the Spanish fixture), on build 479018e (after the pairing fix). With runs 1 to 3 this covers every combination of UI language (en, es) and fixture (EN, ES).
- **What the automation distorts.** The keys are synthetic, so 1.3 is not a hand-typing latency and has fewer than 500 samples. Frame rate (1.5) is distorted: the debugger protocol and the screenshots stall the page, so the frame intervals contain long idle gaps (average 10.0 to 11.8 fps, 26 to 57 % slow intervals) while the cost of each frame stays short. In the completed runs 4 to 6 the tab switch (1.9) did not make the page hidden (the visibility state stayed "visible" while the automation was attached); an aborted attempt of run 4 did record one hidden event, but its data was lost. Criteria 1.6, 1.7 and 1.8 read the player state, not input latency, and are less affected; the pause, resume and seek were triggered by clicking the player or its progress bar.

### Measurement caveats

- **1.3 (key to paint).** The overlay pairs each key with the next change of the typed text. After the pairing fix (479018e) the value is a lower bound when keys overlap; dead-key accents are under-sampled and Backspace is not measured. The earlier run-3 value (median 272.3 ms, p95 449.4 ms, 503 keys) is most likely a measurement artefact of the old key pairing, which matched keys that changed nothing with later changes (latencies up to the 500 ms window); this is not proven, and there is no hand-typed run after the fix. It is not used. Run 2 (before the fix, normal typing, 21 keys) gave 17.0 / 27 ms.
- **1.4 (burst).** Verified at the `GameSession.type` boundary: every generated key must be registered once, in order. Delivery of browser key events to the page was verified in milestone 1 and is not repeated here.
- **1.5 (frame rate).** The game screen repaints on a 33 ms tick (plus a 250 ms slide per line), so about 30 fps is the cap by design, below the 50 fps of the criterion. Per owner decision MEASURE-FPS-01, 1.5 is judged by the span of each frame (build plus raster) with p95 below 16.7 ms and fewer than 1 % of frames with a span over 50 ms, on a manual run without automation. The share of frames with a span over 50 ms is not recorded in any run. The "slow share" in the run files is the share of frame intervals over 50 ms, so it also counts idle gaps and is not that measure. The frame counter grew in runs 2 to 6 (frames 471, 1 344, 567, 620 and 318); run 1 reported 522 intervals and no frame count.
- **1.6 (playhead drift).** The overlay probe runs every 20 ms and is not synchronised with the 100 ms poll of the player, so p95 is slightly diluted; the maximum is meaningful.
- **1.7, 1.8, 1.9 (reaction times).** A value of 0 ms means the game reacted in the same probe or event as the player state report: a lower bound that excludes the time YouTube takes between the click and its own event (probe 20 ms). Buffering 0 means no buffering was seen, as in the viability check. The run files do not record whether the seeks went to buffered or unbuffered positions; the viability failure of 1.8 was a seek to a part of the video not yet loaded, so these values are not comparable with it.
- **Accents.** In run 6 words with accents were typed through the automation and scored on screen. That is synthetic input; the real-keyboard check of the open item (finding 4) is not checked; the final manual run will not be done (MEASURE-MANUAL-03, 2026-12-04).

### Results per criterion

Viability values are from the table above (automated prototype run). Game-screen values are from the six runs of 2026-12-02.

| Criterion | Threshold | Viability check | Game screen | Result |
|---|---|---|---|---|
| 1.3 key-to-paint | median <= 33 ms, p95 <= 50 ms, 500 keys | median 24.8 ms, p95 35.3 ms | runs 4 to 6 (synthetic keys, 73, 73 and 48): median 21.3 to 26.0 ms, p95 26.2 to 48.4 ms; run 2 (21 keys): 17.0 / 27 ms; run 3 (503 hand keys): 272.3 / 449.4 ms, most likely an artefact of the old pairing, not used | not reliable (fewer than 500 keys after the fix; values within the limits) |
| 1.4 burst | 15 chars/s for 10 s, none lost, duplicated or reordered | 150 sent, 0 lost, 0 duplicated, 0 out of order | runs 1 and 4: 150 sent, 150 registered, 0 lost, 0 duplicated, 0 out of order; runs 5 and 6: 150 sent, 0 lost, 0 duplicated, 0 out of order; about 10 001 ms (runs 2 and 3: no burst) | PASS |
| 1.5 frame rate | average >= 50 fps (cap ~30 fps by design); judged by span p95 < 16.7 ms and < 1 % frames with span over 50 ms (MEASURE-FPS-01) | 33.6 fps, 5.58 % slow | span p95 per run: 19.2 (run 1), 15.1 (2), 20.2 (3), 19.1 (4), 18.9 (5), 16.8 (6) ms; span median 3.4 to 10.5 ms; average 10.0 to 24.8 fps; interval slow share 15.4 to 56.5 %; share of frames with span over 50 ms not recorded | FAIL as measured, not reliable (the hand-played runs 1 and 3 already show span p95 of 19.2 and 20.2 ms, above 16.7 ms, but they were short; the automated runs are distorted; not decided; the manual run will not be done, MEASURE-MANUAL-03, 2026-12-04) |
| 1.6 playhead drift | p95 <= 50 ms, max <= 150 ms | p95 1.1 ms, max 51.2 ms | p95 1 ms in all six runs; max 5, 3, 5, 3, 3, 2 ms (runs 1 to 6); 969 to 2 748 samples | PASS |
| 1.7 pause / buffering / resume | <= 250 ms | pause 13.9 ms, buffering 0, resume 298.3 ms (FAIL) | runs 2, 4, 5, 6: pause 0 ms, buffering 0 ms, resume 0 ms; run 1: pause 0 ms only; run 3: pause and resume 0 ms | within limits as measured, not conclusive (lower bound; excludes YouTube's own click-to-event time) |
| 1.8 seek detection | <= 500 ms | 2 098.2 ms (FAIL) | runs 2, 4, 5, 6: 0 ms, seek notice shown in runs 4 and 5 (progress-bar clicks, for example 0:31 to 0:42); buffered or unbuffered target not recorded; runs 1 and 3: none | within limits as measured, not conclusive (lower bound; target buffering not recorded) |
| 1.9 hidden tab pauses | <= 500 ms | 8 ms | run 2: 12.6 ms (hand-played, single sample, provisional); runs 1 and 3: not measured; runs 4 to 6: the page did not become hidden in the completed runs | provisional PASS on one hand-played sample; no further run (MEASURE-MANUAL-03, 2026-12-04) |

Summary: on the game screen, 1.4 and 1.6 meet their thresholds in Chrome. 1.7 and 1.8 are within their limits as measured but not conclusive: the 0 ms values are lower bounds and the run files do not say whether the seeks went to buffered positions, so the viability failures of resume and seek are neither confirmed nor ruled out. 1.9 has one provisional hand-played sample. 1.3 is within the limits but not reliable. 1.5 is not decided: the per-frame cost is short (span median 3.4 to 10.5 ms) but the span p95 is above 16.7 ms in five of six runs, including the hand-played runs 1 and 3, and the share of frames over 50 ms is not recorded. Not done and not scheduled: the run by hand (1.3, 1.5, 1.9; MEASURE-MANUAL-03, 2026-12-04) and Firefox.
