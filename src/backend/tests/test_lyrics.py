"""Tests of the song resolution rules (criteria 4.1, 4.3-4.6, 4.8-4.10, 4.15-4.17, A9, A21)."""

import json
from pathlib import Path
from typing import Any

import pytest

from typeoke_core.api import ERRORS
from typeoke_core.lyrics import (
    LrclibRecord,
    ModelSong,
    ResolveError,
    VideoFacts,
    VideoMetadata,
    build_song,
    check_metadata,
    clean_text,
    is_latin_text,
    is_negative_cached,
    limit_text,
    parse_iso_duration,
    parse_lrc,
    parse_video_id,
    synced_lyrics_of,
    validate_model_output,
)

VECTORS = Path(__file__).resolve().parents[3] / "testdata" / "urls" / "youtube-urls.json"
VIDEO_ID = "dQw4w9WgXcQ"


def _vectors() -> list[dict[str, str]]:
    document = json.loads(VECTORS.read_text(encoding="utf-8"))
    vectors: list[dict[str, str]] = document["vectors"]
    return vectors


def _code(call: Any, *args: object) -> str:
    with pytest.raises(ResolveError) as raised:
        call(*args)
    return raised.value.code


# URLs (4.1)


def test_url_vectors_file_has_valid_and_invalid_cases() -> None:
    expected = {v["expected"] for v in _vectors()}
    assert "INVALID_URL" in expected
    assert len(expected) > 1
    assert all(set(v) == {"url", "expected"} for v in _vectors())


@pytest.mark.parametrize("vector", _vectors(), ids=lambda v: repr(v["url"])[:60])
def test_url_vector(vector: dict[str, str]) -> None:
    if vector["expected"] == "INVALID_URL":
        assert _code(parse_video_id, vector["url"]) == "INVALID_URL"
    else:
        assert parse_video_id(vector["url"]) == vector["expected"]


def test_url_length_limit_is_2048() -> None:
    prefix = f"https://youtu.be/{VIDEO_ID}?x="
    assert parse_video_id(prefix + "a" * (2048 - len(prefix))) == VIDEO_ID
    assert _code(parse_video_id, prefix + "a" * (2049 - len(prefix))) == "INVALID_URL"


def test_url_that_is_not_a_string_is_invalid() -> None:
    assert _code(parse_video_id, 5) == "INVALID_URL"


# Durations and metadata (4.3-4.5)


@pytest.mark.parametrize(
    ("text", "seconds"),
    [
        ("PT0S", 0),
        ("PT45S", 45),
        ("PT3M45S", 225),
        ("PT5M", 300),
        ("PT1H1M1S", 3661),
        ("P1D", 86400),
    ],
)
def test_iso_duration(text: str, seconds: int) -> None:
    assert parse_iso_duration(text) == seconds


@pytest.mark.parametrize("text", ["", "P", "PT", "P1DT", "PT1.5S", "P1W", "3:45", "pt3m", "PT3M x"])
def test_iso_duration_rejects_other_shapes(text: str) -> None:
    with pytest.raises(ValueError, match="ISO 8601"):
        parse_iso_duration(text)


def test_iso_duration_rejects_a_non_string() -> None:
    with pytest.raises(ValueError, match="ISO 8601"):
        parse_iso_duration(None)  # type: ignore[arg-type]


def _meta(**changes: Any) -> VideoMetadata:
    values: dict[str, Any] = {
        "title": "Some Song (Official Video)",
        "channel": "Some Channel",
        "duration": "PT3M30S",
        "embeddable": True,
        "privacy_status": "public",
    }
    values.update(changes)
    return VideoMetadata(**values)


def test_metadata_that_passes_gives_facts() -> None:
    facts = check_metadata(_meta())
    assert facts == VideoFacts("Some Song (Official Video)", "Some Channel", 210)


def test_unlisted_video_passes() -> None:
    assert check_metadata(_meta(privacy_status="unlisted")).duration_seconds == 210


def test_missing_video_is_not_found() -> None:
    assert _code(check_metadata, None) == "VIDEO_NOT_FOUND"


def test_private_video_is_not_found() -> None:
    assert _code(check_metadata, _meta(privacy_status="private")) == "VIDEO_NOT_FOUND"


@pytest.mark.parametrize("duration", ["", "garbage", "PT0S", "P0D"])
def test_unreadable_or_zero_duration_is_not_found(duration: str) -> None:
    assert _code(check_metadata, _meta(duration=duration)) == "VIDEO_NOT_FOUND"


def test_not_embeddable_video() -> None:
    assert _code(check_metadata, _meta(embeddable=False)) == "NOT_EMBEDDABLE"


def test_duration_300_passes_and_301_is_too_long() -> None:
    assert check_metadata(_meta(duration="PT5M")).duration_seconds == 300
    assert _code(check_metadata, _meta(duration="PT5M1S")) == "TOO_LONG"


