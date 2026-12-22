"""``POST /v1/songs/resolve``: turn a YouTube link into a playable, cached song.

The handler parses and validates the request through ``api.handle`` and runs the pipeline of
Requirement 4: cache, daily counter, YouTube, the counter increment, Bedrock, LRCLIB, store.
The rules live in ``typeoke_core.lyrics``; the integrations in ``youtube``, ``bedrock``,
``lrclib``, ``ssm`` and ``db``. The answer is the song summary of A9 and never has lyric text.

Counting (4.14, 4.16): the counter is read before any external call, incremented before the
Bedrock call (atomically, below the limit) and decremented again when the attempt ends in
``UPSTREAM_UNAVAILABLE`` or, after the increment, in ``INTERNAL_ERROR`` (owner, 2026-12-07).
A cache hit and an attempt that stops before Bedrock never count.

YouTube quota (003 6.1-6.3): a video refused by its metadata is remembered for a short time and
counted in a second day counter; either counter at its limit answers ``RESOLVE_LIMIT`` before
YouTube. An upstream failure is neither remembered nor counted.
"""

import time
from collections.abc import Callable
from typing import Any

from aws_lambda_powertools import Metrics
from aws_lambda_powertools.metrics import MetricUnit

from typeoke_core import api, bedrock, db, lrclib, lyrics, settings, ssm, youtube
from typeoke_core.lyrics import ResolveError, SongSummary

DEADLINE_SECONDS = 14.0
MONOTONIC: Callable[[], float] = time.monotonic

logger = api.logger
metrics = Metrics(namespace="Typeoke", service="typeoke")


def api_error_of(error: ResolveError) -> api.ApiError:
    """The API error of a resolution outcome (same code; an unknown code is a bug, not a leak)."""
    return api.ApiError(error.code)


def _emit(name: str, upstream: str | None = None) -> None:
    if upstream is not None:
        metrics.add_dimension(name="Upstream", value=upstream)
    metrics.add_metric(name=name, unit=MetricUnit.Count, value=1)
    metrics.flush_metrics()


class _Attempt:
    """One resolution after a cache miss: the time left and whether the counter was raised."""

    def __init__(self, request: api.Request, config: settings.ResolveSettings) -> None:
        self.request = request
        self.config = config
        self.started = MONOTONIC()
        self.counted = False

    def remaining(self) -> float:
        return DEADLINE_SECONDS - (MONOTONIC() - self.started)

    def run(self, video_id: str) -> SongSummary:
        youtube_key = ssm.get_required_secret(self.config.youtube_key_param_name)
        lrclib_key = ssm.get_optional_secret(self.config.lrclib_key_param_name)
        metadata = youtube.fetch_video(video_id, youtube_key, self.remaining())
        video = lyrics.check_metadata(metadata)
        limit = settings.limits().resolutions_per_day
        if not db.count_resolution(self.request.sub, self.request.now, limit):
            raise ResolveError("RESOLVE_LIMIT")
        self.counted = True
        answer = bedrock.identify_song(
            self.config.bedrock_model_id,
            video.title,
            video.channel,
            self.config.bedrock_output_mode,
            self.remaining(),
        )
        logger.info(
            "model_usage", input_tokens=answer.input_tokens, output_tokens=answer.output_tokens
        )
        record = lrclib.fetch_record(
            answer.song.artist,
            answer.song.track,
            video.duration_seconds,
            self.config.lrclib_user_agent,
            lrclib_key,
            self.remaining(),
        )
        song = lyrics.build_song(video_id, video, answer.song, record)
        db.put_song(video_id, song, self.request.now)
        return song.summary

    def finish(self, video_id: str, error: ResolveError) -> None:
        """Bookkeeping of a failed attempt: counter, negative cache, log line and metrics.

        The negative result is stored before the metric, so a storage failure (which the
        caller answers as ``INTERNAL_ERROR``) leaves no metric behind.
        """
        if error.code == "UPSTREAM_UNAVAILABLE":
            logger.info("upstream_unavailable", upstream=error.upstream, reason=error.reason)
            _emit("UpstreamUnavailable", error.upstream or "unknown")
            self.give_back()
            return
        refused = lyrics.is_refused_lookup(error.code)
        if refused or lyrics.is_negative_cached(error.code):
            db.put_negative(video_id, error.code, self.request.now)
        if refused:
            db.record_refused_lookup(self.request.sub, self.request.now)
        if self.counted:
            _emit("ResolutionCounted")

    def give_back(self) -> None:
        """Return the count when the attempt ends as unavailable or as ``INTERNAL_ERROR``.

        A failed rollback is logged and never changes the answer. It runs at most once.
        """
        if not self.counted:
            return
        self.counted = False
        try:
            db.uncount_resolution(self.request.sub, self.request.now)
        except db.StorageError:
            logger.error("resolution_uncount_failed")


def resolve(request: api.Request, config: settings.ResolveSettings) -> api.Reply:
    """The logic of the route; ``ResolveError`` outcomes become API errors."""
    if config.bedrock_output_mode not in bedrock.MODES:
        raise settings.ConfigurationError("environment variable BEDROCK_OUTPUT_MODE is invalid")
    if request.body is None:
        raise api.ApiError("VALIDATION_ERROR")
    try:
        return _resolve(request, config, str(request.body["url"]))
    except ResolveError as error:
        raise api_error_of(error) from None


def _resolve(request: api.Request, config: settings.ResolveSettings, url: str) -> api.Reply:
    video_id = lyrics.parse_video_id(url)
    cached = db.get_song(video_id, request.now)
    if isinstance(cached, db.CachedSong):
        return api.Reply(cached.summary.to_json())
    if isinstance(cached, db.NegativeResult):
        raise ResolveError(cached.code)
    limits = settings.limits()
    used = db.lookups_today(request.sub, request.now)
    if (
        used.resolutions >= limits.resolutions_per_day
        or used.refused >= limits.refused_lookups_per_day
    ):
        raise ResolveError("RESOLVE_LIMIT")
    attempt = _Attempt(request, config)
    try:
        summary = attempt.run(video_id)
    except ResolveError as error:
        if error.code != "RESOLVE_LIMIT":
            try:
                attempt.finish(video_id, error)
            except Exception:
                attempt.give_back()
                raise
        raise
    except Exception:
        attempt.give_back()
        raise
    _emit("ResolutionCounted")
    return api.Reply(summary.to_json())


def lambda_handler(event: dict[str, Any], context: object) -> dict[str, Any]:
    """The Lambda entrypoint."""
    return api.handle(
        event,
        resolve,
        settings.resolve_settings,
        tombstone_check=db.is_deleted,
        schema="resolve",
    )
