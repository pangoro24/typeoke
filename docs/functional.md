# Typeoke: functional description

This document describes what Typeoke does for a player, in plain language. The scoring rules themselves are in [scoring.md](scoring.md); the technical view is in [technical.md](technical.md) and the structure in [architecture.md](architecture.md). The backend is built and tested but not deployed yet (the first deployment is "spec 003" in the project plan), so every signed-in flow below runs today against a simulated server in development builds.

## What it is

Typeoke is a typing game played along with a song. The player types the words of the lyrics in time with the official YouTube player. It is a web page for a desktop browser (a physical keyboard and a window of at least 1280 x 720). Accounts are by invitation only: the owner creates each player and there is no self sign-up. The player signs in, pastes a YouTube link, plays the song, and the server checks the typing, computes the score and keeps the history.

## Signing in and out

- **Sign in.** The first screen asks for an email and a password. A wrong email or password shows one message that does not say which of the two was wrong.
- **First sign-in.** An invited player starts with a temporary password and must choose a new one (at least 12 characters, with upper and lower case letters, a number and a symbol). The temporary password expires after 7 days; after that the player asks the person who invited them for a new one.
- **Forgot password.** The player asks for a code by email, enters it with a new password and signs in again. The message after asking is the same whether or not an account exists for that email.
- **Staying signed in.** The sign-in lasts for the tab: a reload keeps the player signed in for up to 8 hours, and closing the tab ends it. The app renews the short access token by itself. When it cannot (it expired or was revoked), the player sees "Your sign-in expired. Sign in again." If this happens during a play, a dialog asks to sign in again and keeps the game and its unsent result.
- **Sign out** ends the sign-in and the stored refresh token is revoked.
- After too many wrong attempts the sign-in service asks the player to wait a few minutes.

The app has three places, in the top bar: **Play**, **History** and **Account**. The language switch (English | Español) and the "Reduce motion" switch stay in the top bar; both are kept in memory only, so a page reload returns to English and to the operating system's motion setting.

## Plans and daily allowances

| Plan | Plays per day | New songs per day |
|---|---|---|
| Free | 3 | 10 |
| Pro | 10 | 10 |
| Max | up to 100 (a ceiling set by configuration) | 10 |

- A player without a valid plan is on Free. A paid plan has an end date; after it the player is on Free again.
- The day changes at 00:00 UTC; the app shows the time of the next reset in the player's local time.
- A **play** counts when it starts (when the player presses Start), not when it finishes. Leaving a song after pressing Start still counts that play.
- A **new song** is one the server has to look up (see "Play a song"). Songs already looked up by anyone are served again without counting.
- The Account screen shows the plan, the days left, the plays used and left today, the new songs left today and the lifetime total.
- If the plan cannot be checked, the app says so and the player tries again later; a storage failure never gives free plays.

## Play a song

1. **Paste a link** on the Play screen. Only https YouTube video links are accepted (`youtu.be/<id>`, `youtube.com/watch?v=<id>` also on `www.` and `m.youtube.com`, and `www.youtube.com/shorts/<id>`); anything else gets "This is not a YouTube video link".
2. **Check song.** The server reads the video's title, channel and length, finds time-synced lyrics from the lyrics service, and identifies the song. A new song can take up to 15 seconds. The answer has the song title and language (English or Spanish), never the lyric text of a song the player has not played.
3. **Play this song.** The app starts a server session, which counts one play, shows how many plays are left and gets the lyrics. "A play counts when you press Start."
4. **Type** as described in "The game" below. The player never sees a score computed by the app as final: the server checks the typing and returns the score.
5. **Results** show the server's score, rank, accuracy, hit rate and best combo.

Songs the player played before appear under "Recently played" and can be started again. In a development build only, a "Practice songs" section lists the two packaged practice songs; they use no server session and nothing is counted or saved.

A video that is longer than 5 minutes, not embeddable, private or missing, without synced lyrics, not a song, or in another language than English or Spanish cannot be played; the app says why (see "Messages").

### The game