def test_metadata_text_is_cleaned_and_limited() -> None:
    facts = check_metadata(_meta(title="A\x00B‮" + "x" * 300, channel="<b>Chan</b>\n"))
    assert len(facts.title) == 200
    assert facts.title.startswith("AB")
    assert facts.channel == "<b>Chan</b>"


# Plain data (4.15)


def test_clean_text_turns_whitespace_controls_into_spaces_and_drops_the_rest() -> None:
    assert clean_text("a\tb\x07c\u200dd\u2028e\ud800 ") == "a bcde"


def test_clean_text_does_not_interpret_markup() -> None:
    assert (
        clean_text("<script>alert(1)</script> &amp; {{x}}")
        == "<script>alert(1)</script> &amp; {{x}}"
    )


def test_limit_text_cuts_by_code_points() -> None:
    assert limit_text("ñ" * 5, 3) == "ñññ"


# Model output (4.6, A21)


def _model(**changes: Any) -> dict[str, Any]:
    data: dict[str, Any] = {
        "artist": "Some Artist",
        "track": "Some Track",
        "language": "en",
        "isSong": True,
    }
    data.update(changes)
    return data


def test_valid_model_output() -> None:
    assert validate_model_output(_model(language="es")) == ModelSong(
        "Some Artist", "Some Track", "es"
    )


def test_model_text_is_cleaned() -> None:
    assert validate_model_output(_model(artist=" A\x00rtist\n")) == ModelSong(
        "Artist", "Some Track", "en"
    )


@pytest.mark.parametrize(
    "data",
    [
        None,
        [],
        "text",
        {},
        {**_model(), "extra": 1},
        {"artist": "A", "track": "T", "language": "en"},
        {"artist": "A", "track": "T", "isSong": True},
        _model(language="EN"),
        _model(language="eng"),
        _model(language=""),
        _model(language="e"),
        _model(language="en" + chr(10)),
        _model(language=None),
        _model(isSong="true"),
        _model(isSong=1),
        _model(artist=""),
        _model(artist="   "),
        _model(artist="a" * 201),
        _model(track="t" * 201),
        _model(artist=5),
        _model(track=None),
    ],
)
def test_malformed_model_output_is_not_identified(data: object) -> None:
    assert _code(validate_model_output, data) == "SONG_NOT_IDENTIFIED"


def test_model_text_at_the_limit_is_accepted() -> None:
    song = validate_model_output(_model(artist="a" * 200, track="t" * 200))
    assert (len(song.artist), len(song.track)) == (200, 200)


def test_well_formed_language_other_than_en_es_is_unsupported() -> None:
    assert _code(validate_model_output, _model(language="fr")) == "UNSUPPORTED_LANGUAGE"


def test_model_says_it_is_not_a_song() -> None:
    assert _code(validate_model_output, _model(isSong=False)) == "NOT_A_SONG"


def test_not_a_song_wins_over_an_unsupported_language() -> None:
    assert _code(validate_model_output, _model(isSong=False, language="fr")) == "NOT_A_SONG"


# LRCLIB record and LRC (4.8)


def test_record_decisions() -> None:
    assert synced_lyrics_of(LrclibRecord(False, "[00:01.00]hi")) == "[00:01.00]hi"
    for record in (
        None,
        LrclibRecord(True, "[00:01.00]hi"),
        LrclibRecord(False, None),
        LrclibRecord(False, ""),
    ):
        assert _code(synced_lyrics_of, record) == "NO_SYNCED_LYRICS"


def test_lrc_lines_are_timed_and_sorted() -> None:
    lines = parse_lrc("[00:12.5]second\r\n[00:01.00]first\n[01:02.345]third")
    assert [(line.start_ms, line.text) for line in lines] == [
        (1000, "first"),
        (12500, "second"),
        (62345, "third"),
    ]


def test_lrc_repeated_stamps_give_one_line_each() -> None:
    lines = parse_lrc("[00:30.00][00:10.00]chorus")
    assert [(line.start_ms, line.text) for line in lines] == [(10000, "chorus"), (30000, "chorus")]


def test_lrc_keeps_blank_lines_and_drops_malformed_ones() -> None:
    text = "\n".join(
        [
            "[ar:Some Artist]",
            "[length: 03:30]",
            "no stamp here",
            "[1:2.3]bad seconds width",
            "[00:75.00]seconds over 59",
            "[00:05.00]",
            "[00:06.00]kept",
            "[00:07]no fraction",
        ]
    )
    assert [(line.start_ms, line.text) for line in parse_lrc(text)] == [(5000, ""), (6000, "kept")]


@pytest.mark.parametrize(
    "text",
    [
        "",
        "just words\nmore words",
        "[ar:x]\n[ti:y]",
        "[00:01.00]" + "w " * 501,
        "[00:01.00]" + "x" * 2001,
    ],
)
def test_lrc_without_a_usable_line_is_no_synced_lyrics(text: str) -> None:
    assert _code(parse_lrc, text) == "NO_SYNCED_LYRICS"


