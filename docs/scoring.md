# Typeoke scoring rule book

This document is the single definition of how a Typeoke play is judged and scored. Two programs implement it: the Python module `src/backend/typeoke_core/scoring.py` (authoritative, recomputes a play from its event log) and the Dart module `src/frontend/lib/scoring/` (live score in the browser). A set of golden vectors in `testdata/scoring/` proves that both give the same result (ADR 0006). If a sentence here can be read in two ways, that is a defect of this document and it is fixed here, never in one implementation only.

The unit of play is the **line**: the player types a whole line at their own pace and the line is judged once, by its accuracy and by being sent in time.

A change to any rule or constant is made in one pull request that updates this document, the golden vectors and both implementations.

## 1. Conventions

1. **Integers only.** Every value used by the rules is an integer: times in milliseconds (`ms`), percentages as integers (`80` means 0.80), ratios as a numerator and a denominator, accuracy and hit rate in basis points (`bp`, 10000 bp = 100 %). No floating point number appears in any rule, and an implementation must not use one for scoring.
2. **Rounding.** `round_half_up(n / d)`, for integers `n >= 0` and `d > 0`, is `floor((2n + d) / (2d))` computed with integer division: a fraction exactly halfway between two integers goes to the larger one (`2.5` gives `3`, `62.5` gives `63`). Every rounded quantity in this document is non-negative; no rule rounds a negative value. If a later rule needs one, it must state its rounding explicitly (half toward positive infinity, that is `floor(x + 1/2)`, would be the natural choice) and this convention must be extended in the same change. Every rounding in the rules is named where it occurs; a quantity that is not said to be rounded is exact.
3. **Boundaries.** Every comparison states `<`, `<=`, `>` or `>=` explicitly. When a value lies exactly on a limit, it belongs to the better outcome for the player: a line sent exactly when the next one starts is ON_TIME, one sent exactly at its closing time is LATE, an accuracy of exactly 60 % is accepted, an accuracy of exactly 80 % meets the combo threshold, a combo of exactly 4 reaches the next step.
4. **Characters.** The length of a text is the number of Unicode code points (not UTF-16 code units, not grapheme clusters). Dart implementations must iterate code points (runes), never `String.length`. This includes the edit distance of section 4. Indexes are 0-based.
5. **JSON numbers.** Validity is defined on the *decoded value* that the scoring receives, not on how the JSON text was written (decision D22). Every number in the formats below must be an integer in the range 0 to 9007199254740991 (2^53 - 1), unless a field is stated to allow another range; any other decoded value is malformed. In Python a value is an integer when `type(x) is int` (so `True` and `False` are not integers, and `float` values such as `1.5` or `1.0` are malformed). In Dart, where the vectors run on the Dart VM, a value is an integer when `x is int`. On Flutter web, JSON numbers are JavaScript doubles, so a whole double such as `1.0` decodes as an integer and is accepted there, whereas Python and the Dart VM reject it; this difference is accepted by the owner (2026-11-30) because the client writes its own events and results as integers only and the authoritative check is in Python, and the tests that depend on it are skipped on web. The decoded form of `-0` is the integer 0 in Python and is accepted as 0; a golden vector never contains `-0`, a fraction or an exponent. The range is the one that Dart on the web (where integers are double precision numbers) can represent exactly. The live engine never parses JSON: it receives integers from the game, so the web decoding limits do not apply to it. A JSON file that holds `NaN`, `Infinity`, `-Infinity` or an object with a duplicate key is not valid JSON for this project: in vectors it is a test-file error (the vector fails the schema check, it is never a scoring rejection). The canonical decoder of the Python side is `json.loads` with `parse_constant` set to a function that raises and `object_pairs_hook` set to a function that raises on a duplicate key; the Dart decoder must reject the same inputs. The server answers a submitted play body that is not readable JSON (syntax error, `NaN`, `Infinity`, duplicate key) with `VALIDATION_ERROR` (HTTP 400) before any scoring, and records nothing (owner decision I1, 2026-12-06); `MALFORMED_EVENT_LOG` is for a body that is readable JSON whose event log breaks section 15.2 (not an array, an event that is not an object, wrong field types, text too long).
6. **Magnitudes.** With a valid configuration (section 2), the formulas below stay below 2^53 for expected lines of at most 10000 code points after normalization (under the longest form, the one with the accent option off) and typed texts of at most `max_typed_chars` (at most 1000) code points before normalization, which are at most 4000 code points after NFD (the longest canonical decomposition of one code point has 4). A timeline with a line longer than that is invalid (section 16), and so is a replay of it (`start_replay` and the Dart engine reject it as a caller error). A line is worth at most `100 x 10000 x 100 x 1000 / 10^4 = 10^7` points and its bonus at most `line_bonus <= 1000000`; for a timeline of at most `10^6` playable lines the score is below `10^6 x (10^7 + 10^6) = 1.1 x 10^13`, and the `score x 100` of the rank (section 14.4) below `1.1 x 10^15`, under 2^53 (about `9 x 10^15`); `rank_pct x max_base_score` is at most `1000 x 10^6 x 10^6 = 10^15`. The only exact sum that can exceed that range is the one of section 14.3, which therefore uses arbitrary precision integers (Python `int`, Dart `BigInt`).
7. **Unicode version.** All Unicode properties used below (decomposition, combining class, general category, lowercase mapping) are those of **Unicode 16.0.0**. The Python test suite asserts `unicodedata.unidata_version == "16.0.0"`; moving to another Unicode version is a rule change (same pull request: this document, the Dart tables, the vectors). Vectors and every Unicode-dependent generated file (the Dart tables of section 3.3) are generated only with the project's `uv` Python 3.14, which has Unicode 16.0.0, never with the system `python3` of WSL (3.10, Unicode 13.0.0), which gives different results.
8. **Determinism.** The scoring uses no clock, no randomness, no locale, no input and no output. The same timeline, play settings, event log and configuration always give the same result, in either language.
9. **Lines.** A *line* is an element of `timeline.lines` (section 16); its **line index** is its 0-based position among all lines, including those with nothing to type. A line is **playable** when its song-normalized text (section 3.2, whatever the play settings are) is not empty. Only playable lines are ever current, can be sent, give points or count in a total. The **next playable line** of a playable line is the first playable line after it in line order; lines that are not playable are skipped. Two playable lines may have the same start time.
10. **Song time.** Every time in the timeline, in the event log and in these rules is song time: the position in the video (the *playhead*), whatever the playback speed. No rule converts it to real time.

## 2. Constants

All constants live in one configuration object. The key of each one is stable, in `snake_case`, and is the key used in `testdata/scoring/config.json`, in `ScoringConfig` (Python) and in the Dart configuration. `config.json` is a flat JSON object with exactly these keys and these values, no others; every value is an integer except `default_accent_insensitive` and `default_case_insensitive`, which are booleans.