1. **Choose the options.** Two toggles, "Ignore accents" and "Ignore letter case", both on by default. They can be changed until the song starts and are then fixed for that play. The next play starts from the last chosen values while the page stays open.
2. **Start.** The video is cued, not autoplayed. Playback starts from the player's own play control or from the "Start" button (it reads "Resume" after a pause).
3. **Type.** The current word is highlighted. Type it and press Space or Enter to commit it. Each commit is judged on accuracy (how close the typed text is to the word) and timing (how close the commit is to the time the word is sung). A line accepts typing from 1.5 seconds before it starts; before that the word is locked and Space or Enter change nothing, and the typed text stays in the typing area. Typed text is limited to 64 characters; longer input is ignored.
4. **Live display.** Score (integer), combo (count and multiplier, for example "x1.25"), and accuracy (average of the words resolved so far; a dash before the first word, one decimal). A tier popup shows for about 800 ms next to the lyric lines, never over the player. The live score is a preview; the final score comes from the server.
5. **Pause and tab switch.** If the video is paused, or the tab is hidden, the game pauses. After a hidden tab it stays paused until the player presses Resume or play.
6. **Back to songs / leaving.** Leaving a song with a server session asks for confirmation ("Leave this song?"): the play still counts toward today and its score is not saved. After the song ends, leaving before the result is saved asks "Leave without saving?".

### Scoring in brief

Each word gets a timing tier (PERFECT, GREAT, GOOD, OK, EARLY) or MISS (accuracy under 60 %, or the word expired more than 3.5 seconds late). Points grow with word length, the tier and a combo multiplier (+25 % per 10 consecutive good words, capped at 200 %), and a fixed line bonus is given for a line with every word at least 80 % accurate and no miss. Rank (S, A, B, C, D) depends on the share of the maximum base score. The exact rules and constants are in [scoring.md](scoring.md).

If the player jumps in the video (seeks), the game continues but a persistent notice says the play will not be eligible for leaderboards, and the results repeat it. A seeked play still counts in the player's total.

### Results

When the song ends, the app sends the typing record to the server and shows "Saving your result". If the server cannot be reached the app retries three times, then offers "Try saving again"; the play still counts toward today. The summary shows score, rank, accuracy, hit rate, best combo and the options used, and the lyrics area becomes a line-by-line breakdown (points and line bonus per line). "Play again" starts a new play of the same song on the same screen; it counts as one more play today and is disabled when no plays are left. "Back to songs" returns to the list. In a development build only, "Export recording" downloads the play as a golden-vector JSON file; a release build has no export.

The server can refuse to score a play. The player then sees "This play was not scored" with the reason (the recording was damaged, the typing was faster than a person can type, or the song advanced faster than real time). A refused play still counts as one of the day's plays and appears in History as "Not counted". A result that was already saved shows "This result was already saved. You can see it in History."

### When the video cannot play

The game screen shows one reason and "No play was recorded": invalid video id, video not found or private, video not embeddable, playback error, or "the player could not be loaded" when the official player is not ready 10 seconds after the screen opens (no network, or blocked).

## History

The History screen shows the lifetime total and the plays, newest first, 20 per page with "Load more". Each entry shows the song, date, score, rank, accuracy and the options used. Plays can be finished (scored), "Not counted" (refused, with the reason), "Abandoned" (a new play was started before this one finished) or "Expired" (never finished before its deadline). A play still open is not listed, so a page may hold fewer than 20 entries and "Load more" still leads to the rest. History is kept until the account is deleted.

## Vouchers

Pro and Max are given by voucher; there is no payment. The owner issues a voucher code with a local command and gives it to the player. On the Account screen the player enters the code and presses "Redeem code".

- A code has 16 characters in four groups of four; case, spaces and hyphens are ignored.
- Redeeming a code of the same plan adds its days to the plan. A code of a different plan asks for confirmation first ("Switch to <plan>?"): the new plan starts now and the days left of the old plan are lost.
- A code can be redeemed once and before its redemption deadline (30 days from issue by default). An unknown, expired or already used code gets the same message, "This code is not valid".
- After 5 wrong codes in a day the player cannot try again until the next day (00:00 UTC).
- **A voucher stays used for good.** Deleting the account that redeemed a voucher does not free the code: the code cannot be redeemed again by anyone (fixed in pull request 15).

## Account and deletion

The Account screen shows the plan, allowances, voucher entry, "Sign out" and "Delete account".

- **Delete account** asks the player to type the word DELETE (ELIMINAR in Spanish). It removes the plan, the whole history and the lifetime total, the sign-in itself, and cannot be undone.
- The server signs the player out everywhere, blocks the account, deletes the data, detaches the vouchers and deletes the sign-in last. Every step can be repeated, so a failed deletion finishes on "Try again".
- If a deletion does not finish, the app says "Your account was not fully deleted. Try again to finish." The player should stay in the dialog and try again. If the dialog is closed, the account is blocked for up to one hour (see "Known limits" in [technical.md](technical.md)): signing in then shows "Your account is being deleted. Try again later."
- After a deletion the player returns to the sign-in screen with "Your account was deleted."

## Messages