def test_lrc_over_the_size_limits() -> None:
    assert _code(parse_lrc, "[00:01.00]a\n" * 1001) == "NO_SYNCED_LYRICS"
    assert _code(parse_lrc, "[00:01.00]a" + " " * 100_000) == "NO_SYNCED_LYRICS"
    assert len(parse_lrc("[00:01.00]a\n" * 1000)) == 1000


def test_lrc_line_text_is_cleaned() -> None:
    assert parse_lrc("[00:01.00]he\x00llo\t<b>")[0].text == "hello <b>"


# Latin script (4.9)


@pytest.mark.parametrize(
    "text",
    ["Hello, world 123!", "Canción de niño", "¿Qué pasó? ¡Ñandú!", "1ª 2º", "naïve café", ""],
)
def test_latin_text(text: str) -> None:
    assert is_latin_text(text)


@pytest.mark.parametrize(
    "text", ["Привет", "hello мир", "日本語", "مرحبا", "Ελλάδα", "\uff48ello", "caf\u0435"]
)
def test_non_latin_text(text: str) -> None:
    assert not is_latin_text(text)


# Song building (4.8-4.10, A9)

FACTS = VideoFacts("Some Song", "Some Channel", 210)
MODEL = ModelSong("Some Artist", "Some Track", "en")
LRC = "[00:10.00]Hello bright moon\n[00:20.00]Sky up\n[00:24.50]La la la"


def test_build_song_gives_timeline_and_summary() -> None:
    song = build_song(VIDEO_ID, FACTS, MODEL, LrclibRecord(False, LRC))
    assert [line.start_ms for line in song.timeline.lines] == [10000, 20000, 24500]
    assert song.timeline.lines[0].words[0].expected_ms == 11800
    assert song.summary.to_json() == {
        "videoId": VIDEO_ID,
        "title": "Some Song",
        "artist": "Some Artist",
        "trackName": "Some Track",
        "language": "en",
        "durationSeconds": 210,
        "lineCount": 3,
        "scorableWordCount": 8,
    }


def test_summary_has_no_lyric_text() -> None:
    song = build_song(VIDEO_ID, FACTS, MODEL, LrclibRecord(False, LRC))
    assert "bright" not in json.dumps(song.summary.to_json())


def test_spanish_accents_and_enye_are_accepted() -> None:
    record = LrclibRecord(False, "[00:01.00]Mañana será otro día")
    song = build_song(VIDEO_ID, FACTS, ModelSong("A", "T", "es"), record)
    assert song.summary.scorable_word_count == 4


def test_cyrillic_line_is_unsupported_language() -> None:
    record = LrclibRecord(False, "[00:01.00]Hello\n[00:05.00]Привет")
    assert _code(build_song, VIDEO_ID, FACTS, MODEL, record) == "UNSUPPORTED_LANGUAGE"


def test_language_outside_en_es_is_unsupported() -> None:
    record = LrclibRecord(False, LRC)
    assert (
        _code(build_song, VIDEO_ID, FACTS, ModelSong("A", "T", "fr"), record)
        == "UNSUPPORTED_LANGUAGE"
    )


def test_instrumental_and_missing_records_have_no_synced_lyrics() -> None:
    for record in (None, LrclibRecord(True, LRC), LrclibRecord(False, None)):
        assert _code(build_song, VIDEO_ID, FACTS, MODEL, record) == "NO_SYNCED_LYRICS"


def test_lyrics_with_no_scorable_word_have_no_synced_lyrics() -> None:
    record = LrclibRecord(False, "[00:01.00]...\n[00:02.00]")
    assert _code(build_song, VIDEO_ID, FACTS, MODEL, record) == "NO_SYNCED_LYRICS"


# Outcomes (4.16, 4.17, A21)


def test_negative_cache_codes() -> None:
    cached = {c for c in ERRORS if is_negative_cached(c)}
    assert cached == {"NO_SYNCED_LYRICS", "UNSUPPORTED_LANGUAGE", "NOT_A_SONG"}


def test_error_codes_exist_in_the_api_contract() -> None:
    codes = {
        "INVALID_URL", "VIDEO_NOT_FOUND", "NOT_EMBEDDABLE", "TOO_LONG", "NO_SYNCED_LYRICS",
        "UNSUPPORTED_LANGUAGE", "NOT_A_SONG", "SONG_NOT_IDENTIFIED",
    }  # fmt: skip
    assert codes <= set(ERRORS)


def test_a_resolve_error_only_carries_a_fixed_upstream_and_reason() -> None:
    error = ResolveError("UPSTREAM_UNAVAILABLE", "youtube", "timeout")
    assert (error.upstream, error.reason) == ("youtube", "timeout")
    for upstream, reason in (("other", "timeout"), ("youtube", "secret text from upstream")):
        with pytest.raises(ValueError):
            ResolveError("UPSTREAM_UNAVAILABLE", upstream, reason)
