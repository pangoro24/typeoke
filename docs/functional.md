# Typeoke: functional description

This document describes what the baseline of Typeoke does for a player, in plain language. The scoring rules themselves are in [scoring.md](scoring.md); the technical view is in [technical.md](technical.md) and the structure in [architecture.md](architecture.md).

## What it is

Typeoke is a typing game played along with a song. The player types the words of the lyrics in time with the official YouTube player. The baseline is a web page for a desktop browser (a physical keyboard and a window of at least 1280 x 720). It runs entirely in the browser: there is no sign-in, no server, no stored data and no leaderboard yet.

## The song list

- The home screen lists the practice songs packaged with the application: "Typing Practice Walk" (English) and "Práctica de Escritura en el Parque" (Spanish). Each row shows the song language and opens the game.
- A song file that fails validation stays in the list, marked "Unavailable" with the reason, and cannot be started.
- The language switch (English | Español) and the "Reduce motion" switch are in the top bar. They are kept in memory only: nothing is stored in the browser, so a page reload returns to English and to the operating system's motion setting.
- When the window is smaller than 1280 x 720 CSS pixels, or the main pointer is touch, a notice says the game works best on a computer with a physical keyboard. "Continue anyway" hides it until the page is reloaded.

## The game

1. **Choose the options.** Two toggles, "Ignore accents" and "Ignore letter case", both on by default. They can be changed until the song starts and are then fixed for that play. The next play starts from the last chosen values while the page stays open.
2. **Start.** The video is cued, not autoplayed. Playback starts from the player's own play control or from the "Start" button (it reads "Resume" after a pause).
3. **Type.** The current word is highlighted. Type it and press Space or Enter to commit it. Each commit is judged on accuracy (how close the typed text is to the word) and timing (how close the commit is to the time the word is sung). A line accepts typing from 1.5 seconds before it starts; before that the word is locked and Space or Enter change nothing, and the typed text stays in the typing area. Typed text is limited to 64 characters; longer input is ignored.
4. **Live display.** Score (integer), combo (count and multiplier, for example "x1.25"), and accuracy (average of the words resolved so far; a dash before the first word, one decimal). A tier popup shows for about 800 ms next to the lyric lines, never over the player.
5. **Pause and tab switch.** If the video is paused, or the tab is hidden, the game pauses. After a hidden tab it stays paused until the player presses Resume or play.
6. **Back to songs** is always available and discards the play at once, without a confirmation.

### Scoring in brief

Each word gets a timing tier (PERFECT, GREAT, GOOD, OK, EARLY) or MISS (accuracy under 60 %, or the word expired more than 3.5 seconds late). Points grow with word length, the tier and a combo multiplier (+25 % per 10 consecutive good words, capped at 200 %), and a fixed line bonus is given for a line with every word at least 80 % accurate and no miss. Rank (S, A, B, C, D) depends on the share of the maximum base score. The exact rules and constants are in [scoring.md](scoring.md).

If the player jumps in the video (seeks), the game continues but a persistent notice says the play will not be eligible for leaderboards, and the results repeat it.

### Results

When the song ends, the side panel becomes a summary with score, rank, accuracy, hit rate, best combo and the options used, and the lyrics area becomes a line-by-line breakdown (points and line bonus per line). The player stays visible. "Play again" cues the same video from the start with a new empty play; "Back to songs" returns to the list. In a development build only, "Export recording" downloads the play as a golden-vector JSON file; a release build has no export.

The play history lists finished, abandoned and expired plays; a play still open is not listed, so a page of history may hold fewer than 20 entries.

### When the video cannot play

The game screen shows one reason and "No play was recorded": invalid video id, video not found or private, video not embeddable, playback error, or "the player could not be loaded" when the official player is not ready 10 seconds after the screen opens (no network, or blocked).

## Languages

The interface is available in English and Spanish and switches without a reload (Spanish documentation is planned and does not exist yet). The songs have their own language (`en` or `es`). Comparison of typed words follows the two options: accents and case are ignored by default; punctuation is always ignored.

## Accessibility

- Every state is carried by more than color: the six tier chips have a fixed color, an icon and the tier name; the current word is boxed, bold and has a caret; a locked word has a dashed outline and a lock icon; a miss is struck through.
- Light and dark themes follow the device; text and non-text contrast pairs were checked against 4.5:1 and 3:1.
- Everything is reachable by keyboard; a notice tells the player when the typing area lost the keyboard and how to get it back. The "Back to songs", "Start" and "Resume" controls are keyboard reachable.
- "Reduce motion" (or the system setting) turns the tier popup, lyric scroll and page transition into instant changes.
- Text size up to 200 % and browser zoom are supported: the side panel and lyrics grow and the page scrolls; the player keeps its size. The player is 640 x 360 CSS pixels with the side panel beside it from about 1130 px of page width; in a narrower window the panel moves below the player, which shrinks with the window down to 480 x 270, and below that the page scrolls horizontally.

## Limits of the baseline

- Desktop browser with a physical keyboard only; no mobile app. Verified in Chrome; Firefox was not run (see [stack-performance-review-001.md](stack-performance-review-001.md)).
- Two local practice songs. The lyric text is synthetic, written for the project; no real lyrics are included. Both songs use a public embeddable video, and the lyric timings are a typing exercise that does not follow what is sung or shown in that video. The play ends when the video ends, or 3.5 seconds (the miss window) after the last lyric line ends, whichever comes first.
- No backend, accounts, history, leaderboards or sharing. The scoring on the server (Python) exists as a library and is not yet exposed.
- Nothing is saved: a reload returns to the song list, English and default options.
- The game never downloads, stores or re-streams YouTube audio or video; it only embeds the official player ([ADR 0002](adr/0002-no-youtube-audio-or-video-handling.md), [ADR 0004](adr/0004-youtube-player-policy-compliance.md)).
- Song lyrics are copyrighted; a legal review is recommended before any public launch.