| Key | Value | Unit | Meaning |
|---|---|---|---|
| `lead_in_ms` | 1500 | ms | A line accepts to be sent from `line start - lead_in_ms` (inclusive) |
| `late_margin_ms` | 3000 | ms | Extra time after the ON_TIME limit; the line closes then |
| `min_accuracy_pct` | 60 | % | A line with accuracy below this is a MISS |
| `timing_on_time_pct` | 100 | % | Timing multiplier of ON_TIME |
| `timing_late_pct` | 80 | % | Timing multiplier of LATE |
| `base_points_per_char` | 10 | points | Base points per character of the expected line |
| `combo_base_pct` | 100 | % | Combo multiplier with no step reached |
| `combo_step_lines` | 4 | lines | Combo length that adds one step |
| `combo_step_pct` | 25 | % | Multiplier added per step |
| `combo_cap_pct` | 200 | % | Largest combo multiplier |
| `combo_accuracy_pct` | 80 | % | Accuracy needed to extend the combo |
| `line_bonus` | 50 | points | Bonus of a line ON_TIME with accuracy 1, never multiplied |
| `default_accent_insensitive` | true | flag | Initial state of the "ignore accents" toggle of the game screen; never read by the scoring |
| `default_case_insensitive` | true | flag | Initial state of the "ignore letter case" toggle of the game screen; never read by the scoring |
| `rank_s_pct` | 90 | % | Rank S from this percentage of the maximum base score |
| `rank_a_pct` | 75 | % | Rank A from this percentage |
| `rank_b_pct` | 55 | % | Rank B from this percentage |
| `rank_c_pct` | 35 | % | Rank C from this percentage (below it: D) |
| `expected_time_pct` | 90 | % | Share of the line window used by the expected-time rule (section 6) |
| `max_line_window_ms` | 6000 | ms | Longest line window of the timeline (section 6); it does not limit the time to type a line |
| `last_line_window_ms` | 5000 | ms | Window of the last line of the timeline (section 6), and ON_TIME window of the last playable line (section 7) |
| `max_typed_chars` | 300 | characters | Longest typed text of a line event |

Validity of a configuration: `timing_on_time_pct` and `timing_late_pct` are between 0 and 100; every other number is at least 0; `base_points_per_char >= 1` (so the maximum base score is above 0 whenever the song has a playable line, section 14.4); `combo_step_lines >= 1`; the rank percentages strictly decrease from S to C. Upper bounds, so that the magnitudes of section 1.6 hold: `base_points_per_char <= 100`; `line_bonus <= 1000000`; every other percentage (the combo, rank, accuracy and expected-time ones) `<= 1000`; every value in `ms` `<= 3600000`; `combo_step_lines <= 1000000`; `1 <= max_typed_chars <= 1000`. A configuration that is not valid is a programming error, not a rejection reason (decision D20).

The options chosen by the player for each play are not constants: they travel with the play as the *play settings* (section 15.6). The scoring takes them only from there and never reads `default_accent_insensitive` or `default_case_insensitive`, which only give the game screen the initial state of its two toggles (so changing a default never changes a score).

## 3. Text handling

### 3.1 Whitespace and words

*Whitespace* is exactly these code points: U+0009 to U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029, U+202F, U+205F and U+3000 (the general categories Zs, Zl and Zp plus the control characters U+0009 to U+000D and U+0085). An implementation must not use the whitespace definition of its standard library, which differs.

A line text is split into words by cutting at every run of whitespace: a word is a maximal run of non-whitespace code points; leading, trailing and repeated whitespace produce no empty word. A text with no non-whitespace code point has no words (an *empty line*, allowed).

### 3.2 Normalization

`normalize(text, settings)` takes the play settings of section 15.6 (`accent_insensitive` and `case_insensitive`) and gives the *comparison normalization*. Steps, in this order, on the sequence of code points:

