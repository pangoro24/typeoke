"""Song resolution rules that need no network: links, metadata, model output, lyrics.

Pure functions on strings and small dataclasses: no clock, no file or network input/output.
The integration modules fetch the data (YouTube, the model, LRCLIB) and call these rules, so
every text from those sources is treated here as untrusted plain data: control characters are
removed, lengths are limited and nothing is interpreted as markup or as instructions (4.15).

A rule that ends a resolution raises ``ResolveError`` with a code of ``docs/openapi.yaml``.
"""

import re
import unicodedata
from collections.abc import Mapping
from dataclasses import dataclass

from typeoke_core.models import Timeline
from typeoke_core.scoring import split_words
from typeoke_core.timeline import SourceLine, build_timeline

MAX_URL_LENGTH = 2048
MAX_DURATION_SECONDS = 300
MAX_TITLE_CHARS = 200
MAX_CHANNEL_CHARS = 200
MAX_ARTIST_CHARS = 200
MAX_TRACK_CHARS = 200
MAX_LYRIC_LINE_CHARS = 2000
MAX_WORDS_PER_LINE = 500
MAX_LINES = 1000
MAX_LRC_CHARS = 100_000
LANGUAGES = frozenset({"en", "es"})
NEGATIVE_CACHE_CODES = frozenset({"NO_SYNCED_LYRICS", "UNSUPPORTED_LANGUAGE", "NOT_A_SONG"})
# Refusals of ``check_metadata``: each one spent a YouTube lookup and no model call.
REFUSED_LOOKUP_CODES = frozenset({"VIDEO_NOT_FOUND", "NOT_EMBEDDABLE", "TOO_LONG"})

_ID = r"[A-Za-z0-9_-]{11}"
_ID_RE = re.compile(_ID)
_LANGUAGE_RE = re.compile(r"[a-z]{2}")
_WATCH_RE = re.compile(r"https://(?:www\.|m\.)?youtube\.com/watch\?([!-~]*)")
_SHORT_RE = re.compile(rf"https://youtu\.be/({_ID})(?:[?#][!-~]*)?")
_SHORTS_RE = re.compile(rf"https://www\.youtube\.com/shorts/({_ID})(?:[?#][!-~]*)?")
_DURATION_RE = re.compile(r"P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?")
_LRC_STAMP_RE = re.compile(r"\[(\d{1,3}):([0-5]\d)\.(\d{1,3})\]")
_SPACE_CONTROLS = {ord(c): " " for c in "\t\n\r\v\f"}
_ORDINAL_NAMES = ("FEMININE ORDINAL INDICATOR", "MASCULINE ORDINAL INDICATOR")


UPSTREAMS = frozenset({"youtube", "lrclib", "bedrock"})
UPSTREAM_REASONS = frozenset(
    {"timeout", "transport", "throttled", "http_4xx", "http_5xx", "bad_response", "no_time"}
)


class ResolveError(Exception):
    """A resolution that ends with an API error code (never carries upstream text).

    ``UPSTREAM_UNAVAILABLE`` also names the upstream and a reason from a fixed vocabulary
    (``UPSTREAMS``, ``UPSTREAM_REASONS``) for the logs and the metric; any other value is a
    programming error, so no upstream text can travel in them.
    """

    def __init__(self, code: str, upstream: str | None = None, reason: str | None = None) -> None:
        super().__init__(code)
        if (upstream is not None and upstream not in UPSTREAMS) or (
            reason is not None and reason not in UPSTREAM_REASONS
        ):
            raise ValueError("unknown upstream or reason")
        self.code = code
        self.upstream = upstream
        self.reason = reason


@dataclass(frozen=True, slots=True)
class VideoMetadata:
    """What YouTube reported for a video, before any rule is applied."""

    title: str
    channel: str
    duration: str
    embeddable: bool
    privacy_status: str


@dataclass(frozen=True, slots=True)
class VideoFacts:
    """Metadata that passed the rules: cleaned, length-limited, duration in seconds."""

    title: str
    channel: str
    duration_seconds: int


@dataclass(frozen=True, slots=True)
class ModelSong:
    """A model output that passed the schema and says the video is a song."""

    artist: str
    track: str
    language: str


@dataclass(frozen=True, slots=True)
class LrclibRecord:
    """What LRCLIB reported for a track: the instrumental flag and the synced lyrics, if any."""

    instrumental: bool
    synced_lyrics: str | None


@dataclass(frozen=True, slots=True)
class SongSummary:
    """The song summary of A9: no lyric text and no timeline."""

    video_id: str
    title: str
    artist: str
    track_name: str
    language: str
    duration_seconds: int
    line_count: int
    scorable_word_count: int

    def to_json(self) -> dict[str, object]:
        """The ``SongSummary`` body of ``docs/openapi.yaml``."""
        return {
            "videoId": self.video_id,
            "title": self.title,
            "artist": self.artist,
            "trackName": self.track_name,
            "language": self.language,
            "durationSeconds": self.duration_seconds,
            "lineCount": self.line_count,
            "scorableWordCount": self.scorable_word_count,
        }