The server answers every error with a stable code and a short generic English message; the app maps the code to a localized message and never shows upstream text. The messages a player can meet:

| Situation | What the player sees |
|---|---|
| Not a YouTube link | "This is not a YouTube video link. Paste a link like https://youtu.be/..." |
| Video missing or private | "This video does not exist or is private." |
| Video cannot be embedded | "The owner of this video does not allow playing it on other sites." |
| Video longer than 5 minutes | "This video is longer than 5 minutes. Typeoke plays songs of up to 5 minutes." |
| No synced lyrics | "No time-synced lyrics were found for this song, so it cannot be played." |
| Not a song | "This video does not look like a song." |
| Song not identified | "This song could not be identified. Try again later." |
| Language not supported | "This song is not in English or Spanish, or its lyrics use letters Typeoke does not support." |
| New-song limit reached | "You checked 10 new songs today, the daily limit. Songs you already played still work." with the time of the next reset |
| Daily plays used | "You used all <n> plays of your <plan> plan today. You can play again at <time>." |
| A service is down | "A service Typeoke needs is not answering right now. Try again in a few minutes. This did not use one of your new songs." |
| Plan could not be checked | "Your plan could not be checked right now. Try again in a few minutes." |
| Song needs a new check | "This song needs to be checked again. Go back to Play and paste the link again." |
| Too many requests | "Too many requests in a short time. Wait a moment and try again." |
| Sign-in service unreachable | "Could not reach the sign-in service. Check your connection and try again." |
| Server unreachable | "Could not reach the server. Check your connection and try again." |
| Server error | "Something went wrong on the server. Try again in a few minutes." |
| Sign-in expired | "Your sign-in expired. Sign in again." |
| Wrong email or password | "Email or password is incorrect." |
| Too many sign-in attempts | "Too many attempts. Wait a few minutes and try again." |
| Voucher not valid | "This code is not valid. Check it and try again." |
| Too many wrong codes | "Too many wrong codes today. You can try again at <time>." |
| Deletion not finished | "Your account was not fully deleted. Try again to finish." |
| Account being deleted | "Your account is being deleted. Try again later." |
| Build without server settings | "This build is not configured": a release build made without the API address, client id and region |

## Languages

The interface is available in English and Spanish and switches without a reload (Spanish documentation is planned and does not exist yet). The songs have their own language (`en` or `es`). Comparison of typed words follows the two options: accents and case are ignored by default; punctuation is always ignored.

## Accessibility

- Every state is carried by more than color: the six tier chips have a fixed color, an icon and the tier name; the current word is boxed, bold and has a caret; a locked word has a dashed outline and a lock icon; a miss is struck through.
- Light and dark themes follow the device; text and non-text contrast pairs were checked against 4.5:1 and 3:1.
- Everything is reachable by keyboard; a notice tells the player when the typing area lost the keyboard and how to get it back. The "Back to songs", "Start" and "Resume" controls are keyboard reachable.
- "Reduce motion" (or the system setting) turns the tier popup, lyric scroll and page transition into instant changes.
- Text size up to 200 % and browser zoom are supported: the side panel and lyrics grow and the page scrolls; the player keeps its size. The player is 640 x 360 CSS pixels with the side panel beside it from about 1130 px of page width; in a narrower window the panel moves below the player, which shrinks with the window down to 480 x 270, and below that the page scrolls horizontally.
- When the window is smaller than 1280 x 720 CSS pixels, or the main pointer is touch, a notice says the game works best on a computer with a physical keyboard. "Continue anyway" hides it until the page is reloaded.

## Limits of this version

- Desktop browser with a physical keyboard only; no mobile app. Verified in Chrome; Firefox was not run (see [stack-performance-review-001.md](stack-performance-review-001.md)).
- Invited players only; no self sign-up, no payment, no leaderboards and no sharing. The owner creates accounts and issues vouchers.
- Songs up to 5 minutes, English or Spanish, with time-synced lyrics from one lyrics service. The server does not send lyric text to a player who has not started a play with it.
- The backend is not deployed yet: until the first deployment the app only runs against the simulated server of development builds. Game settings are not stored; a reload returns to English and the default options.
- The two practice songs (development builds only) use synthetic lyrics written for the project and a public embeddable video; their timings do not follow what is sung in that video.
- The game never downloads, stores or re-streams YouTube audio or video; it only embeds the official player ([ADR 0002](adr/0002-no-youtube-audio-or-video-handling.md), [ADR 0004](adr/0004-youtube-player-policy-compliance.md)).
- Song lyrics are copyrighted; a legal review is recommended before any public launch.
