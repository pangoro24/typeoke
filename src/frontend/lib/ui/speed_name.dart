/// The name of a playback speed, the same in every language: 1x, 0.90x.
library;

/// The name of the speed [pct] (one of the speeds of the scoring).
String speedName(int pct) => pct == 100 ? '1x' : '0.${pct}x';