@dataclass(frozen=True, slots=True)
class ResolvedSong:
    """A resolved song: the summary for the answer and the timeline for the cache."""

    summary: SongSummary
    timeline: Timeline


def parse_video_id(url: str) -> str:
    """The video id of a link of the strict allow-list (4.1), else ``INVALID_URL``.

    Five forms, ``https`` only, lowercase hosts, an 11 character id of ``[A-Za-z0-9_-]``.
    Extra query parameters and a fragment are ignored. Anything else is invalid: other hosts,
    ports, credentials, spaces, control characters and any character outside printable ASCII.
    """
    if not isinstance(url, str) or len(url) > MAX_URL_LENGTH:
        raise ResolveError("INVALID_URL")
    if not url.isascii() or not all("!" <= char <= "~" for char in url):
        raise ResolveError("INVALID_URL")
    for pattern in (_SHORT_RE, _SHORTS_RE):
        match = pattern.fullmatch(url)
        if match:
            return match.group(1)
    match = _WATCH_RE.fullmatch(url)
    if match:
        query = match.group(1).split("#", 1)[0]
        for param in query.split("&"):
            if param.startswith("v="):
                value = param[2:]
                if _ID_RE.fullmatch(value):
                    return value
                break
    raise ResolveError("INVALID_URL")


def clean_text(text: str) -> str:
    """Plain data: whitespace controls become spaces, other control characters are removed.

    Removed: categories Cc, Cf, Cs, Zl and Zp. The result is trimmed. Nothing else changes.
    """
    kept = (
        char
        for char in text.translate(_SPACE_CONTROLS)
        if unicodedata.category(char) not in ("Cc", "Cf", "Cs", "Zl", "Zp")
    )
    return "".join(kept).strip()


def limit_text(text: str, max_chars: int) -> str:
    """Clean a text and cut it to at most ``max_chars`` code points."""
    return clean_text(text)[:max_chars].rstrip()


def parse_iso_duration(text: str) -> int:
    """Seconds of an ISO 8601 duration such as ``PT3M45S`` (days, hours, minutes, seconds).

    Raises ``ValueError`` for any other shape (weeks, fractions, a bare ``P``, text around it).
    """
    match = _DURATION_RE.fullmatch(text) if isinstance(text, str) else None
    if match is None or text in ("P", "PT") or text.endswith("T"):
        raise ValueError("not an ISO 8601 duration")
    days, hours, minutes, seconds = (int(part or 0) for part in match.groups())
    return ((days * 24 + hours) * 60 + minutes) * 60 + seconds


def check_metadata(metadata: VideoMetadata | None) -> VideoFacts:
    """Apply the metadata rules (4.3, 4.4, 4.5), in this order.

    ``None``, a private video, or a duration that is missing, unreadable or zero (a live
    stream) gives ``VIDEO_NOT_FOUND``; not embeddable gives ``NOT_EMBEDDABLE``; more than 300
    seconds gives ``TOO_LONG``.
    """
    if metadata is None or metadata.privacy_status == "private":
        raise ResolveError("VIDEO_NOT_FOUND")
    try:
        seconds = parse_iso_duration(metadata.duration)
    except ValueError:
        raise ResolveError("VIDEO_NOT_FOUND") from None
    if seconds == 0:
        raise ResolveError("VIDEO_NOT_FOUND")
    if metadata.embeddable is not True:
        raise ResolveError("NOT_EMBEDDABLE")
    if seconds > MAX_DURATION_SECONDS:
        raise ResolveError("TOO_LONG")
    return VideoFacts(
        title=limit_text(metadata.title, MAX_TITLE_CHARS),
        channel=limit_text(metadata.channel, MAX_CHANNEL_CHARS),
        duration_seconds=seconds,
    )


def validate_model_output(data: object) -> ModelSong:
    """Accept a model output only if it has exactly the declared fields (4.6, A21).

    Fields: ``artist`` and ``track`` (strings of 1 to 200 characters once cleaned),
    ``language`` (two lowercase letters, ISO 639-1) and ``isSong`` (a boolean). A missing or
    extra field, a wrong type, a malformed language or an over-long text gives
    ``SONG_NOT_IDENTIFIED``; then ``isSong`` false gives ``NOT_A_SONG`` and a well-formed
    language other than ``en`` or ``es`` gives ``UNSUPPORTED_LANGUAGE``. No other field is
    ever used.
    """
    if not isinstance(data, Mapping) or set(data) != {"artist", "track", "language", "isSong"}:
        raise ResolveError("SONG_NOT_IDENTIFIED")
    artist, track = data["artist"], data["track"]
    if not isinstance(artist, str) or not isinstance(track, str):
        raise ResolveError("SONG_NOT_IDENTIFIED")
    artist, track = clean_text(artist), clean_text(track)
    language = data["language"]
    if not (1 <= len(artist) <= MAX_ARTIST_CHARS and 1 <= len(track) <= MAX_TRACK_CHARS):
        raise ResolveError("SONG_NOT_IDENTIFIED")
    if not isinstance(language, str) or not _LANGUAGE_RE.fullmatch(language):
        raise ResolveError("SONG_NOT_IDENTIFIED")
    if not isinstance(data["isSong"], bool):
        raise ResolveError("SONG_NOT_IDENTIFIED")
    if not data["isSong"]:
        raise ResolveError("NOT_A_SONG")
    if language not in LANGUAGES:
        raise ResolveError("UNSUPPORTED_LANGUAGE")
    return ModelSong(artist=artist, track=track, language=language)