1. **Decompose**: canonical decomposition into Unicode Normalization Form D (NFD, Unicode Standard Annex #15, including canonical ordering of combining marks and the algorithmic decomposition of Hangul syllables). NFD is applied whatever the options are (decision D2).
2. **Remove marks** (only when `accent_insensitive` is true): delete every code point whose general category is Mn (nonspacing mark). Marks of other categories (Mc, Me) are kept. With the option off the marks stay and count as code points.
3. **Lowercase** (only when `case_insensitive` is true): replace each code point, one at a time and with no context, by its *simple lowercase mapping* (field 13 of `UnicodeData.txt`; a code point without a mapping is unchanged). In Python this is `c.lower()` applied to a single code point, with the single exception U+0130, whose simple mapping is U+0069 (Python's `lower()` would give two code points); after step 1 no U+0130 is left in the text (NFD turns it into `I` + U+0307), so the exception matters only for a lowercase table built on its own, such as the Dart one. Never call `lower()` on the whole string: it applies the final-sigma context rule (`ΟΔΟΣ` would give `οδος`; code point by code point gives `οδοσ`). This is lowercasing, not case folding (`str.casefold` is not used, because Dart has no equivalent). With the option off this step is skipped entirely and nothing else replaces it: the exact case of the lyric is required everywhere, including the first letter of each lyric line (decision D1 then does not apply).
4. **Remove ignorable characters** (always): delete every code point whose general category is P* (Pc, Pd, Ps, Pe, Pi, Pf, Po), S* (Sm, Sc, Sk, So), Z* (Zs, Zl, Zp), Cc or Cf. Everything else is kept: letters, numbers (N*), marks that were not removed, private use and unassigned code points. Punctuation is ignored whatever the options are.

The same comparison normalization, with the same settings, applies to the whole text of the expected line and to the typed text. Whitespace is removed by step 4, so each is compared as one string.

The *song normalization* is `normalize(text, {accent_insensitive: true, case_insensitive: true})`, always, whatever the play settings are. It decides which lines are playable (1.9), the expected time of each timeline word and its character counts (section 6), the base length `Lexp` of the points formula (section 8) and the maximum base score (section 14.2), so these values belong to the song and never change with the player's options. The comparison normalization is used only for the play pair of the accuracy (section 4), including its length `L`; the final accuracy is the lower of that pair and the song pair.

A property of the two normalizations, checked over every code point of Unicode 16.0.0: lowercasing never changes whether a code point is kept by step 4 and never changes the number of code points, so the case option never changes a length; and a code point kept by the song normalization is also kept by every comparison normalization (the accent option off only keeps more code points). Hence a playable line has `len(e) >= 1` under any settings.

Consequences and known limits, all intended:

- With both options on (the default), `canción`, `Canción,` and `CANCION` normalize to `cancion`. `ñ` becomes `n` (NFD gives `n` + U+0303 and the mark is removed).
- With the accent option off, the NFD form is kept: `canción` normalizes to `canción` of 8 code points (`o` + U+0301 counts as two), `cancion` has 7, so they differ by one edit; `ñ` counts as two code points. This is the stated choice for 6.2.
- With the case option off, `Hello` and `hello` differ by one edit; `Hello,` and `Hello` are equal (punctuation is still removed); the accent option still acts independently (`Canción` and `cancion` differ by one edit with accents ignored and case respected).
- **German ß** (case option on): its lowercase is itself, so `ß` is not folded to `ss`: `Straße` and `STRASSE` differ by two edits. `ẞ` (U+1E9E) lowercases to `ß`, so `STRAẞE` matches `Straße`. A full case folding would equate them; it is not used because Dart cannot reproduce it without a large table of special cases.
- **Turkish** (case option on): no locale rule applies. `İ` (U+0130) is decomposed by NFD to `I` + U+0307 before lowercasing: with the accent option on the mark is removed and the result is `i`; with the accent option off the result is `i` + U+0307 (two code points, one edit from `i`). The dotless `ı` (U+0131) stays `ı` and does not match `i`; `I` becomes `i`.
- **Greek sigma** (case option on): `Σ` becomes `σ`; the final form `ς` is a different letter and does not match `σ`.
- **Apostrophes and quotes** (`'`, U+2019, `"`) are P* and removed: `Don’t` becomes `dont`. Emoji and symbols are S* and removed: a line made only of them is not playable.
- Only the two play settings change the output of the comparison normalization; no other option exists, and the song normalization has no input but the text.

### 3.3 Table for Dart

Dart has no Unicode normalization, no general category lookup and no lowercase mapping that is fixed to a Unicode version, and the rules need no third-party package. The Dart implementation therefore uses **generated tables** (produced only with the `uv` Python 3.14, Unicode 16.0.0, never with the WSL system `python3`, section 1.7), produced by a script from the Python `unicodedata` module running with Unicode 16.0.0 (or directly from the Unicode Character Database 16.0.0 files), committed with the Dart sources: (a) the canonical decomposition mapping, applied recursively, plus the canonical combining class, plus the Hangul algorithm; (b) the code point ranges of general category Mn; (c) the ranges of categories P*, S*, Z*, Cc and Cf; (d) the simple lowercase mapping. The runtime `RegExp` Unicode classes, `toLowerCase` and `normalize`-like functions of Dart must not be used for these rules, because their Unicode version is not under the project's control.

### 3.4 Examples

In the table, "accent" and "case" are the two play settings (on = the option ignores the difference); unless said, the row uses the comparison normalization of those settings, and "song" means the song normalization (both on).

| Input | Accent | Case | Steps | Normalized |
|---|---|---|---|---|
| `Canción,` | on | on (also the song normalization) | NFD: `Cancio` U+0301 `n,`; remove U+0301; lowercase; remove `,` | `cancion` (7) |
| `Canción,` | off | on | NFD kept: `Cancio` U+0301 `n,`; lowercase; remove `,` | `cancio` U+0301 `n` (8) |
| `Canción,` | on | off | NFD; remove U+0301; lowercase skipped; remove `,` | `Cancion` (7) |
| `Canción,` | off | off | NFD kept; lowercase skipped; remove `,` | `Cancio` U+0301 `n` (8) |
| `Canción,` | off | off, song normalization | the song normalization ignores the settings | `cancion` (7) |
| `Ñandú!` | on | on | NFD: `N` U+0303 `andu` U+0301 `!`; marks removed; lowercase; `!` removed | `nandu` (5) |
| `Don’t` | on | on | U+2019 is Pf, removed | `dont` (4) |
| `İstanbul` | on | on | NFD: `I` U+0307 `stanbul`; mark removed; lowercase | `istanbul` (8) |
| `İstanbul` | off | on | NFD: `I` U+0307 `stanbul`; marks kept; lowercase | `i` U+0307 `stanbul` (9) |
| `STRAẞE` | on | on | lowercase of U+1E9E is `ß` | `straße` (6) |
| `—` (em dash) | any | any | U+2014 is Pd, removed under every setting | empty: nothing to type |
| `Hello,` | on | on | `,` removed | `hello` (5) |
| `Hello,` | on | off | `,` removed, lowercase skipped | `Hello` (5) |

## 4. Line accuracy

For an expected line (the whole `text` of the line) and a typed text (the whole text of the event), two *candidate pairs* are computed and the lower one is the accuracy. For a normalization `N` (a function of the text), let `e = N(expected)` and `t = N(typed)`. Step 4 of section 3.2 removes spaces and punctuation, so both texts are compared as one string each: word boundaries do not exist for the accuracy.

- `d` is the Levenshtein distance between `e` and `t` over code points: the least number of single-code-point insertions, deletions and substitutions, each of cost 1 (no transposition: swapping two neighbors costs 2). Any algorithm that gives this exact number may be used.
- `L = max(len(e), len(t))`. Since `e` is not empty for a playable line, `L >= 1`. The candidate is the pair `(L - d, L)`, **not reduced**. Because `d <= L`, its ratio is between 0 and 1.
- The **play pair** `(a_p, L_p)` is the candidate under the comparison normalization of the play settings `s` (`N = normalize(., s)`, section 3.2). The **song pair** `(a_o, L_o)` is the candidate under the song normalization (both options on).
- The **accuracy** is the lower of the two ratios, compared exactly by cross-multiplication of integers: the play pair is selected when `a_p x L_o < a_o x L_p` (strictly lower); in every other case (equal ratios, or the song pair lower) the **song pair is selected**, so that equal ratios with different denominators always report the song pair, in both implementations. The selected pair `(L - d, L)` (written `(a, L)` with `a = L - d`) is the accuracy of the line result and the one used by sections 8, 9, 10 and 14. With both options on the two pairs are the same pair.
- The base length `Lexp` of the points (section 8) is not the `L` of the selected pair: it is the length of the expected line under the song normalization.
- The accuracy meets a percentage `p` when `a x 100 >= p x L` for the selected pair (so exactly `p` percent meets it). The accuracy is **1** (perfect) when `a = L`.
- **Property:** for the same expected line and typed text, the accuracy under any play settings is never greater than the accuracy under both options on, "greater" meaning the ratio compared by cross-multiplication, not the numerator or the pair, because it is the lower of the play ratio and the song ratio, and the latter is the both-on ratio. The runners check it (section 17).
- A typed text that normalizes to empty (for example `!!!`) is not an empty event: it gives `d = len(e)`, `L = len(e)` and the ratio 0 for each candidate; the ratios are equal, so the song pair `0 / L_o` is selected.
- The expired lines (sections 11, 12 and 13 step 4) have the accuracy `(0, 1)`.

Examples with whole lines (both options on unless said):

- `Hello, bright moon` expected: `e = hellobrightmoon` (15). Typed `hello bright moon`, `hellobrightmoon` or `HELLO, BRIGHT MOON!`: 15/15.
- Typed `hello brigth moon`: two substitutions, `d = 2`: 13/15.
- A forgotten word costs only its own letters. Typed `hello moon`: `t = hellomoon` (9), `d = 6` (the six letters of `bright`), `L = 15`: 9/15, exactly 60 %, accepted.
- `Canción, sí` expected, `cancion si` typed, accent option off: play pair `e` has 11 code points (`canción` 8 and `sí` 3 in NFD), `t = cancionsi` (9), `d = 2`, 9/11; song pair 9/9; the play pair is lower: **9/11**.

Examples with one-word lines:

- `canción` expected, `cancion` typed: `e = t = cancion`, `d = 0`, `L = 7`: 7/7.
- `canción` / `cansion`: `d = 1`: 6/7.
- Accent option off, `canción` / `cancion`: play pair 7/8 (`e` has 8 code points), song pair 7/7. `7 x 7 = 49 < 7 x 8 = 56`: **7/8**.
- Case option off, `Hello` / `hello`: play pair 4/5, song pair 5/5: **4/5**, and `400 >= 80 x 5 = 400`: exactly 80 %, meets the combo threshold.
- Accent option on, case option off, `Canción` / `cancion`: play pair 6/7, song pair 7/7: **6/7**.
- Both options off, `Canción` / `cancion`: play pair `e = Cancio` U+0301 `n` (8), `t = cancion` (7), `d = 2`, 6/8; song pair 7/7: **6/8** (75 %: accepted, below 80 %).
- Accent option off, `áéíb` expected, `áéíc` typed: play pair 6/7, song pair 3/4 (`aeib` and `aeic`). `6 x 4 = 24 > 3 x 7 = 21`: the play ratio is higher, so the **song pair 3/4 is selected**.
- Tie rule: a play pair 6/8 and a song pair 3/4 are equal ratios (`6 x 4 = 24 = 3 x 8`): selected 3/4.
- `hello` / `helxx`: 3/5, exactly 60 %, accepted. `hello` / `hexxx`: 2/5, MISS.
- `abcdefg` / `abcdxxx`: `d = 3`, 4/7: `400 < 420`, just below 60 %, MISS.
- `no` / `nonsense`: `d = 6`, `L = 8`: 2/8 (never negative however long the typed text is).
- `hello` / `helloo`: `d = 1`, `L = 6`: 5/6 (the denominator is the longer length).

## 5. Typing model

### 5.1 Current line

1. Lines are judged in line order. The **current line** is the first playable line without a result. There is no other cursor, and a line event can never be applied to another line.
2. A line that is not playable is skipped: it is never current, gets no result, gives no points and counts in no total. It still has a line index.
3. **Lead-in:** the current line is *open* at playhead `t` when `t >= start_ms - lead_in_ms` (of that line). The limit is inclusive: at exactly `start_ms - 1500` the line is open. Before that it is *locked* and no line event is accepted for it (section 15.4).
4. When a line event is applied, the line gets a result (sections 4, 7, 8), the combo is updated (section 9) and the current line becomes the next playable line.
5. No points are given for time passing: the score changes only when a line event is applied.

Examples: line start 10000, open from playhead 8500: an event at `t = 8500` is accepted, at `t = 8499` it is rejected.

### 5.2 What the game records

These rules belong to the game screen. The replay cannot check them, but the live engine and the replay give the same result only when the game follows rules 4, 7 and 8 and section 11.

1. The player may type the current line whether it is open or locked. The text typed and not yet sent is the *unsent text*.
2. While the unsent text is empty, a typed code point whose song normalization is empty (a space, punctuation, a symbol) is ignored. When the unsent text already holds `max_typed_chars` code points, further characters are ignored.
3. **Automatic send:** when the current line is open and `normalize(unsent text, settings)` equals `normalize(line text, settings)` (the same as accuracy 1), the game sends the line, without a key, with `t` = the current playhead. A text that becomes correct while the line is locked is sent at the first playhead at which the line is open. Until then further typed characters are ignored, so typing on does not spoil a correct line; Backspace still works.
4. **Closing time:** when the playhead reaches or passes the closing time (section 7) of the current line and the unsent text is not empty, the game sends it with `t` = **exactly the closing time**, and it does so **before** giving the engine a playhead greater than the closing time. When the unsent text is empty, no event is recorded and the line expires.
5. **Enter:** with a non-empty unsent text and an open line, the game sends it as it is, with `t` = the current playhead. With an empty unsent text, or while the line is locked, Enter records nothing and the text stays (a new Enter is needed once the line opens).
6. **Pause:** the unsent text stays and nothing is sent.
7. **Jump (seek):** the unsent text is discarded, and the seek event is recorded before the engine is given any playhead of the destination (section 11).
8. **End of the video:** a non-empty unsent text is sent with `t` = the current playhead if the current line is open (past the closing time, rule 4 applies instead); if it is locked, the text is discarded.
9. After a line is sent or expires, the typing area is empty and belongs to the next playable line.

## 6. Expected time per word

This rule is implemented in Python only (`timeline.py`); Dart only reads timelines that already carry the times. It builds the timeline from the lines of a song, each with a start time `start_ms` and a text. It belongs to the timeline format: **the judging of a play ignores `end_ms` and the word times** (section 16). In this section a word is *scorable* when its song-normalized text is not empty.

### 6.1 Line end (A11)

For line `i` of `n` lines (starts in non-decreasing order, otherwise the input is invalid):

- if `i < n - 1`: `end = min(start[i + 1], start[i] + max_line_window_ms)`, that is the start of the next line, but the line never lasts more than 6000 ms (a longer wait is an instrumental gap);
- if `i = n - 1` (last line): `end = start + last_line_window_ms` (5000 ms).

Empty lines have a start and an end by the same rule and no words. The duration of the video is not used by the rule.

### 6.2 Expected time (brief 8.2 formula)

For a scorable word `w` of a line:

```
expected_ms(w) = start + (chars_through(w) / total_chars) x (end - start) x 0.9
```

written out with integers, with `W = end - start` and `p = expected_time_pct = 90`:

```
expected_ms(w) = start + round_half_up( chars_through(w) x W x p / (total_chars x 100) )
```

- `chars_through(w)` is the sum of the lengths (code points) of the **song-normalized** texts (section 3.2) of the scorable words of the line from the first one up to and including `w`; `total_chars` is the same sum over all scorable words of the line. Spaces, punctuation and removed marks are not counted. The play settings never change these lengths or the times (6.11): one timeline serves every play of the song.
- A word whose song-normalized text is empty gets no expected time (`null`), even if a source supplies a time for it; it is not counted in either sum.
- The rounding is done once, on the offset from `start`, to integer milliseconds, half up (section 1). `start` is an integer, so rounding the offset or the sum gives the same value.
- **Word times supplied by a source take precedence**: when a source provides a time for a word, that integer is used as is and the rule is not applied to that word; the other words of the line still use the rule, with the same `chars_through` and `total_chars` (supplied words are counted in both sums). Where a time came from is not recorded.
- Precondition of every timeline (computed or supplied): the `expected_ms` of the scorable words, taken in word order, never decrease. The rule above guarantees it.

### 6.3 Examples

Lines of the running example (the text is synthetic):

| Line | Start | Next start | End | Window `W` |
|---|---|---|---|---|
| 0 `Hello, bright moon` | 10000 | 20000 | `min(20000, 10000 + 6000) = 16000` (gap capped) | 6000 |
| 1 `Sky up` | 20000 | 24025 | `min(24025, 26000) = 24025` | 4025 |
| 2 `La la la` (last) | 24025 | none | `24025 + 5000 = 29025` | 5000 |

Line 0: normalized words `hello` (5), `bright` (6), `moon` (4), `total_chars = 15`.

- `hello`: through 5: `5 x 6000 x 90 = 2700000`, `15 x 100 = 1500`, `2700000 / 1500 = 1800` exactly: `10000 + 1800 = 11800`.
- `bright`: through 11: `11 x 6000 x 90 = 5940000`, `/ 1500 = 3960`: `13960`.
- `moon`: through 15: `15 x 6000 x 90 = 8100000`, `/ 1500 = 5400`: `15400`.

Line 1: `sky` (3), `up` (2), `total_chars = 5`, `W = 4025`. Both offsets end in a half:

- `sky`: `3 x 4025 x 90 = 1086750`, `5 x 100 = 500`, `1086750 / 500 = 2173.5`, half up `2174`: `22174`.
- `up`: `5 x 4025 x 90 = 1811250`, `/ 500 = 3622.5`, half up `3623`: `23623`.

Line 2: `la` (2) three times, `total_chars = 6`, `W = 5000`: `2 x 5000 x 90 / 600 = 1500` gives `25525`; `4 x 5000 x 90 / 600 = 3000` gives `27025`; `6 x 5000 x 90 / 600 = 4500` gives `28525`.

A line `Oh — yes`: the word `—` normalizes to empty, so it gets `null`, `total_chars` counts only `oh` (2) and `yes` (3).

A line with accents, start 30000, next start 34000 (`W = 4000`): `Canción` (song-normalized `cancion`, 7) and `sí` (`si`, 2), `total_chars = 9`. `Canción`: `7 x 4000 x 90 = 2520000`, `9 x 100 = 900`, `2520000 / 900 = 2800` exactly: `32800`. `sí`: `9 x 4000 x 90 / 900 = 3600`: `33600`. These times are the same whatever the play settings are; with the accent option off a comparison would count 8 and 3 code points (`canción`, `sí` with their marks), but the times do not use that count.

## 7. Line limits and timing

Each playable line has three limits, all in song time and all **inclusive**, computed from line starts only (`end_ms` and the word times are not used):

| Limit | Value |
|---|---|
| Opens at | `start_ms - lead_in_ms` |
| ON_TIME limit, not the last playable line | `start_ms` of the next playable line |
| ON_TIME limit, last playable line | `start_ms + last_line_window_ms` |
| Closing time (every playable line) | `ON_TIME limit + late_margin_ms` |

A line event applied to the current line at playhead `t` has the timing:

| Condition | Timing | Timing multiplier |
|---|---|---|
| `t <= ON_TIME limit` | `ON_TIME` | `timing_on_time_pct` (100) |
| `ON_TIME limit < t <= closing time` | `LATE` | `timing_late_pct` (80) |
| `t > closing time` | the line has expired before the event (section 11) | none |

The third timing, `MISS`, is the result of a line with accuracy below `min_accuracy_pct` (whenever it was sent) and of a line that expired. There is no other limit: a line followed by a long instrumental gap stays ON_TIME until the next playable line starts. The closing times never decrease along the song.

Examples (running timeline of section 6.3: line 0 starts at 10000, line 1 at 20000, line 2 at 24025):

| Line | Opens | ON_TIME up to | Closes (LATE up to) |
|---|---|---|---|
| 0 | 8500 | 20000 | 23000 |
| 1 | 18500 | 24025 | 27025 |
| 2 (last) | 22525 | 29025 | 32025 |

Line 0 sent at 20000 is ON_TIME, at 20001 LATE, at 23000 LATE; at 23001 it has expired. A line whose next playable line starts at the same time is ON_TIME up to that shared start.

## 8. Line points

When a line event is applied to the current line, in this order:

1. Compute the accuracy (section 4): the selected pair `(L - d, L)`.
2. If `(L - d) x 100 < min_accuracy_pct x L` (below 60 %): the line is a **MISS** with 0 points and no bonus, and the combo resets. It keeps the selected pair as accuracy. Accuracy exactly 60 % is not below.
3. Otherwise the timing is `ON_TIME` or `LATE` (section 7) and the points are:

```
N = base_points_per_char x Lexp x (L - d) x timing_pct x combo_pct
D = L x 100 x 100
points = round_half_up(N / D) = floor((2N + D) / (2D))
```

where `Lexp = len(song_normalize(line text))` (whatever the play settings are), `L - d` and `L` come from the selected pair, `timing_pct` is the multiplier of the timing and `combo_pct` is the combo multiplier of section 9 computed with the combo count **before** this line. It is one multiplication chain and **one rounding per line, half up**. The bonus of section 10 is separate. The score of the play is the sum of the line points and the line bonuses.

Examples:

- `Hello, bright moon` (`Lexp = 15`) typed exactly, ON_TIME, combo 0 (100): `N = 10 x 15 x 15 x 100 x 100 = 22500000`, `D = 15 x 10000 = 150000`: 150 points. The same LATE: `N = 10 x 15 x 15 x 80 x 100 = 18000000`: 120 points.
- `hello brigth moon` ON_TIME, combo 0: accuracy 13/15, `N = 10 x 15 x 13 x 100 x 100 = 19500000`, `D = 150000`: 130 points.
- A longer typed text, `hello` expected, `helloo` typed, ON_TIME, combo 0: accuracy 5/6: `N = 2500000`, `D = 60000`, `(2 x 2500000 + 60000) / 120000 = 42.17`, floor 42: 42 points.
- Half rounding: `hello` typed exactly, ON_TIME, combo 4 (125): `N = 10 x 5 x 5 x 100 x 125 = 3125000`, `D = 50000`, `N / D = 62.5`: 63 points.
- `hello` typed `hellx`, LATE, combo 4 (125): `N = 10 x 5 x 4 x 80 x 125 = 2000000`, `D = 50000`: 40 points.
- Accuracy exactly 60 %: `hello` / `helxx`, ON_TIME, combo 0: `N = 10 x 5 x 3 x 100 x 100 = 1500000`: 30 points. `hello` / `hexxx` (40 %): MISS, 0 points.

Examples with the play settings, all ON_TIME with combo 0, `Lexp = 7` for `canción` and `Canción`:

- Both options on, `canción` / `cancion`: 7/7, `N = 4900000`, `D = 70000`: 70 points.
- Accent option off, `canción` / `cancion`: 7/8, `N = 4900000`, `D = 80000`, `61.25`: 61 points.
- Case option off, `Hello` / `hello`: `Lexp = 5`, 4/5: `N = 2000000`, `D = 50000`: 40 points.
- Case option off, `Canción` / `cancion`: 6/7: `N = 4200000`, `D = 70000`: 60 points.
- Both options off, `Canción` / `cancion`: 6/8: `N = 4200000`, `D = 80000`, `52.5`: 53 points, half up.
- `áéíb` / `áéíc`, accent option off: the song pair 3/4 is selected (section 4): `N = 10 x 4 x 3 x 100 x 100 = 1200000`, `D = 40000`: 30 points, the same as with both options on.

**Property.** For the same timeline and event log, a line never gets more accuracy, a line never gets more points, and the play never gets a larger score under any play settings than with both options on: the options never change `Lexp`, the playable lines, the limits or the maximum base score; the accuracy is never above the both-on accuracy; the points formula is non-decreasing in the accuracy ratio; the combo count and the bonus can only be lower or equal. The playback speed (`speed_pct`) changes nothing at all: two plays that differ only in the speed have the same points.

## 9. Combo

The combo is a count of lines, starting at 0, with the maximum `max_combo` kept for the result.

**Multiplier**, from the combo count `c`:

```
combo_pct(c) = min(combo_cap_pct, combo_base_pct + (c div combo_step_lines) x combo_step_pct)
```

`c div 4` is the integer division. The multiplier used for a line is the one of the combo **before** the line is added: the first four lines of a streak (`c = 0..3`) are at 100, the fifth (`c = 4`, the boundary belongs to the higher step) at 125.

| `c` | 0 | 3 | 4 | 7 | 8 | 12 | 15 | 16 | 19 | 20 |
|---|---|---|---|---|---|---|---|---|---|---|
| `combo_pct` | 100 | 100 | 125 | 125 | 150 | 175 | 175 | 200 | 200 | 200 |

At `c = 16`: `100 + 4 x 25 = 200`, equal to the cap; at 20: `min(200, 225) = 200`.

**Transition** (the combo changes only when a line gets its result):

| Case | Effect |
|---|---|
| The line is a MISS (accuracy below 60 %, or expired) | combo becomes 0 |
| The line is ON_TIME or LATE **and** its accuracy meets `combo_accuracy_pct` (`(L - d) x 100 >= 80 x L`) | combo increases by 1 |
| The line is ON_TIME or LATE with accuracy from 60 % up to but not including 80 % | combo unchanged |

`max_combo` is the highest value the combo reaches at any time.

## 10. Line bonus

A line gets `line_bonus` (50) points, **not multiplied by the combo**, when its timing is `ON_TIME` **and** its selected accuracy pair has ratio 1 (`a = L`). Otherwise its bonus is 0. The bonus is decided when the line gets its result and is reported apart from its points.

Examples: `hello` typed exactly ON_TIME: bonus 50. The same LATE: 0. `hellx` ON_TIME (80 %): 0.

## 11. Expiry

The current line **expires** when `playhead > closing time` (strictly greater: at exactly the closing time it is still current and can be sent). An expired line becomes a MISS with accuracy `(0, 1)`, 0 points and bonus 0, the combo becomes 0 and the next playable line becomes current.

Expiries are applied **in line order, starting from the current line**: while the current line has expired, it is resolved and the next playable line is examined; the scan stops at the first line that has not expired. Closing times never decrease, so no later line can have expired.

The live engine applies the expiries as the playhead advances (`advanceTo`). The replay applies them **before every event, at the time of that event**, and once more at the end of the play (section 13). This makes the live result and the replayed result identical.

**Precondition of that equality (decision D21).** The live result equals the replayed one only if the game keeps the playhead it gives the engine non-decreasing except through a seek, and records every event with a time that is never below the last value given to `advanceTo`. An interpolated playhead that would step back by a few milliseconds without a seek is clamped to the last value. A seek is recorded before any `advanceTo` with the destination playhead. The send at the closing time (section 5.2 rule 4) happens before any `advanceTo` beyond the closing time, so its `t` satisfies this condition.

Example (running timeline): events `[line {line 1, "sky up", t = 23001}]`. The expiries at 23001 make line 0 a MISS (`23001 > 23000`); line 1 is current and open. It is ON_TIME (`23001 <= 24025`), 5/5: 50 points and bonus 50. At `t = 23000` line 0 would still be current and this event would be rejected.

## 12. Pause, resume and seek

**Pause and resume** events carry only the playhead time. They are recorded for the plausibility checks and have **no effect** on the score, the combo, the current line or the result. Buffering is recorded as a pause followed by a resume. The replay does not require pauses and resumes to alternate: any sequence is accepted.

**Seek** event: `t` is the playhead **after** the seek (the destination) and `from` is the playhead **before** it. The game detects a seek (a jump of more than 1.5 s of song time against the expected progress) and records the event; that detection threshold is not a scoring constant. Processing a seek event:

1. apply the expiries (section 11) at time `max(from, t)`: lines that closed while the playhead moved up to `from` are resolved first, and on a forward seek the lines whose closing time the destination has passed become MISS, in line order;
2. the current line is the first playable line without a result (the one the expiries stopped at); a line past its ON_TIME limit but not past its closing time stays current and can still be sent LATE;
3. lines that already have a result **keep it** on any seek, backward included; they are never scored again;
4. the play result has `seeked = true`.

A backward seek leaves the current line where it was; it can be sent only when the new playhead has reached its lead-in (section 5.1).

Forward example (running timeline): events `[line {line 0, "Hello bright moon", t = 11800}, seek {t = 30000, from = 12000}, line {line 2, "la la la", t = 30000}]`. Line 0: ON_TIME, 150 points and bonus 50, combo 1. Seek: line 1 (closes 27025) is MISS, combo 0; line 2 (closes 32025) is current. Line 2: `30000 > 29025`, LATE, 6/6, combo 0 (100): `N = 10 x 6 x 6 x 80 x 100 = 2880000`, `D = 60000`: 48 points, no bonus.

Backward example: events `[line {line 0, "Hello bright moon", t = 11800}, seek {t = 5000, from = 22000}, line {line 1, "sky up", t = 18499}]`. The expiries at 22000 change nothing. The current line is 1, locked until `20000 - 1500 = 18500`: rejected as `INCONSISTENT_WORD_INDEX` at index 2. With `t = 18500` it is accepted: ON_TIME, 50 points and bonus 50.

## 13. Replay procedure

`score_play(timeline, settings, events, config)` returns either a play result or a rejection. The *play input* is the play settings (section 15.6) next to the event log (section 15.1), never inside it. Dart `replay` does the same, and the incremental engine of the game applies the same steps one event at a time, with the settings fixed when the play started.

0. **Validate the play settings** (section 15.6) before anything else, even before the log is looked at: a settings value that is not valid rejects the play as `MALFORMED_PLAY_SETTINGS` with `event_index` null.
1. **Validate the structure** of the whole event log (section 15.2). The first malformed event, in log order, rejects the log as `MALFORMED_EVENT_LOG` with its index.
2. State: current line = the first playable line, combo 0, `max_combo` 0, no results, `seeked` false, previous time none.
3. For each event `e` at index `i`, in log order:
   1. **Time check** (15.3): for a `line`, `pause` or `resume`, `e.t` must be `>=` the previous event's time; for a `seek`, `e.from` must be `>=` the previous event's time. Otherwise reject as `NON_MONOTONIC_TIME` at `i`. The "previous time" after an event is its `t` (for a seek, the destination).
   2. **Expiries**: apply section 11 at `e.t` (for a seek at `max(e.from, e.t)`).
   3. **Apply the event**:
      - `line`: if there is no current line, or `e.line` is not the current line, or the current line is locked (`e.t < start_ms - lead_in_ms`): reject as `INCONSISTENT_WORD_INDEX` at `i`. Otherwise apply it (sections 8, 9, 10).
      - `pause`, `resume`: nothing.
      - `seek`: set `seeked` true (expiries were already applied in the previous step).
4. **End of the log**: every playable line that still has no result becomes a MISS with accuracy `(0, 1)`, 0 points and bonus 0, in line order, with the combo effect of section 11. No time is needed.
5. Compute the result (section 14), which includes the play settings used.

Equal timestamps are allowed. Events with the same `t` are processed in log order, each one preceded by the expiries at that `t`.

At most one rejection is reported: the first one found, with the order of precedence "the play settings" (step 0), then "all structural checks of every event" (step 1), then, event by event, time check before consistency check.

Example of an empty log (running timeline): events `[]` are valid. Every playable line is MISS `(0, 1)`; `score = 0`, `max_combo = 0`, `hit_lines = 0`, `scorable_lines = 3`, `accuracy_bp = 0`, `hit_rate_bp = 0`, `max_base_score = 260`, `seeked = false`, rank D.

Example of a malformed log: events `[{"type":"line","t":11800,"line":0,"text":"Hello"},{"type":"pause","t":14000.5}]`. Event 1 has a `t` that is not an integer: `{"reason": "MALFORMED_EVENT_LOG", "event_index": 1}`, before any replay.

Example of an event for a line that is not playable (D9): timeline with the lines `Oh` at 40000, `—` at 42000 and `yes` at 44000. Events `[line {line 0, "oh", t = 41000}, line {line 1, "x", t = 42000}]`: event 0 is accepted; event 1 is rejected as `INCONSISTENT_WORD_INDEX` at index 1, because the current line is 2, although index 1 is inside the song. Line 0 is ON_TIME up to 44000, the start of the next *playable* line.

## 14. Play result

### 14.1 Per line

Every playable line ends with exactly one result: `timing` (`ON_TIME`, `LATE` or `MISS`), `accuracy` `(num, den)`, `points` and `bonus`. A line that expired or was never reached is MISS with `(0, 1)`, 0 points, bonus 0. A sent line that is a MISS by accuracy keeps its selected pair `(L - d, L)`, with 0 points and bonus 0. Lines that are not playable have no result and do not appear.

### 14.2 Totals

With `n` = the number of playable lines of the song:

- `score` = the sum of all line points plus all bonuses.
- `max_combo` as in section 9.
- `hit_lines` = the number of lines whose timing is not MISS. `scorable_lines = n`.
- `max_base_score = base_points_per_char x (sum of Lexp over the playable lines)`: the score of a play where every line is ON_TIME with accuracy 1, at multiplier 100 and without bonus. It never depends on the play settings.

### 14.3 Accuracy and hit rate, in basis points

- `accuracy_bp` is the average accuracy over **all** playable lines, each line counting the same whatever its length: with the exact rational `S = sum of (num / den)`, `accuracy_bp = round_half_up(10000 x S / n)`. An expired line counts 0; a MISS by low accuracy counts its computed accuracy. The sum is exact: `S = P / Q` is accumulated with arbitrary precision integers (`P = P x den + num x Q`, `Q = Q x den`, starting at `P = 0, Q = 1`; reducing the fraction is allowed), and then `accuracy_bp = floor((20000 x P + Q x n) / (2 x Q x n))`.
- `hit_rate_bp = round_half_up(10000 x hit_lines / n)`.
- With `n = 0` both are 0.

### 14.4 Rank

If `n = 0` the rank is D and the comparisons below are not evaluated (decision D20). Otherwise the first that applies wins; each comparison includes equality:

```
S  if score x 100 >= rank_s_pct x max_base_score
A  if score x 100 >= rank_a_pct x max_base_score
B  if score x 100 >= rank_b_pct x max_base_score
C  if score x 100 >= rank_c_pct x max_base_score
D  otherwise
```

The score includes combo and bonuses, so it can exceed 100 % of the base. A song with no playable line gives score 0, `accuracy_bp` 0, `hit_rate_bp` 0, `max_combo` 0, rank D, `scorable_lines` 0, `hit_lines` 0, `max_base_score` 0 and an empty `lines`; it is not an error.

### 14.5 Result JSON

The play result is a JSON object with exactly these fields (all required, all integers unless stated):

| Field | Type | Meaning |
|---|---|---|
| `settings` | object of section 15.6 | The play settings used, copied unchanged from the play input |
| `score` | integer | Total score |
| `accuracy_bp` | integer 0..10000 | Average accuracy |
| `hit_rate_bp` | integer 0..10000 | Share of lines that are not MISS |
| `max_combo` | integer | Highest combo |
| `rank` | string `"S"`, `"A"`, `"B"`, `"C"` or `"D"` | Rank letter |
| `seeked` | boolean | True when the log has a seek event |
| `scorable_lines` | integer | `n` |
| `hit_lines` | integer | Lines that are not MISS |
| `max_base_score` | integer | Base of the rank |
| `lines` | array of line objects | One per **playable** line, in line order |

A line object has exactly: `line` (integer, the line index of the timeline, so indexes of non-playable lines are absent), `timing` (`"ON_TIME"`, `"LATE"` or `"MISS"`), `accuracy` (object `{"num": integer, "den": integer}`, not reduced), `points` (integer, bonus excluded) and `bonus` (integer, 0 or `line_bonus`).

### 14.6 Worked example of a whole play

Running timeline of section 6.3 (3 playable lines, `Lexp` = 15, 5, 6), play settings `{"accent_insensitive": true, "case_insensitive": true, "speed_pct": 100}`. Events:

| # | Event | Expiries before | Result |
|---|---|---|---|
| 0 | line 0 `Hello brigth moon` at 14000 | none | ON_TIME (`14000 <= 20000`); accuracy 13/15; combo 0 (100); 130 points; no bonus; combo 1 |
| 1 | line 1 `SKY UP!` at 25000 | none (`25000 <= 27025`) | LATE (`25000 > 24025`); 5/5; combo 1 (100); `N = 10 x 5 x 5 x 80 x 100 = 2000000`, `D = 50000`, 40 points; no bonus (LATE); combo 2 |
| end | line 2 | | MISS `(0, 1)` |

`score = 130 + 40 = 170`. `max_combo = 2`. `n = 3`, `hit_lines = 2`. `max_base_score = 10 x (15 + 5 + 6) = 260`. Accuracy: `S = 13/15 + 1 + 0 = 28/15`; `10000 x 28 / 45 = 6222.2`: 6222. Hit rate: `10000 x 2 / 3 = 6666.7`: 6667. Rank: `170 x 100 = 17000`; A needs `75 x 260 = 19500`, B needs `55 x 260 = 14300`: rank **B**.

```json
{
  "settings": {"accent_insensitive": true, "case_insensitive": true, "speed_pct": 100},
  "score": 170, "accuracy_bp": 6222, "hit_rate_bp": 6667, "max_combo": 2,
  "rank": "B", "seeked": false, "scorable_lines": 3, "hit_lines": 2, "max_base_score": 260,
  "lines": [
    {"line": 0, "timing": "ON_TIME", "accuracy": {"num": 13, "den": 15}, "points": 130, "bonus": 0},
    {"line": 1, "timing": "LATE", "accuracy": {"num": 5, "den": 5}, "points": 40, "bonus": 0},
    {"line": 2, "timing": "MISS", "accuracy": {"num": 0, "den": 1}, "points": 0, "bonus": 0}
  ]
}
```

## 15. Event log, play settings and rejections

A play is judged from its *play input*: the song timeline (section 16), the play settings (section 15.6) and the event log (section 15.1). The play settings sit next to the event log, not inside it.

### 15.1 Format

An event log is a JSON array of event objects, in the order in which they happened. An empty array is a valid log. Every event is an object with exactly these fields, no others:

| Type | Fields |
|---|---|
| line | `type` = `"line"`, `t` (integer ms, playhead at which the line was sent; the closing time for a send at closing), `line` (integer, line index in `timeline.lines`), `text` (string, the typed text) |
| pause | `type` = `"pause"`, `t` |
| resume | `type` = `"resume"`, `t` |
| seek | `type` = `"seek"`, `t` (playhead after the seek), `from` (integer ms, playhead before the seek) |

`t` and `from` are playhead times of the song in integer milliseconds (never wall-clock times).

Example: `[{"type":"line","t":11800,"line":0,"text":"Hello bright moon"},{"type":"pause","t":14000},{"type":"resume","t":14000},{"type":"seek","t":26000,"from":26500}]`.

### 15.2 Malformed event log (`MALFORMED_EVENT_LOG`)

An event is malformed when any of these holds: it is not an object; `type` is missing, not a string, or not one of the four names (so `commit`, the type of the former word format, is unknown); a required field is missing; a field not listed for its type is present; `t`, `from` or `line` is not an integer in the range of section 1.5; `line` is not below the number of lines of the timeline (the index of a line that is not playable is inside the song); `text` is not a string, is empty, is longer than `max_typed_chars` code points, or contains an unpaired surrogate. The whole log is malformed, with `event_index = null`, when it is not a JSON array.

All events are checked before any replay, so the reported index is the first malformed event of the log, even if an earlier event would be inconsistent.

### 15.3 Non-monotonic time (`NON_MONOTONIC_TIME`)

Times may stay equal but never go backwards, except through a seek. The *previous time* is the `t` of the preceding event (for a seek, its destination `t`). Event `i` is rejected at index `i` when it is a line, pause or resume and `t` is less than the previous time, or when it is a seek and `from` is less than the previous time (a seek's own `t` may be anything). The first event has no previous time.

### 15.4 Inconsistent line (`INCONSISTENT_WORD_INDEX`)

A line event at index `i` is rejected when, after the expiries at its time, there is no playable line without a result, or `line` is not the current line, or the current line is locked (`t < start_ms - lead_in_ms`). This covers a line already judged, a line that expired, a later line and a line that is not playable. The reason name keeps the word `WORD` so that stored plays stay readable.

### 15.5 Rejection object

A rejection carries no score: `{"reason": "NON_MONOTONIC_TIME", "event_index": 1}`. `reason` is one of the four strings (`MALFORMED_PLAY_SETTINGS`, `MALFORMED_EVENT_LOG`, `NON_MONOTONIC_TIME`, `INCONSISTENT_WORD_INDEX`); `event_index` is the 0-based index of the offending event, or `null` when the reason is `MALFORMED_PLAY_SETTINGS` and when the log is not an array. Invalid input other than the play settings and the event log (a timeline that violates its preconditions, an invalid configuration) is a programming error of the caller, not a rejection.

### 15.6 Play settings and `MALFORMED_PLAY_SETTINGS`

The play settings are a JSON object with exactly these three fields, all required:

| Field | Type | Meaning |
|---|---|---|
| `accent_insensitive` | boolean | `true`: diacritics are ignored when comparing (step 2 of section 3.2 runs) |
| `case_insensitive` | boolean | `true`: letter case is ignored when comparing (step 3 of section 3.2 runs) |
| `speed_pct` | integer: `100`, `90`, `80` or `75` | Playback speed of the play (1x, 0.90x, 0.80x, 0.75x). The scoring validates it and copies it into the result; it changes no time, limit or point |

Example: `{"accent_insensitive": true, "case_insensitive": false, "speed_pct": 75}`. The player chooses the values before the play starts and they are fixed for the whole play.

The settings are malformed, and the play is rejected as `MALFORMED_PLAY_SETTINGS` with `event_index = null`, when any of these holds: the value is missing or is not an object; a field is missing; a boolean field is not a JSON boolean; `speed_pct` is not an integer (section 1.5: a string, a float or a boolean is not) or is not one of the four values; another field is present. The check is decided before the event log is looked at. The scoring has no default speed: a caller that reads a play stored without `speed_pct` adds 100 before scoring.

## 16. Song timeline format

The timeline given to the scoring is a JSON object:

```json
{"lines": [
  {"start_ms": 10000, "end_ms": 16000, "text": "Hello, bright moon",
   "words": [{"text": "Hello,", "expected_ms": 11800},
             {"text": "bright", "expected_ms": 13960},
             {"text": "moon", "expected_ms": 15400}]}
]}
```

- `lines`: array (may be empty), in order. Each line has `start_ms` and `end_ms` (integers, `end_ms >= start_ms`), `text` (string) and `words` (array, empty for an empty line).
- Each word has `text` (non-empty string without whitespace) and `expected_ms` (integer or `null`).
- **The scoring reads only `start_ms` and `text`.** `end_ms` and `words` are part of the format (the timeline is built by section 6 and stored) and are ignored by the judging.
- Preconditions (violations are caller errors): line starts do not decrease; the non-null `expected_ms` do not decrease in word order; every line text has at most 10000 code points after normalization with the accent option off (section 1.6). For a fixture the `words` are the words of `text` (section 3.1) and the times and line ends are the output of section 6, which a test checks. A timeline does not depend on the play settings.

## 17. Golden vectors and the canonical configuration

`testdata/scoring/config.json` is the canonical configuration: the flat object of section 2. `testdata/scoring/vector.schema.json` is the JSON Schema of a vector. Each vector is one file `testdata/scoring/vectors/<name>.json`, a JSON object with exactly these fields, all required:

| Field | Type | Meaning |
|---|---|---|
| `name` | string | Unique name, equal to the file name without `.json`; lowercase letters, digits and `-` |
| `description` | string | What the vector tests and the arithmetic of its expected values |
| `config` | object | The **full** configuration (every key of section 2, no other) |
| `overrides` | object | The keys of `config` whose value differs from `config.json`, with their values; `{}` when none. It may not list a key whose value equals the canonical one, nor `default_accent_insensitive` or `default_case_insensitive` |
| `timeline` | object | The timeline of section 16 (its word times may be any valid values; only fixtures must match section 6) |
| `settings` | object | The play settings of section 15.6. A vector that tests malformed settings may hold any JSON value here; for a vector with a `result` it must be a valid settings object equal to `expected.result.settings` |
| `events` | array | The event log of section 15.1; a vector that tests a malformed log may hold any JSON values |
| `expected` | object | Exactly one of `{"result": <14.5>}` or `{"rejection": <15.5>}` |

Rules for the runners (both languages): `config` must equal the canonical configuration with `overrides` applied, key by key; the scoring is run with `config` and `settings`; the whole result (every field, every line) or the whole rejection is compared with `expected`; a file that does not match the schema or has a `name` different from its file name fails; the number of vectors executed must equal the number of files. The lyric text of vectors is synthetic. Two rejection paths cannot be written as vectors (an event log that is not an array, and a missing settings value): each language covers them with unit tests. Besides the vectors, both runners check a property over every vector with a `result` whose options are not both on: the same timeline and event log are also scored with both options on (computed, not stored), and no line of the vector's own result may have more accuracy (the ratio, by cross-multiplication) or more points, and the play may not have a larger score.

Both suites feed the same vector: the Python one with `score_play`, the Dart one both event by event through the engine and through `replay`.

## 18. Decisions taken in this document

- **D1 - Case handling.** With the case option on, case is ignored by the simple lowercase mapping, code point by code point, instead of case folding, because Dart cannot reproduce full case folding (`ß` does not equal `ss`, dotless `ı` does not equal `i`, `ς` does not equal `σ`). With the option off the lowercase step is skipped.
- **D2 - NFD when the accent option is off.** NFD is applied in both modes and marks are removed only when the accent option is on, so with it off `canción` has 8 code points.
- **D3 - Pinned Unicode data and Dart tables.** Unicode 16.0.0 is the reference and the Dart side uses generated tables (section 3.3).
- **D4 - Bonus.** Only a line ON_TIME with accuracy 1 has the bonus, and it is not multiplied by the combo.
- **D8 - Exact average.** The average accuracy is an exact rational rounded once to basis points.
- **D9 - Line index counts lines that are not playable.** The `line` of an event is the position in `timeline.lines`; an event for a line that is not playable is `INCONSISTENT_WORD_INDEX`, not malformed.
- **D10 - Seek.** Expiries are applied at `max(from, t)`; `from` must not be before the previous event time. A line whose closing time has not passed at the destination is not left behind and stays current. A seek to a nearby position still sets `seeked`.
- **D11 - Pause and resume are not validated.** Any sequence is accepted.
- **D12 - Strictness of the log format.** Extra fields are malformed; an empty `text` is malformed; `text` longer than `max_typed_chars` is malformed; integers outside 0 to 2^53 - 1 are malformed.
- **D13 - Order of the checks.** Play settings, then the structure of the whole log, then, event by event, time before consistency; the first failure is reported.
- **D14 - End of the log.** Every playable line without a result at the end of the log is a MISS.
- **D15 - Line points exclude the bonus.** The two are separate fields; `score` adds both.
- **D16 - Typed text with only ignorable characters.** It is a sent line with accuracy `0/L`, not an empty event.
- **D17 - Two normalizations.** The accuracy is the lower of the ratio under the play settings and the ratio under the song normalization, so no option can raise accuracy, points or score.
- **D18 - Play settings are a separate input**, copied into the result and into every vector.
- **D20 - Rank with no playable line, and configuration bounds.** See sections 14.4 and 2.
- **D21 - Precondition of live/replay equality.** See section 11.
- **D22 - Validity on decoded values.** See section 1.5.
- **D23 - Limits from line starts.** The ON_TIME limit and the closing time come only from the starts of the playable lines (and `last_line_window_ms`), so the word times and `end_ms` of stored timelines are not used and no song needs to be resolved again.
- **D24 - Speed is recorded, not scored.** `speed_pct` is required and validated but changes no rule.

## 19. Traceability: criterion to section

The criteria are those of spec 004 (line typing and playback speed).

| Criterion | Rule in |
|---|---|
| 1.5 (closing time, unsent text counts) | 5.2 rule 4, 7, 11 |
| 1.7 (lead-in) | 5.1, 5.2 rules 3 and 5 |
| 1.10 (jump) | 5.2 rule 7, 12 |
| 2.1 (line accuracy) | 4 |
| 2.2 (MISS below 60 %) | 8 step 2 |
| 2.3 (ON_TIME and LATE) | 7 |
| 2.4 (points) | 8 |
| 2.5 (combo) | 9 |
| 2.6 (bonus) | 10 |
| 2.7 (accuracy, hit rate, rank) | 14.3, 14.4 |
| 2.8 (shared golden vectors) | 17 |
| 2.9 (complete definition) | whole document |
| 3.5 (speed does not change points) | 8, 15.6 |