def synced_lyrics_of(record: LrclibRecord | None) -> str:
    """The synced lyrics of a record, or ``NO_SYNCED_LYRICS`` (4.8)."""
    if record is None or record.instrumental or not record.synced_lyrics:
        raise ResolveError("NO_SYNCED_LYRICS")
    return record.synced_lyrics


def parse_lrc(text: str) -> list[SourceLine]:
    """Timed lines of an LRC text, in start order; malformed lines are dropped.

    A line is one or more ``[mm:ss.xx]`` stamps (fraction of 1 to 3 digits) followed by its
    text, and gives one lyric line per stamp. Tags such as ``[ar:...]``, lines without a
    stamp and lines whose text is over the limits are dropped. A stamp with empty text is a
    blank line (an instrumental gap). No usable line, more than 1000 lines or an input over
    100000 characters gives ``NO_SYNCED_LYRICS``.
    """
    if len(text) > MAX_LRC_CHARS:
        raise ResolveError("NO_SYNCED_LYRICS")
    lines: list[SourceLine] = []
    for raw in text.split("\n"):
        starts, rest = _leading_stamps(raw.rstrip("\r"))
        content = clean_text(rest)
        if not starts or len(content) > MAX_LYRIC_LINE_CHARS:
            continue
        if len(split_words(content)) > MAX_WORDS_PER_LINE:
            continue
        lines.extend(SourceLine(start, content) for start in starts)
    if not lines or len(lines) > MAX_LINES:
        raise ResolveError("NO_SYNCED_LYRICS")
    lines.sort(key=lambda line: line.start_ms)
    return lines


def _leading_stamps(raw: str) -> tuple[list[int], str]:
    starts: list[int] = []
    position = 0
    while match := _LRC_STAMP_RE.match(raw, position):
        minutes, seconds, fraction = match.groups()
        millis = int(fraction.ljust(3, "0"))
        starts.append((int(minutes) * 60 + int(seconds)) * 1000 + millis)
        position = match.end()
    return starts, raw[position:]


def is_latin_text(text: str) -> bool:
    """True when every letter of ``text`` is in the Latin script (accents and ``ñ`` included).

    Digits, punctuation and symbols are not letters. The ordinal indicators of Spanish
    (``ª``, ``º``) count as Latin.
    """
    for char in text:
        if unicodedata.category(char)[0] != "L":
            continue
        name = unicodedata.name(char, "")
        if not (name.startswith("LATIN ") or name in _ORDINAL_NAMES):
            return False
    return True


def check_supported_language(language: str, lines: list[SourceLine]) -> None:
    """``UNSUPPORTED_LANGUAGE`` unless the language is en/es and all letters are Latin (4.9)."""
    if language not in LANGUAGES or not all(is_latin_text(line.text) for line in lines):
        raise ResolveError("UNSUPPORTED_LANGUAGE")


def build_song(
    video_id: str, video: VideoFacts, model: ModelSong, record: LrclibRecord | None
) -> ResolvedSong:
    """Turn checked inputs into a song: lyrics, language check, timeline and summary (4.8-4.10).

    The timeline follows the rule of ``docs/scoring.md`` section 6 (``timeline.py``). A song
    with no scorable word has nothing to play and gives ``NO_SYNCED_LYRICS``.
    """
    lines = parse_lrc(synced_lyrics_of(record))
    check_supported_language(model.language, lines)
    timeline = build_timeline(lines)
    scorable = sum(1 for line in timeline.lines for w in line.words if w.expected_ms is not None)
    if scorable == 0:
        raise ResolveError("NO_SYNCED_LYRICS")
    summary = SongSummary(
        video_id=video_id,
        title=video.title,
        artist=model.artist,
        track_name=model.track,
        language=model.language,
        duration_seconds=video.duration_seconds,
        line_count=len(timeline.lines),
        scorable_word_count=scorable,
    )
    return ResolvedSong(summary=summary, timeline=timeline)


def is_negative_cached(code: str) -> bool:
    """True for the outcomes stored for 24 hours per video (4.17, A21).

    ``SONG_NOT_IDENTIFIED`` and ``UPSTREAM_UNAVAILABLE`` are never cached.
    """
    return code in NEGATIVE_CACHE_CODES


def is_refused_lookup(code: str) -> bool:
    """True for the metadata refusals, remembered for a short time and counted per player."""
    return code in REFUSED_LOOKUP_CODES
