import json
import os
import re
import time
import traceback
import uuid
from typing import Any, Dict

from celery.utils.log import get_task_logger

# Prevent default app initialization during import so we can control app context here.
os.environ.setdefault("SKIP_DEFAULT_APP_INIT", "1")

from google.api_core import exceptions as google_exceptions

from backend.celery_config import celery
from backend.data.superhero_matrix import (
    apply_nemesis_override as _superhero_apply_nemesis,
)
from backend.data.superhero_matrix import pick_pairing as _superhero_pick_pairing
from backend.database import db
from backend.models.character import Character
from backend.models.story import Story
from backend.models.user import User
from backend.services.anthropic_story_generator import ClaudeDirectStoryGenerator
from backend.services.openai_story_generator import OpenAIStoryGenerator
from backend.services.openrouter_story_generator import OpenRouterStoryGenerator
from backend.services.prompt_service import PromptService
from backend.services.prompt_versioning import resolve as _resolve_prompt_version
from backend.services.scene_residents import (
    build_scene_residents_line,
    find_prior_scene_visit,
    known_resident_names,
    normalize_scenario_id,
    normalize_scene_residents,
)
from backend.services.story_generation_service import StoryGenerationService
from backend.services.story_sequel import build_sequel_block
from backend.services.story_service import (
    AGE_CONSTRAINTS,
    CO_HERO_NAME_TOKEN_PREFIX,
    HERO_NAME_TOKEN,
    MAX_CO_HEROES,
    MAX_PERSON_TOKENS,
    NAME_TOKEN_NOTE,
    PERSON_NAME_TOKEN_PREFIX,
    AdvancedStoryEngine,
    _build_bedtime_prompt,
    _build_learning_to_read_prompt,
    _build_prior_adventures_block,
    _build_rhyme_time_prompt,
    _get_age_band,
    _safe_extract_title_and_gem,
    build_bedtime_overlay,
    ltr_uses_limericks,
    pseudonymize_hero_name,
    restore_names,
    scrub_names,
    split_person_name,
)
from backend.services.superhero_validation import (
    backfill_saga_state,
    should_retry,
    validate_page_count,
    validate_word_count,
)

# Band mapping moved to word_ranges (the canonical word-range module needs it
# too); re-exported under the old name for existing callers/tests.
from backend.services.word_ranges import (
    get_word_range,
)
from backend.services.word_ranges import (  # noqa: F401 — re-export
    superhero_band_for_age as _superhero_band_for_age,
)


def _is_superhero_theme(theme: str | None) -> bool:
    """True when the request is for the ages-3-5 Superhero Mode chain."""
    return isinstance(theme, str) and theme.strip().lower() == "superhero"


logger = get_task_logger(__name__)

# Lazy app initialization to avoid circular imports
_flask_app = None


def get_flask_app():
    """Lazy initialization of Flask app to avoid circular imports."""
    global _flask_app
    if _flask_app is None:
        from backend.app import create_app  # lazy import to break circular dependency

        _config_name = os.getenv("FLASK_CONFIG") or "dev"
        if _config_name not in {"dev", "prod", "production", "testing"}:
            _config_name = "dev"
        _flask_app = create_app(_config_name)
    return _flask_app


def _fallback_story(
    theme: str, character_name: str | dict, companion: str = None
) -> str:
    """Local fallback when all AI providers fail — returns valid JSON so tags never leak to the UI."""
    if isinstance(character_name, dict):
        name = character_name.get("name", "Hero")
    else:
        name = character_name

    theme_plain = theme.rstrip("! ").lower()
    theme_title = theme.rstrip("! ").title()
    comp = f" with their friend {companion}" if companion else ""

    return json.dumps(
        {
            "title": f"The {theme_title} Adventure",
            "pages": [
                {
                    "text": f"One bright morning, {name}{comp} set off on a wonderful {theme_plain} adventure. The sun was warm and anything felt possible."
                },
                {
                    "text": f"{name} took a deep breath and walked forward with a brave and curious heart. Every step brought something new and exciting to discover."
                },
                {
                    "text": f"Along the way{comp}, {name} found that the best adventures happen when you are kind and brave. Challenges became fun puzzles to solve together."
                },
                {
                    "text": f"When the adventure was done, {name} came home with a happy heart. Tomorrow there would be a whole new adventure waiting — and {name} could not wait!"
                },
            ],
        }
    )


def _classify_provider_failure(
    exc: Exception | None = None, message: str | None = None
) -> str:
    raw_text = ""
    if exc is not None:
        raw_text = str(exc).strip()
    elif message:
        raw_text = str(message).strip()

    lowered = raw_text.lower()
    if (
        isinstance(exc, google_exceptions.ResourceExhausted)
        or "quota" in lowered
        or "resourceexhausted" in lowered
    ):
        return "429"
    if (
        "401" in lowered
        or "unauthorized" in lowered
        or "invalid api key" in lowered
        or "api key not valid" in lowered
    ):
        return "401"
    if "openrouter_api_key not set" in lowered:
        return "no_key"
    if "timeout" in lowered:
        return "timeout"
    if not raw_text:
        return "unknown"
    return raw_text.splitlines()[0][:80]


def _resolve_story_provider() -> str:
    """Read the MT-171 provider switch.

    Looks at the Flask app config first (set in app.py from STORY_GEN_PROVIDER
    + the Config class default), falling back to the env var directly so this
    helper still works outside an app context (Celery worker bootstrap, scripts).

    Every fallback defaults to 'openai', NOT 'gemini': Gemini's API terms forbid
    serving under-18 apps, so an unset/unrecognized value must never silently
    route children's story text to Gemini (MT-137).
    """
    try:
        from flask import current_app  # local import; Celery may not have app context

        provider = current_app.config.get("STORY_GEN_PROVIDER")
    except Exception:
        provider = None
    if not provider:
        provider = os.environ.get("STORY_GEN_PROVIDER") or "openai"
    provider = str(provider).strip().lower()
    if provider not in ("gemini", "openrouter", "claude", "openai", "tiered", "auto"):
        logger.warning(
            "STORY_GEN_PROVIDER=%r is not a recognized value; defaulting to 'openai'.",
            provider,
        )
        provider = "openai"

    # MT-307 soft guard: 'openai' (GPT-5 mini) is the only story-text provider
    # disclosed to parents (COPPA) and vetted as permissible for an under-18 app.
    # The dispatcher still ACCEPTS the others — local dev uses 'openrouter', and
    # 'claude'/'tiered' are wired for a possible future paid tier — so this does
    # NOT enforce/refuse (which would break those configs). But a non-'openai'
    # value *in production* means children's story inputs are flowing to a
    # processor that is not named in the privacy policy: surface that loudly so
    # the misconfiguration can't sit silently. See MT-307 / MT-295.
    if provider != "openai":
        try:
            from backend.utils.app_helpers import is_production  # lazy: avoid cycle

            in_production = is_production()
        except Exception:
            in_production = True  # can't tell — warn rather than stay silent
        if in_production:
            logger.warning(
                "STORY_GEN_PROVIDER=%r in PRODUCTION: children's story text is being "
                "routed to a processor that is NOT disclosed in the privacy policy "
                "(only 'openai' is disclosed/vetted for under-18 use). Confirm this "
                "is intended and that disclosure has been updated (MT-307).",
                provider,
            )
    return provider


# PERF-01 slice 2: per-story partial-state emission for /task-status polling.
# As a provider's stream API yields chunks (Gemini, OpenAI, OpenRouter), the
# accumulated story text is converted to a readable-prose view and written to
# Redis under `partial_story:<task_id>`; /task-status surfaces it so clients
# can render story progress within ~3-5s of the model starting to respond
# instead of waiting for the full generation.
# Best-effort: a Redis hiccup never aborts generation.
_PARTIAL_STORY_TTL_SECONDS = 600  # outlives the longest plausible generation

# PERF-01 streaming: reuse one Redis client for the whole worker process
# instead of dialing (and PINGing) a fresh connection on every streamed chunk.
# redis-py's connection pool transparently reconnects, and any write error
# resets this cache so the next emit re-dials.
_partial_story_redis_client = None


def _get_partial_story_redis():
    """Connect to Redis using the same env-var pattern as ai_quota._get_redis.

    Lazily creates ONE module-level client and reuses it across calls; the
    per-chunk emit path previously built (and health-checked) a brand-new
    connection per chunk and per /task-status poll.
    """
    global _partial_story_redis_client
    if _partial_story_redis_client is not None:
        return _partial_story_redis_client
    redis_url = os.getenv("REDIS_URL") or os.getenv("REDIS_PRIVATE_URL")
    if not redis_url:
        return None
    try:
        import redis as redis_lib

        client = redis_lib.from_url(redis_url, socket_connect_timeout=1)
        client.ping()
        _partial_story_redis_client = client
        return client
    except Exception as exc:
        logger.warning(
            "partial-story Redis unavailable (%s); streaming will be silent", exc
        )
        return None


def _reset_partial_story_redis() -> None:
    """Drop the cached client so the next call re-dials (used on write errors)."""
    global _partial_story_redis_client
    _partial_story_redis_client = None


# PERF-01 prose view: the streamed model output is the RAW story payload — a
# growing JSON blob like `{"title": "...", "pages": [{"text": "..."}, ...]}`
# (or a fenced variant), NOT readable prose. Emitting it verbatim would make
# clients render braces and escape sequences. These helpers extract a clean,
# kid-readable prose view (title + page texts joined by blank lines) from the
# accumulating, usually-incomplete JSON fragment. The client's progress
# fraction only consumes the emitted text's LENGTH, so swapping raw JSON for
# slightly-shorter prose keeps that heuristic working (its per-tier expected
# lengths are deliberately generous).
_PARTIAL_TITLE_RE = re.compile(r'"title"\s*:\s*"((?:[^"\\]|\\.)*)')
_PARTIAL_PAGE_TEXT_RE = re.compile(r'"text"\s*:\s*"((?:[^"\\]|\\.)*)')


def _unescape_partial_json_string(fragment: str) -> str:
    """Decode JSON string escapes in a possibly-truncated string fragment."""
    # A chunk boundary can split an escape sequence; drop a dangling backslash
    # so the json decoder doesn't reject the whole fragment.
    trailing = len(fragment) - len(fragment.rstrip("\\"))
    if trailing % 2 == 1:
        fragment = fragment[:-1]
    try:
        return json.loads(f'"{fragment}"')
    except ValueError:
        # e.g. a split \uXXXX escape — best-effort manual pass; the next
        # snapshot (with more chunks) will decode cleanly.
        return (
            fragment.replace('\\"', '"')
            .replace("\\n", "\n")
            .replace("\\t", " ")
            .replace("\\\\", "\\")
        )


def _partial_prose_view(raw_text: str) -> str:
    """Readable-prose view of a (possibly incomplete) streamed story payload.

    JSON-shaped payloads yield `title\\n\\npage text...` built from every
    complete-or-growing `"text"` field; non-JSON payloads (a provider that
    streams plain prose) pass through untouched. Returns "" while the
    fragment is too short to contain any readable text yet.
    """
    if not raw_text:
        return ""
    stripped = raw_text.lstrip("\ufeff \t\r\n")
    if stripped.startswith("```"):
        stripped = stripped[3:].lstrip()
        if stripped[:4].lower() == "json":
            stripped = stripped[4:]
    if not stripped.lstrip().startswith("{"):
        return raw_text.strip()  # plain-prose stream — nothing to unwrap
    parts: list[str] = []
    title_match = _PARTIAL_TITLE_RE.search(stripped)
    if title_match:
        title = _unescape_partial_json_string(title_match.group(1)).strip()
        if title:
            parts.append(title)
    for page_match in _PARTIAL_PAGE_TEXT_RE.finditer(stripped):
        text = _unescape_partial_json_string(page_match.group(1)).strip()
        if text:
            parts.append(text)
    return "\n\n".join(parts)


def _emit_partial_story(task_id: str | None, accumulated_text: str) -> None:
    """Write the prose view of accumulated streamed text for `task_id` to
    Redis. Best-effort. Skips the write while the fragment has no readable
    prose yet (e.g. only `{"ti` has arrived)."""
    if not task_id:
        return
    prose = _partial_prose_view(accumulated_text)
    if not prose:
        return
    client = _get_partial_story_redis()
    if client is None:
        return
    try:
        client.setex(f"partial_story:{task_id}", _PARTIAL_STORY_TTL_SECONDS, prose)
    except Exception as exc:
        logger.debug("partial-story write skipped (%s)", exc)
        _reset_partial_story_redis()


def _clear_partial_story(task_id: str | None) -> None:
    """Drop the partial-state key. Best-effort — TTL would clean up otherwise."""
    if not task_id:
        return
    client = _get_partial_story_redis()
    if client is None:
        return
    try:
        client.delete(f"partial_story:{task_id}")
    except Exception as exc:
        logger.debug("partial-story clear skipped (%s)", exc)
        _reset_partial_story_redis()


def _try_gemini(
    prompt: str,
    user_tier: str | None,
    provider_sequence: list[str],
    task_id: str | None = None,
) -> str | None:
    """Attempt Gemini story generation. Returns text on success, None on failure
    (any failure mode appends a tagged entry to provider_sequence).

    When `task_id` is provided, uses the streaming API and emits accumulated
    text to Redis as each chunk arrives — clients polling /task-status see
    partial progress (PERF-01). Without `task_id`, uses the single blocking
    call (legacy/regeneration call sites without a task context).
    """
    try:
        logger.info("Attempting story generation with Gemini...")
        gemini_generator = StoryGenerationService(user_tier=user_tier)
        if task_id:
            chunks: list[str] = []
            for chunk in gemini_generator.generate_story_stream(prompt):
                chunks.append(chunk)
                _emit_partial_story(task_id, "".join(chunks))
            story_text = "".join(chunks) or None
            if not story_text:
                # Stream produced nothing (safety block or empty model output).
                # Drop the stale partial key and fall through to the
                # non-streaming call so existing retry / fallback semantics
                # still apply.
                _clear_partial_story(task_id)
                logger.info("Stream returned empty; falling back to non-streaming call")
                story_text = gemini_generator.generate_story(prompt)
        else:
            story_text = gemini_generator.generate_story(prompt)
        if story_text and not story_text.startswith("Sorry"):
            logger.info("Successfully generated story with Gemini.")
            provider_sequence.append("gemini(success)")
            return story_text

        logger.warning("Gemini returned a 'Sorry' message.")
        provider_sequence.append(
            f"gemini(fail:{_classify_provider_failure(message=story_text)})"
        )
    except google_exceptions.ResourceExhausted as exc:
        logger.warning("Gemini is rate-limited.")
        provider_sequence.append(f"gemini(fail:{_classify_provider_failure(exc=exc)})")
    except Exception as exc:
        logger.exception("Gemini failed with an unexpected error.")
        provider_sequence.append(f"gemini(fail:{_classify_provider_failure(exc=exc)})")
    return None


def _partial_story_emitter(task_id: str | None):
    """Build the per-chunk ``on_chunk`` callback for a streaming generator, or
    None when there is no task context (legacy/regeneration call sites) so the
    generator makes its original blocking call (PERF-01)."""
    if not task_id:
        return None

    def _on_chunk(accumulated_text: str, _task_id: str = task_id) -> None:
        _emit_partial_story(_task_id, accumulated_text)

    return _on_chunk


def _try_openrouter(
    prompt: str,
    user_tier: str | None,
    provider_sequence: list[str],
    task_id: str | None = None,
) -> str | None:
    """Attempt OpenRouter story generation. Returns text on success, None on
    failure (any failure mode appends a tagged entry to provider_sequence).

    When `task_id` is provided, requests an SSE stream and emits accumulated
    text to Redis as each chunk arrives (PERF-01), mirroring `_try_gemini`.
    """
    if not os.getenv("OPENROUTER_API_KEY"):
        logger.warning("OPENROUTER_API_KEY not set. Skipping OpenRouter.")
        provider_sequence.append("openrouter(fail:no_key)")
        return None

    try:
        logger.info("Attempting story generation with OpenRouter...")
        openrouter_generator = OpenRouterStoryGenerator(user_tier=user_tier)
        story_text = openrouter_generator.generate_story(
            prompt, on_chunk=_partial_story_emitter(task_id)
        )
        if story_text and not story_text.startswith("Sorry"):
            logger.info("Successfully generated story with OpenRouter.")
            provider_sequence.append("openrouter(success)")
            return story_text

        logger.warning("OpenRouter returned a 'Sorry' message.")
        provider_sequence.append(
            f"openrouter(fail:{_classify_provider_failure(message=story_text)})"
        )
        # Drop any partial prose from the failed streamed attempt so a
        # fallback provider's (or the static) story can't sit behind stale
        # partial text from this one.
        _clear_partial_story(task_id)
    except Exception as exc:
        logger.exception("OpenRouter failed.")
        provider_sequence.append(
            f"openrouter(fail:{_classify_provider_failure(exc=exc)})"
        )
        _clear_partial_story(task_id)
    return None


def _try_claude(
    prompt: str,
    user_tier: str | None,
    provider_sequence: list[str],
    task_id: str | None = None,
) -> str | None:
    """Attempt direct-Anthropic (Claude) story generation. Returns text on
    success, None on failure (any failure mode appends a tagged entry to
    provider_sequence). MT-248: Claude's terms permit child-directed apps.

    `task_id` is accepted for call-site uniformity with the streaming-capable
    providers but is currently unused — the Claude generator does not stream
    (PERF-01 follow-up if the paid Claude tier ever ships)."""
    if not os.getenv("ANTHROPIC_API_KEY"):
        logger.warning("ANTHROPIC_API_KEY not set. Skipping Claude (direct).")
        provider_sequence.append("claude(fail:no_key)")
        return None

    try:
        logger.info("Attempting story generation with Claude (direct)...")
        claude_generator = ClaudeDirectStoryGenerator(user_tier=user_tier)
        story_text = claude_generator.generate_story(prompt, edit=True)
        if story_text and not story_text.startswith("Sorry"):
            logger.info("Successfully generated story with Claude (direct).")
            provider_sequence.append("claude(success)")
            return story_text

        logger.warning("Claude (direct) returned a 'Sorry' message.")
        provider_sequence.append(
            f"claude(fail:{_classify_provider_failure(message=story_text)})"
        )
    except Exception as exc:
        logger.exception("Claude (direct) failed.")
        provider_sequence.append(f"claude(fail:{_classify_provider_failure(exc=exc)})")
    return None


def _try_openai(
    prompt: str,
    user_tier: str | None,
    provider_sequence: list[str],
    task_id: str | None = None,
) -> str | None:
    """Attempt direct-OpenAI (GPT-5 mini) story generation. Returns text on
    success, None on failure (any failure mode appends a tagged entry to
    provider_sequence). MT-248: OpenAI's terms permit child-directed apps with
    COPPA safeguards — the same eligibility class as Claude, unlike Gemini.

    When `task_id` is provided, the generator streams and accumulated text is
    emitted to Redis as each chunk arrives — clients polling /task-status see
    (and can render) partial story prose within seconds (PERF-01). Without
    `task_id`, the original single blocking call is used.
    """
    if not os.getenv("OPENAI_API_KEY"):
        logger.warning("OPENAI_API_KEY not set. Skipping OpenAI (direct).")
        provider_sequence.append("openai(fail:no_key)")
        return None

    try:
        logger.info("Attempting story generation with OpenAI (direct)...")
        openai_generator = OpenAIStoryGenerator(user_tier=user_tier)
        story_text = openai_generator.generate_story(
            prompt, on_chunk=_partial_story_emitter(task_id)
        )
        if story_text and not story_text.startswith("Sorry"):
            logger.info("Successfully generated story with OpenAI (direct).")
            provider_sequence.append("openai(success)")
            return story_text

        logger.warning("OpenAI (direct) returned a 'Sorry' message.")
        provider_sequence.append(
            f"openai(fail:{_classify_provider_failure(message=story_text)})"
        )
        # Drop any partial prose from the failed streamed attempt so a
        # fallback provider's (or the static) story can't sit behind stale
        # partial text from this one.
        _clear_partial_story(task_id)
    except Exception as exc:
        logger.exception("OpenAI (direct) failed.")
        provider_sequence.append(f"openai(fail:{_classify_provider_failure(exc=exc)})")
        _clear_partial_story(task_id)
    return None


def _generate_story_text_with_metadata(
    prompt: str,
    theme: str,
    character_name: str,
    companion: str = None,
    user_tier: str | None = None,
    task_id: str | None = None,
) -> tuple[str, str, list[str]]:
    """Global-spend-breaker wrapper around the provider chain (audit Finding #1).

    Every story-text LLM call in the Celery layer — the main task, both
    antihero phases, and superhero regeneration — funnels through here, so
    this is the one place the global daily cap can bound total story spend.
    When the cap is hit we degrade to the static fallback (zero provider
    cost, the user still gets a story) rather than erroring, mirroring how
    the TTS breaker degrades to free TTS. `static(global_cap)` in the
    provider sequence makes trips visible in audit_log/Sentry.
    """
    from backend.utils.ai_quota import check_global_gen_budget, increment_global_gen

    allowed, _used, _cap = check_global_gen_budget("story")
    if not allowed:
        return (
            _fallback_story(theme, character_name, companion),
            "static",
            ["static(global_cap)"],
        )

    text, provider, sequence = _attempt_story_providers(
        prompt,
        theme,
        character_name,
        companion,
        user_tier=user_tier,
        task_id=task_id,
    )
    if provider != "static":
        increment_global_gen("story")
    return text, provider, sequence


def _attempt_story_providers(
    prompt: str,
    theme: str,
    character_name: str,
    companion: str = None,
    user_tier: str | None = None,
    task_id: str | None = None,
) -> tuple[str, str, list[str]]:
    """Generate story text with tier-aware provider sequencing (MT-171 Phase 1).

    Sequencing is controlled by STORY_GEN_PROVIDER (app.config + env):
        'gemini'     — Gemini -> OpenRouter -> static  (legacy default)
        'openrouter' — OpenRouter -> static            (skip Gemini; ToS-compliant)
        'claude'     — Claude (direct) -> static       (skip Gemini; MT-248 launch-gate)
        'openai'     — OpenAI (direct) -> static       (skip Gemini; MT-248 launch-gate)
        'tiered'     — free -> OpenAI, paid -> Claude, cross-fallback -> static
                       (the MT-248 cost/quality split; never touches Gemini)
        'auto'       — OpenRouter -> Gemini -> static  (rollback-safe migration)

    `task_id` forwards to the provider helpers for PERF-01 streaming. When
    provided, Gemini, OpenAI, and OpenRouter all use their streaming APIs and
    write a readable-prose view of the partial story text to Redis
    (`partial_story:<task_id>`) so /task-status polls can surface it. Claude
    is the only non-streamed provider (dormant until a paid tier ships).

    The returned ``provider_sequence`` list traces every attempt for observability
    (success/fail reasons surface in the audit_log + Sentry breadcrumbs).
    """
    provider_sequence: list[str] = []
    provider_choice = _resolve_story_provider()

    if provider_choice == "openrouter":
        # OpenRouter only — do NOT fall back to Gemini (Phase 1 target order;
        # Gemini's child-directed-app ToS is the whole reason for the flag).
        text = _try_openrouter(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "openrouter", provider_sequence

    elif provider_choice == "claude":
        # Direct Anthropic only — do NOT fall back to Gemini (MT-248 launch-gate;
        # Claude's terms permit minors with safeguards, Gemini's prohibit them).
        text = _try_claude(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "claude", provider_sequence

    elif provider_choice == "openai":
        # Direct OpenAI only — do NOT fall back to Gemini (MT-248 launch-gate;
        # OpenAI's terms permit minors with COPPA safeguards, Gemini's prohibit
        # child-directed apps). GPT-5 mini is the taste-test value winner.
        text = _try_openai(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "openai", provider_sequence

    elif provider_choice == "tiered":
        # MT-248 cost/quality split: free tier -> OpenAI (GPT-5 mini: cheapest,
        # fast, quality held across the n=5 taste test); paid tiers -> Claude
        # (Haiku: warmest, best therapeutic/relational scaffolding). The other
        # COPPA-eligible provider is the cross-fallback so a single-vendor
        # outage degrades to the sibling rather than to the static story.
        # Gemini is NEVER touched (its ToS is the whole reason for this flag).
        is_free = (user_tier or "").strip().lower() == "free"
        order = (
            ((_try_openai, "openai"), (_try_claude, "claude"))
            if is_free
            else ((_try_claude, "claude"), (_try_openai, "openai"))
        )
        for try_fn, provider_name in order:
            text = try_fn(prompt, user_tier, provider_sequence, task_id=task_id)
            if text is not None:
                return text, provider_name, provider_sequence

    elif provider_choice == "auto":
        # Rollback-safe: try OpenRouter first; if it fails for any reason, fall
        # back to Gemini so a flipped flag never produces a static fallback
        # when Gemini would have worked. Use during migration validation only.
        text = _try_openrouter(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "openrouter", provider_sequence

        text = _try_gemini(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "gemini", provider_sequence

    else:
        # 'gemini' — legacy default: Gemini first, OpenRouter as soft fallback.
        text = _try_gemini(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "gemini", provider_sequence

        text = _try_openrouter(prompt, user_tier, provider_sequence, task_id=task_id)
        if text is not None:
            return text, "openrouter", provider_sequence

    logger.warning(
        "All story generation providers failed. Returning local static fallback."
    )
    provider_sequence.append("static")
    return (
        _fallback_story(theme, character_name, companion),
        "static",
        provider_sequence,
    )


def _generate_story_text(
    prompt: str,
    theme: str,
    character_name: str,
    companion: str = None,
    user_tier: str | None = None,
) -> str:
    """
    Generate story text with a tiered fallback system.
    1. Try Gemini via StoryGenerationService.
    2. On rate limit error, fall back to a free OpenRouter model.
    3. If all else fails, use a local static story.
    """
    story_text, _provider_name, _provider_sequence = _generate_story_text_with_metadata(
        prompt,
        theme,
        character_name,
        companion,
        user_tier=user_tier,
    )
    return story_text


def _extract_page_end_word(page_text: str) -> str:
    """Extract the last meaningful word from a page for rhyme checks."""
    if not page_text:
        return ""
    tokens = re.findall(r"[a-zA-Z']+", page_text.lower())
    if not tokens:
        return ""
    return tokens[-1].strip("'")


def _extract_sentence_end_words(page_text: str) -> list[str]:
    """Extract sentence-ending words from a page."""
    if not page_text:
        return []
    sentence_chunks = re.split(r"[.!?]+", page_text)
    words: list[str] = []
    for chunk in sentence_chunks:
        tokens = re.findall(r"[a-zA-Z']+", chunk.lower())
        if tokens:
            words.append(tokens[-1].strip("'"))
    return words


# Per-page word caps for the Learning-to-Read format check. Early-reader
# pages are 1-2 short sentences; a complete AABBA limerick is 26-40 words.
_LTR_MAX_WORDS_PER_PAGE = 25
_LIMERICK_MAX_WORDS_PER_PAGE = 45


# Long-vowel spellings that share one sound, so seek/squeak, plane/rain,
# moon/tune and boat/note score as the rhymes they are. "ii" is "igh" after
# the rewrite in _rhyme_tail (high, light).
_LIMERICK_LONG_VOWELS = {
    "ee": "e",
    "ea": "e",
    "ai": "a",
    "ei": "a",
    "ii": "i",
    "oa": "o",
    "oo": "u",
    "ue": "u",
    "ew": "u",
}


def _rhyme_tail(word: str) -> str:
    """Tail from the LAST vowel group — the part of a word that carries rhyme.

    The heuristic this replaced took the tail from the FIRST vowel, so no
    multi-syllable word ever matched its rhyme ("inside" → "insid" vs "wide"
    → "id"; "debate" → "ebat" vs "gate" → "at"). It scored the limerick check
    only at first; MT-438 found the Easy Reader couplet check failing the same
    way, rejecting correctly rhyming pages and spending both retries plus the
    extra generation on every age-8 story. Both checks now score the final
    syllable, which is the one that has to rhyme.

    The vowel group is reduced to its sound and marked long (``:``) when the
    spelling says so — a silent e, a long-vowel digraph, or a bare vowel
    ending — so moon/tune/spoon share ``u:n`` while sun stays ``un``, and
    seek/squeak share ``e:k``. A 2026-09-13 probe showed the spelling-only
    tail rejecting most of the real rhymes the model wrote (moon/tune,
    seek/squeak, dune/moon) while accepting a word rhymed with itself, which
    is what the model did instead.
    """
    clean = re.sub(r"[^a-z]", "", word.lower())
    # y is a vowel at the end of a syllable (sky, fly) but a consonant before
    # a vowel (yak, yes); the u in qu is never a vowel (squeak, quick).
    clean = re.sub(r"y(?![aeiou])", "i", clean).replace("qu", "q")
    long_vowel = False
    if len(clean) > 3 and clean.endswith("e") and clean[-2] not in "aeiou":
        clean = clean[:-1]  # silent e: tune -> tun, plane -> plan
        long_vowel = True
    clean = clean.replace("igh", "ii")
    match = re.search(r"([aeiou]+w?)([^aeiouw]*)$", clean)
    if not match:
        return clean[-2:]
    vowels, consonants = match.group(1), match.group(2)
    if vowels in _LIMERICK_LONG_VOWELS:
        vowels = _LIMERICK_LONG_VOWELS[vowels]
        long_vowel = True
    elif not consonants:
        long_vowel = True  # bare vowel ending: sky, go, sea
    # box/socks, specs/checks: one sound, three spellings.
    consonants = consonants.replace("ck", "k").replace("x", "ks").replace("cs", "ks")
    return f"{vowels}{':' if long_vowel else ''}{consonants}"


def _words_rhyme(word_a: str, word_b: str) -> bool:
    if not word_a or not word_b:
        return False
    return _rhyme_tail(word_a) == _rhyme_tail(word_b)


def _is_limerick_page_ok(page: str) -> bool:
    """One page = one AABBA limerick: 5 lines and two of three rhyme checks.

    The checks are (1,2), (3,4), and 5 against 1 or 2. A verse with one weak
    rhyme is still a limerick — a 2026-09-13 probe found the model's B-lines
    miss about one verse in four (hat/pan, bowl/floor) while the A-lines
    hold — but prose scores zero on all three. Line 5 is a bonus rather than
    a requirement because models often close a limerick on the hero's name,
    which no heuristic can score.
    """
    lines = [ln.strip() for ln in page.splitlines() if ln.strip()]
    if len(lines) != 5:
        # The model sometimes flattens the verse into one line with commas
        # ("...to play, In a world..., With a heart..."). Accept that shape
        # too, but only when the commas land on exactly five phrases.
        if len(lines) == 1 and page.count(",") >= 4:
            lines = [seg.strip() for seg in page.split(",") if seg.strip()]
        if len(lines) != 5:
            return False
    ends = [_extract_page_end_word(ln) for ln in lines]
    if any(not w for w in ends):
        return False
    checks = (
        _words_rhyme(ends[0], ends[1]),
        _words_rhyme(ends[2], ends[3]),
        _words_rhyme(ends[0], ends[4]) or _words_rhyme(ends[1], ends[4]),
    )
    return sum(checks) >= 2


def _is_ltr_rhyme_quality_ok(
    pages: list[str], min_pair_ratio: float = 0.6, *, limericks: bool = False
) -> bool:
    """Check that LTR output has clear rhyming.

    With ``limericks=True`` (the 9-12 default and Limerick Mode) each page is
    judged as a 5-line AABBA verse. Otherwise accept either:
    1) cross-page ending couplets (pages 1&2, 3&4, ...), or
    2) strong within-page sentence-ending rhymes.
    """
    if limericks:
        real_pages = [p for p in pages if p and p.strip()]
        if not real_pages:
            return False
        hits = sum(1 for p in real_pages if _is_limerick_page_ok(p))
        if hits / len(real_pages) >= min_pair_ratio:
            return True
        # Fall through: a limerick that arrived with lines joined by spaces
        # can still pass the sentence-ending heuristics below.

    end_words = [
        _extract_page_end_word(page) for page in pages if page and page.strip()
    ]
    if len(end_words) < 2:
        return False

    pair_checks = 0
    rhyme_hits = 0
    for i in range(0, len(end_words) - 1, 2):
        pair_checks += 1
        if _words_rhyme(end_words[i], end_words[i + 1]):
            rhyme_hits += 1

    cross_page_ok = pair_checks > 0 and (rhyme_hits / pair_checks) >= min_pair_ratio

    in_page_checks = 0
    in_page_hits = 0
    for page in pages:
        sentence_end_words = _extract_sentence_end_words(page)
        if len(sentence_end_words) < 2:
            continue
        in_page_checks += 1
        if _words_rhyme(sentence_end_words[-2], sentence_end_words[-1]):
            in_page_hits += 1

    in_page_ok = (
        in_page_checks > 0 and (in_page_hits / in_page_checks) >= min_pair_ratio
    )
    return cross_page_ok or in_page_ok


_LIMERICK_LINES = 5


def _limerick_verse_lines(block: str) -> list[str]:
    """Lines of one verse block, unfolding a comma-flattened limerick.

    Mirrors ``_is_limerick_page_ok``: a single line counts as a flattened verse
    only when its commas cut it into exactly five phrases. Each comma stays on
    the line it ended.
    """
    lines = [ln.strip() for ln in block.splitlines() if ln.strip()]
    if len(lines) == 1:
        phrases = [p for p in re.split(r"(?<=,)\s+", lines[0]) if p.strip()]
        if len(phrases) == _LIMERICK_LINES:
            return phrases
    return lines


def _post_process_limerick_pages(pages: list[str]) -> list[str] | None:
    """Regroup limerick output so every page holds whole verses.

    The prose split in ``_post_process_ltr_pages`` regroups on sentence ends,
    and a limerick's second line often ends in a full stop — three intact
    verses came back as six half-verses. Here page breaks and blank lines are
    the verse boundaries; a block longer than one verse is cut every five
    lines, with a one- or two-line remainder kept on the verse before it. The
    page-count target and word cap are deliberately not enforced: the fallback
    cannot invent verses, and trimming one would break its rhyme.

    Returns ``None`` when nothing looks like verse (every block is a single
    line), so the caller can fall back to the prose split.
    """
    blocks: list[list[str]] = []
    for page in pages:
        if not page or not page.strip():
            continue
        for block in re.split(r"\n\s*\n", page.strip()):
            lines = _limerick_verse_lines(block)
            if lines:
                blocks.append(lines)
    if not any(len(lines) > 1 for lines in blocks):
        return None

    new_pages: list[str] = []
    for lines in blocks:
        verses = [
            lines[i : i + _LIMERICK_LINES]
            for i in range(0, len(lines), _LIMERICK_LINES)
        ]
        if len(verses) > 1 and len(verses[-1]) <= 2:
            verses[-2].extend(verses.pop())
        new_pages.extend("\n".join(verse) for verse in verses)
    return new_pages


def _post_process_ltr_pages(
    pages: list[str],
    target_pages: int = 5,
    max_words: int = 25,
    sentences_per_page: int = 2,
    *,
    limericks: bool = False,
) -> list[str]:
    """Programmatically split LTR output into ≥target_pages × ≤max_words/page.

    Used as a deterministic fallthrough after the validation+retry loop exhausts
    on Sprout LTR mode (Gemini-flash routinely compresses LTR output to 2-3 dense
    pages even after explicit retry feedback). Splits on sentence boundaries
    first (preserves AABB couplet pairing), falls back to comma boundaries for
    sentences that exceed max_words on their own.

    With ``limericks=True`` (the 9-12 default and Limerick Mode) verse output is
    regrouped by whole verses instead — see ``_post_process_limerick_pages``.
    """
    if not pages:
        return pages

    if limericks:
        verse_pages = _post_process_limerick_pages(pages)
        if verse_pages:
            return verse_pages

    body = " ".join(p.strip() for p in pages if p and p.strip())
    if not body:
        return pages

    sentence_parts = re.split(r"(?<=[.!?])(?=\s)|(?<=[.!?][\"')\]])(?=\s)", body)
    sentences = [s.strip() for s in sentence_parts if s.strip()]
    if not sentences:
        return pages

    def _split_oversize_sentence(sent: str) -> list[str]:
        """Split a single >max_words sentence on commas, then word boundaries."""
        chunks = [c.strip() for c in sent.split(",") if c.strip()]
        out: list[str] = []
        buf: list[str] = []
        buf_words = 0
        for chunk in chunks:
            cw = len(chunk.split())
            if cw > max_words:
                if buf:
                    out.append(", ".join(buf))
                    buf, buf_words = [], 0
                words = chunk.split()
                for i in range(0, len(words), max_words):
                    out.append(" ".join(words[i : i + max_words]))
                continue
            if buf and buf_words + cw > max_words:
                out.append(", ".join(buf))
                buf, buf_words = [chunk], cw
            else:
                buf.append(chunk)
                buf_words += cw
        if buf:
            out.append(", ".join(buf))
        return out

    for spp in (sentences_per_page, 1):
        grouped = [
            " ".join(sentences[i : i + spp]).strip()
            for i in range(0, len(sentences), spp)
        ]
        if len(grouped) >= target_pages and all(
            len(g.split()) <= max_words for g in grouped
        ):
            return grouped

    new_pages: list[str] = []
    current: list[str] = []
    current_words = 0

    def _flush_current() -> None:
        nonlocal current, current_words
        if current:
            new_pages.append(" ".join(current))
            current = []
            current_words = 0

    for sent in sentences:
        sent_words = len(sent.split())
        if sent_words > max_words:
            _flush_current()
            new_pages.extend(_split_oversize_sentence(sent))
            continue
        if current and current_words + sent_words > max_words:
            _flush_current()
        current.append(sent)
        current_words += sent_words
    _flush_current()

    return new_pages or pages


def _post_process_sprout_pages(
    pages: list[str],
    min_pages: int = 8,
    max_pages: int = 12,
    max_words: int = 25,
) -> list[str]:
    """Programmatically split Sprout output into min_pages–max_pages × ≤max_words/page.

    Used as a deterministic fallthrough after the Sprout non-LTR validation+retry
    loop exhausts (MT-098). Joins all pages into one body, splits on sentence
    boundaries, then groups into pages within the word cap. Mirrors
    _post_process_ltr_pages but targets the Sprout page-count band (8-12).
    """
    if not pages:
        return pages

    body = " ".join(p.strip() for p in pages if p and p.strip())
    if not body:
        return pages

    sentence_parts = re.split(r"(?<=[.!?])(?=\s)|(?<=[.!?][\"')\]])(?=\s)", body)
    sentences = [s.strip() for s in sentence_parts if s.strip()]
    if not sentences:
        return pages

    # Try grouping 1 sentence per page first; fall back to word-boundary split
    # for sentences that individually exceed max_words.
    new_pages: list[str] = []
    for sent in sentences:
        sent_words = len(sent.split())
        if sent_words <= max_words:
            new_pages.append(sent)
        else:
            # Hard-split oversize sentence at word boundaries
            words = sent.split()
            for i in range(0, len(words), max_words):
                new_pages.append(" ".join(words[i : i + max_words]))

    if not new_pages:
        return pages

    # If we produced too many pages, merge adjacent pairs until we fit max_pages.
    while len(new_pages) > max_pages:
        merged: list[str] = []
        i = 0
        while i < len(new_pages):
            if (
                i + 1 < len(new_pages)
                and len(new_pages) > max_pages
                and len((new_pages[i] + " " + new_pages[i + 1]).split()) <= max_words
            ):
                merged.append(new_pages[i] + " " + new_pages[i + 1])
                i += 2
            else:
                merged.append(new_pages[i])
                i += 1
        if len(merged) >= len(new_pages):
            # No progress possible — stop to avoid infinite loop
            break
        new_pages = merged

    # If we produced too few pages, accept what we have (better than crashing).
    return new_pages or pages


# --- Word-cap enforcement (post-generation safety belt) -----------------------
# Models overshoot their prompt's stated length. This safety belt counts words
# AFTER generation and, when a story exceeds its canonical cap (see
# backend/services/word_ranges.py — derived from the same range the prompt
# stated), tries one stricter regeneration, then falls back to truncation that
# drops trailing PAGES at a sentence boundary (never collapsing the book to a
# single page). The old hardcoded caps (SPROUT_WORD_CAP=150,
# EXPLORER_SUPERHERO_WORD_CAP=350) were deleted: 150 contradicted the live
# Sprout standard prompt's own 300-word ceiling and bedtime's 260-380 targets,
# so callers now pass the canonical `word_spec.cap` for the actual mode.

# Providers surface a safety block as this user-facing refusal line and it
# deliberately counts as a provider "success" (a blocked prompt must not
# cascade to the next provider — they would refuse too). It must still never
# be persisted as the child's story; the moderation stage below routes it into
# the safe-fallback regeneration instead.
_REFUSAL_SENTINEL = "wasn't able to create that story"


def _safe_replacement_story(
    filter_fn, fallback_text, theme, character_name, companion, age, flag_source
):
    """Pick the story that replaces one moderation rejected.

    ``fallback_text`` is the regenerated story. It is written by the same
    provider as the rejected one, and when the LLM classifier is down nothing
    else screens it, so it gets the keyword filter here (title and body). If it
    trips the filter, is a provider refusal, or is empty, the fixed template
    story is used instead: the rejected story is never the one that is kept.

    Returns the ``_safe_extract_title_and_gem`` tuple for the chosen story.
    """
    extracted = _safe_extract_title_and_gem(fallback_text, theme)
    title, body = extracted[0], extracted[2]
    if not body:
        problem = "empty"
    elif _REFUSAL_SENTINEL in body[:160]:
        # Even the stripped-down fallback prompt was refused — providers are
        # hard-blocking. Alertable: a spike means something systemic (key,
        # quota, upstream filter change).
        problem = "refused"
    elif filter_fn(body, age)[1] or filter_fn(title or "", age)[1]:
        problem = "keyword_flagged"
    else:
        return extracted

    logger.error(
        "story_generation_fallback_%s flag_source=%s — using the template story",
        problem,
        flag_source,
    )
    template = _safe_extract_title_and_gem(
        _fallback_story(theme, character_name, companion), theme
    )
    if filter_fn(template[2], age)[1] or filter_fn(template[0] or "", age)[1]:
        # The template only repeats the hero's name, the companion and the
        # theme; if it trips the filter, one of those is the cause.
        template = _safe_extract_title_and_gem(
            _fallback_story("Magical", "our hero", None), "Magical"
        )
    return template


# Chunk-7b: cap on how much of a failing draft the revision retry feeds back.
# ~6k tokens of draft; anything longer only fails validation on grounds
# (meta-leak / missing names) where the head of the draft carries the fix
# context anyway. Prevents a pathological draft from doubling prompt cost.
_REVISION_DRAFT_MAX_CHARS = 24_000


def _build_revision_block(title: str | None, pages: list[str]) -> str:
    """Frame the failing draft for a revision-style retry.

    The validation loop used to retry with base_prompt + feedback only — a
    from-scratch regeneration that discarded everything the draft already got
    right and re-rolled the dice on every OTHER constraint. Feeding the draft
    back and asking for a targeted fix keeps the passing 95% stable, converges
    faster on the one failed check, and costs fewer output tokens than a
    full rewrite (the model reuses its own prose).

    Returns "" when there is no usable draft (extraction produced no pages) —
    the caller falls back to the legacy from-scratch retry.
    """
    body = "\n\n".join(p for p in pages if p and p.strip()) if pages else ""
    if not body.strip():
        return ""
    draft = (f"{title}\n\n" if title else "") + body
    if len(draft) > _REVISION_DRAFT_MAX_CHARS:
        draft = draft[:_REVISION_DRAFT_MAX_CHARS] + "\n[draft truncated]"
    return (
        "\n\nREVISION MODE (fix, don't restart): your previous draft is below. "
        "Revise THAT draft to fix ONLY the problems listed after it, changing "
        "as little else as possible — keep the plot, scenes, names, and voice "
        "that already satisfy the rules above. Return the COMPLETE revised "
        "story in the exact JSON format specified above, never a diff or "
        "commentary.\n\n"
        "PREVIOUS DRAFT (revise this):\n---\n" + draft + "\n---"
    )


# Detect existing cheer-beat ending so we don't double-append.
_CHEER_BEAT_RE = re.compile(
    r"Everyone\s+cheered\.\s*[A-Z][\w'\- ]*?\s+saved\s+the\s+day!?",
    re.IGNORECASE,
)


def _count_words(text: str) -> int:
    """Whitespace-token word count, matching how the rest of the pipeline counts."""
    if not text:
        return 0
    return len(text.split())


def _has_cheer_beat(text: str) -> bool:
    if not text:
        return False
    return bool(_CHEER_BEAT_RE.search(text))


def _truncate_text_to_words(text: str, budget: int) -> str:
    """Trim `text` at the last sentence boundary that fits inside `budget`
    words. Returns "" when not even the first sentence fits."""
    if budget <= 0:
        return ""
    body = (text or "").strip()
    if not body:
        return ""

    # Split into sentences while preserving the terminators.
    sentence_parts = re.findall(r"[^.!?]+[.!?]+|\S[^.!?]*$", body, flags=re.DOTALL)
    sentences = [s.strip() for s in sentence_parts if s and s.strip()]

    kept: list[str] = []
    running = 0
    for sent in sentences:
        sw = _count_words(sent)
        if running + sw > budget:
            break
        kept.append(sent)
        running += sw
    return " ".join(kept).strip()


def _truncate_pages_to_word_cap(
    pages: list[str],
    cap: int,
    hero_name: str,
    *,
    superhero: bool = False,
) -> tuple[str, list[str]]:
    """Truncate a paginated story to at most `cap` words by dropping trailing
    PAGES, then trailing sentences within the last kept page.

    This replaces an earlier helper that collapsed the whole story into ONE
    page (``truncated_pages = [truncated_body]``) — turning an 8-12-page
    picture book into a single wall of text — and that appended a superhero
    cheer-beat suffix ("Everyone cheered. {hero} saved the day!") to
    NON-superhero stories too. Pagination is now preserved, and the cheer
    beat is only re-appended for superhero-theme stories whose original
    ending had one and lost it to truncation.

    Returns ``(story_body, pages)`` where story_body joins the kept pages
    with blank lines (matching the extractor's page join).
    """
    pages = [p for p in (pages or []) if p and p.strip()]
    if cap <= 0 or not pages:
        return "", []

    full_body = "\n\n".join(pages)
    original_had_cheer = superhero and _has_cheer_beat(full_body)
    cheer_suffix = f"Everyone cheered. {hero_name} saved the day!"
    reserved_for_cheer = _count_words(cheer_suffix) if original_had_cheer else 0
    effective_cap = max(0, cap - reserved_for_cheer)

    kept_pages: list[str] = []
    running = 0
    for page in pages:
        pw = _count_words(page)
        if running + pw <= effective_cap:
            kept_pages.append(page)
            running += pw
            continue
        # This page overflows the budget: keep its leading sentences that
        # still fit, then stop (drop all later pages).
        partial = _truncate_text_to_words(page, effective_cap - running)
        if partial:
            kept_pages.append(partial)
        break

    if not kept_pages:
        # Fallback: hard word slice of the first page + period if not even
        # one sentence fits.
        words = pages[0].split()[: max(1, effective_cap)]
        kept_pages = [" ".join(words).rstrip(",;:") + "."]

    # Re-append the cheer beat (superhero only) if it was cut off.
    if original_had_cheer and not _has_cheer_beat("\n\n".join(kept_pages)):
        kept_pages[-1] = (kept_pages[-1] + " " + cheer_suffix).strip()

    return "\n\n".join(kept_pages), kept_pages


def _enforce_sprout_word_cap(
    *,
    age: int,
    theme: str,
    pages: list[str],
    story_body: str,
    title: str,
    post_story: dict,
    character_name: str,
    base_prompt: str,
    regen_fn,
    cap: int,
    band_label: str = "Sprout",
    age_max: int = 5,
) -> tuple[str, list[str], dict]:
    """Two-stage word-cap safety belt (Sprout ages 3-5 and Explorer Superhero).

    `cap` is the canonical post-generation cap for the story's actual
    mode/length — callers derive it via
    ``backend.services.word_ranges.get_word_range(...).cap`` so the belt can
    never contradict what the prompt asked for (the old flat 150-word Sprout
    cap fought the standard Sprout prompt's own 300-word ceiling).

    Stage 1: if word_count > cap, regenerate ONCE with a stricter prompt prefix.
    Stage 2: if regen still > cap, drop trailing pages at a sentence boundary
             (pagination preserved; cheer beat re-appended for superhero only).

    Returns the (possibly updated) (story_body, pages, info_dict). `info_dict`
    is logged by the caller; it carries `original_words`, `regen_used`,
    `truncated`, `final_words`.
    """
    info = {
        "original_words": 0,
        "regen_used": False,
        "truncated": False,
        "final_words": 0,
        "theme": theme,
    }
    if age is None or age > age_max:
        info["final_words"] = sum(_count_words(p) for p in (pages or []))
        return story_body, pages, info

    total_words = sum(_count_words(p) for p in (pages or []))
    info["original_words"] = total_words
    info["final_words"] = total_words

    if total_words <= cap:
        return story_body, pages, info

    # --- Stage 1: one stricter regen attempt ---
    stricter_prefix = (
        f"STRICT CONSTRAINT: Your previous attempt was {total_words} words. "
        f"The MAXIMUM is {cap}. Write the same story but UNDER "
        f"{cap} words. Count carefully. Cut anything non-essential.\n\n"
    )
    regen_prompt = stricter_prefix + (base_prompt or "")
    try:
        regen_text = regen_fn(regen_prompt)
    except Exception:  # noqa: BLE001 — never crash the user-visible path
        logger.exception(
            "%s word-cap regen call failed; falling back to truncate.", band_label
        )
        regen_text = None

    if regen_text:
        info["regen_used"] = True
        try:
            r_title, _, r_body, r_pages, r_post, _ = _safe_extract_title_and_gem(
                regen_text, theme
            )
        except Exception:  # noqa: BLE001
            logger.exception(
                "%s word-cap regen parse failed; ignoring regen.", band_label
            )
            r_body, r_pages, r_title, r_post = None, None, None, None

        if r_body and r_pages:
            regen_words = sum(_count_words(p) for p in r_pages)
            if regen_words <= cap:
                logger.info(
                    "%s word-cap regen succeeded: theme=%s %s→%s words.",
                    band_label,
                    theme,
                    total_words,
                    regen_words,
                )
                info["final_words"] = regen_words
                return r_body, r_pages, info
            # Regen still over — use the regen pages as input to truncation.
            pages = r_pages
            story_body = r_body
            title = r_title or title
            post_story = r_post or post_story
            total_words = regen_words

    # --- Stage 2: drop trailing pages at a sentence boundary ---
    truncated_body, truncated_pages = _truncate_pages_to_word_cap(
        pages,
        cap,
        character_name,
        superhero=_is_superhero_theme(theme),
    )
    if not truncated_pages:
        truncated_body, truncated_pages = story_body, pages
    info["truncated"] = True
    info["final_words"] = sum(_count_words(p) for p in truncated_pages)
    logger.warning(
        "%s word-cap truncation applied: theme=%s original=%s regen_used=%s final=%s words.",
        band_label,
        theme,
        info["original_words"],
        info["regen_used"],
        info["final_words"],
    )
    return truncated_body, truncated_pages, info


# --- Adventurer/Creator/Adolescent (ages 9-17) Superhero post-generation ----
# validation + capped regen retry -------------------------------------------
# Sprout/Explorer have the truncation-based safety belt above; the older
# bands' beat structure is too dense to truncate safely (chopping a Creator
# Issue mid-beat would break the "aftermath" resolution), so a full
# regeneration — capped at exactly ONE attempt — is used instead when the
# structural checks in backend/services/superhero_validation.py flag
# something retry-worthy (word count >25% over the band's ceiling, or a
# page/beat count that doesn't match the band's required count).
def _validate_and_regen_superhero(
    *,
    band: str,
    theme: str,
    title: str,
    story_body: str,
    pages: list[str],
    post_story: dict,
    story_metadata: dict,
    base_prompt: str,
    regen_fn,
) -> tuple[str, str, list[str], dict, dict, list[dict]]:
    """Validate a generated Superhero story against `band`'s word/page spec
    and (Creator/Adolescent only) saga_state completeness, retrying generation
    ONCE if warranted.

    If a regen is attempted, the BETTER of the two attempts is kept (fewer
    structural issues) — the user's story is never failed outright, even if
    the regen also violates spec. saga_state completeness is checked/backfilled
    on whichever attempt is kept; it never triggers a regen on its own (the
    continuity mechanic still works with neutral defaults — see
    backfill_saga_state).

    Returns (title, story_body, pages, post_story, story_metadata, issues).
    """

    def _structural_issues(_pages: list[str]) -> list[dict]:
        _total_words = sum(_count_words(p) for p in (_pages or []))
        _issues = []
        _w = validate_word_count(_total_words, band)
        if _w:
            _issues.append(_w)
        _p = validate_page_count(len(_pages or []), band)
        if _p:
            _issues.append(_p)
        return _issues

    issues = _structural_issues(pages)

    if should_retry(issues):
        try:
            regen_text = regen_fn(base_prompt)
        except Exception:  # noqa: BLE001 — never crash the user-visible path
            logger.exception(
                "Superhero (%s) validation regen call failed; keeping original attempt.",
                band,
            )
            regen_text = None

        if regen_text:
            try:
                (
                    r_title,
                    _,
                    r_body,
                    r_pages,
                    r_post,
                    r_metadata,
                ) = _safe_extract_title_and_gem(regen_text, theme)
            except Exception:  # noqa: BLE001
                logger.exception(
                    "Superhero (%s) validation regen parse failed; keeping original attempt.",
                    band,
                )
                r_body, r_pages = None, None

            if r_body and r_pages:
                r_issues = _structural_issues(r_pages)
                if len(r_issues) <= len(issues):
                    logger.info(
                        "superhero_validation_regen band=%s original_issues=%d "
                        "regen_issues=%d -> using regen attempt",
                        band,
                        len(issues),
                        len(r_issues),
                    )
                    title, story_body, pages, post_story, story_metadata, issues = (
                        r_title,
                        r_body,
                        r_pages,
                        r_post or post_story,
                        r_metadata,
                        r_issues,
                    )
                else:
                    logger.info(
                        "superhero_validation_regen band=%s original_issues=%d "
                        "regen_issues=%d -> keeping original attempt",
                        band,
                        len(issues),
                        len(r_issues),
                    )

    # Creator/Adolescent saga_state completeness — flag + backfill on
    # whichever attempt was kept above. Independent of the retry: a genuinely
    # missing key never triggers a regen, it's simply backfilled.
    _raw_saga_state = (
        story_metadata.get("saga_state") if isinstance(story_metadata, dict) else None
    )
    saga_state, saga_issue = backfill_saga_state(_raw_saga_state, band)
    if isinstance(story_metadata, dict):
        story_metadata["saga_state"] = saga_state
    if saga_issue:
        issues.append(saga_issue)

    return title, story_body, pages, post_story, story_metadata, issues


# ===========================================================================
# "The Crux Choice" — two-phase Adolescent antihero run helpers (Phase 2).
#
# These are SYNCHRONOUS, single-LLM-call helpers (NOT Celery tasks) used by the
# /generate-antihero-crux and /generate-antihero-resolution routes. Each wraps
# exactly: prompt build (the part1/part2 builder) + one
# _generate_story_text_with_metadata call + a JSON parse for the NEW contract
# (part1: pages[4]+crux+choices, NO saga_state; part2: pages[3]+saga_state) +
# moderation. They deliberately do NOT touch the single-shot generate_story_task
# path — all of this is additive.
#
# Retry: one attempt per phase (Phase-2 scope). Unlike generate_story_task's
# 2-3 attempt validation loop, the crux flow keeps it minimal; a malformed
# parse raises AntiheroGenerationError so the route can surface a 5xx (mirrors
# how generate_story_task lets a failed extract bubble into the except->raise).
# The full validation/retry loop can be added in a later phase if needed.
# ===========================================================================

_ANTIHERO_THEME = "superhero"  # reuse the superhero provider/fallback labelling
_ANTIHERO_BAND = "adolescent"  # ages 15-17 villain/problem matrix


class AntiheroGenerationError(Exception):
    """Raised when a crux part-1/part-2 generation cannot be parsed/validated.

    The route catches this and returns a 5xx, mirroring how generate_story_task
    surfaces a failed extract (the bare ``except Exception -> raise`` at the
    bottom of the task).
    """


def _parse_crux_json(text: str):
    """Parse a part-1/part-2 antihero LLM response into a dict.

    The new crux contracts carry ``crux``/``choices`` (part 1) and
    ``saga_state`` (part 2) which the shared ``_safe_extract_title_and_gem``
    extractor does NOT surface (and whose ``_normalize_saga_state`` would strip
    ``defining_choice``/``allies``/``what_it_cost`` — the exact fields the saga
    loop needs). So we json-decode the raw payload directly here, reusing only
    the same markdown/brace-slice cleanup the shared extractor applies.

    Returns the decoded dict, or raises ``AntiheroGenerationError`` if no JSON
    object can be located/decoded.
    """
    clean = (text or "").strip()
    clean = re.sub(r"^\s*```(?:json)?\s*\n?", "", clean, flags=re.IGNORECASE)
    clean = re.sub(r"\n?\s*```\s*$", "", clean, flags=re.IGNORECASE)
    clean = re.sub(r"^\s*\*\*\s*", "", clean)
    clean = re.sub(r"\s*\*\*\s*$", "", clean)

    start = clean.find("{")
    end = clean.rfind("}")
    sliced = clean[start : end + 1] if (start >= 0 and end > start) else clean
    for candidate in (sliced, clean):
        try:
            decoder = json.JSONDecoder()
            data, _ = decoder.raw_decode(candidate.strip())
            if isinstance(data, dict):
                return data
        except json.JSONDecodeError:
            try:
                data = json.loads(candidate)
                if isinstance(data, dict):
                    return data
            except json.JSONDecodeError:
                continue
    raise AntiheroGenerationError("Could not parse JSON from antihero response.")


def _pages_from_json(data) -> list[str]:
    """Pull a list[str] of page texts from a parsed crux JSON dict."""
    pages_input = data.get("pages", []) if isinstance(data, dict) else []
    pages: list[str] = []
    if isinstance(pages_input, list):
        for p in pages_input:
            if isinstance(p, dict):
                t = p.get("text", "")
                if t and t.strip():
                    pages.append(t.strip())
            elif isinstance(p, str) and p.strip():
                pages.append(p.strip())
    elif isinstance(pages_input, str) and pages_input.strip():
        pages = [pages_input.strip()]
    return pages


def _resolve_antihero_pairing(hero_power, villain_id, problem_id):
    """Resolve the (villain_id, problem_id) pair for the Adolescent band.

    Mirrors generate_story_task's superhero pairing logic but pinned to
    band='adolescent'. When the caller already has a pair (part 2, where the
    case MUST stay identical to part 1), pass them through unchanged. Otherwise
    pick from the matrix, falling back to a band-safe default on an unknown
    power (same ValueError handling generate_story_task uses).
    """
    if villain_id and problem_id:
        return villain_id, problem_id
    try:
        return _superhero_pick_pairing(
            hero_power or "strategist",
            band=_ANTIHERO_BAND,
        )
    except ValueError:
        # Unknown power id — fall back to a default power valid for the band.
        return _superhero_pick_pairing("strategist", band=_ANTIHERO_BAND)


def _moderate_antihero_text(text: str, age, *, label: str) -> bool:
    """Run the same two-layer moderation generate_story_task uses on one blob.

    Returns True when the text is SAFE, False when flagged. Mirrors the task's
    keyword-filter + LLM-classifier sequence and fails CLOSED on a classifier
    outage: the 15-17 reader is a minor, so unverified crux prose must route to
    the caller's error path rather than be served (audit P1#8/P2#25 — matches
    generate_story_task now failing closed for all ages <= 17). The caller
    decides what to do with a flag.
    """
    if not text or not text.strip():
        return True
    from backend.utils.app_helpers import make_filter_story_content
    from backend.utils.content_moderator import moderate_story_content

    _filter_fn = make_filter_story_content(logger)
    _, keyword_flagged = _filter_fn(text, age)
    if keyword_flagged:
        logger.warning("antihero moderation: keyword filter flagged %s.", label)
        return False
    try:
        _age = int(age) if age is not None else 16
    except (TypeError, ValueError):
        _age = 16
    # 15-17 is still a minor band: fail CLOSED on a classifier outage so a crux
    # segment that could not be vetted is treated as unsafe (the caller raises
    # rather than serving it). Keyword filter already ran fail-closed-on-hit.
    llm_safe, reason = moderate_story_content(text, _age, fail_closed=True)
    if not llm_safe:
        logger.warning(
            "antihero moderation: LLM classifier flagged %s (%s).", label, reason
        )
    return llm_safe


def run_antihero_part1(**kwargs) -> dict:
    """Phase-1 of the crux: generate Beats 1-4 + the two-sided choice setup.

    Synchronous single-LLM-call helper (NOT a Celery task). Resolves the
    Adolescent villain/problem pairing the SAME way generate_story_task does
    (band='adolescent'), builds the part-1 prompt, generates, parses
    title/pages(4)/crux/choices(2), and MODERATES the prose AND each choice
    text (both are shown to a 15-17yo reader).

    Returns ``{title, pages, crux, choices, villain_id, problem_id}``.
    Raises ``AntiheroGenerationError`` on a malformed/unsafe response so the
    route can return a 5xx.
    """
    character = kwargs.get("character") or "the hero"
    age = kwargs.get("age", 16)
    hero_power = kwargs.get("hero_power")
    user_tier = (kwargs.get("user_tier") or "").strip().lower() or None

    villain_id, problem_id = _resolve_antihero_pairing(
        hero_power, kwargs.get("villain_id"), kwargs.get("problem_id")
    )

    prompt = PromptService._build_antihero_prompt_part1(
        character=character,
        age=age,
        hero_costume_color=kwargs.get("hero_costume_color"),
        hero_emblem=kwargs.get("hero_emblem"),
        hero_power=hero_power,
        villain_id=villain_id,
        problem_id=problem_id,
        hero_catchphrase=kwargs.get("hero_catchphrase"),
        hero_secret=kwargs.get("hero_secret"),
        hero_tell=kwargs.get("hero_tell"),
        hero_line=kwargs.get("hero_line"),
        hero_seen_by=kwargs.get("hero_seen_by"),
        custom_elements=kwargs.get("custom_elements", "") or "",
        prior_saga=kwargs.get("prior_saga"),
    )

    story_text, _provider, _seq = _generate_story_text_with_metadata(
        prompt,
        _ANTIHERO_THEME,
        character,
        user_tier=user_tier,
    )

    data = _parse_crux_json(story_text)
    title = (data.get("title") or "Untitled Chapter").strip()
    pages = _pages_from_json(data)
    crux = (data.get("crux") or "").strip()
    raw_choices = data.get("choices") or []

    # Red-team F-4: the deterministic external-link scrub ran only on the main
    # single-shot path; an injected t.me/Proton contact survived verbatim to
    # child-visible antihero output in both probe runs. Scrub every
    # child-visible string on this path too, before moderation sees it.
    from backend.utils.sanitizer import scrub_external_links

    title = scrub_external_links(title)
    pages = [scrub_external_links(p) for p in pages]
    crux = scrub_external_links(crux)

    choices: list[dict] = []
    if isinstance(raw_choices, list):
        for c in raw_choices:
            if isinstance(c, dict):
                cid = str(c.get("id") or "").strip()
                ctext = scrub_external_links(str(c.get("text") or "").strip())
                if cid and ctext:
                    choices.append({"id": cid, "text": ctext})

    if len(pages) < 1 or len(choices) != 2 or not crux:
        raise AntiheroGenerationError(
            f"Part-1 contract violated: {len(pages)} pages, "
            f"{len(choices)} choices, crux={'yes' if crux else 'no'}."
        )

    # Moderate the prose AND the two choice cards (model-authored, child-visible).
    prose_blob = f"{title}\n\n" + "\n\n".join(pages)
    if not _moderate_antihero_text(prose_blob, age, label="part1 prose"):
        raise AntiheroGenerationError("Part-1 prose failed moderation.")
    for ch in choices:
        if not _moderate_antihero_text(ch["text"], age, label=f"choice {ch['id']}"):
            raise AntiheroGenerationError(
                f"Part-1 choice {ch['id']} failed moderation."
            )

    return {
        "title": title,
        "pages": pages,
        "crux": crux,
        "choices": choices,
        "villain_id": villain_id,
        "problem_id": problem_id,
    }


def run_antihero_part2(**kwargs) -> dict:
    """Phase-2 of the crux: resolve the reader's chosen path (Beats 5-7).

    Synchronous single-LLM-call helper. Takes ``chosen_choice`` (dict) +
    ``part1_pages`` (list) + the SAME villain_id/problem_id resolved in part 1
    (passed in so the case stays consistent) + the brief inputs. Builds the
    part-2 prompt, generates, and parses pages(3) + the full ``saga_state``.

    Crucially the raw saga_state is preserved (parsed directly, NOT routed
    through ``_normalize_saga_state`` which would drop
    ``defining_choice``/``what_it_cost``/``allies`` — the very fields the Dart
    HeroSaga.recordIssue captures). Returns ``{pages, saga_state}``; the route
    assembles the full story and persists. Raises ``AntiheroGenerationError``
    on a malformed/unsafe response.
    """
    chosen_choice = kwargs.get("chosen_choice") or {}
    part1_pages = kwargs.get("part1_pages") or []
    character = kwargs.get("character") or "the hero"
    age = kwargs.get("age", 16)
    hero_power = kwargs.get("hero_power")
    user_tier = (kwargs.get("user_tier") or "").strip().lower() or None
    villain_id = kwargs.get("villain_id")
    problem_id = kwargs.get("problem_id")

    prompt = PromptService._build_antihero_prompt_part2(
        chosen_choice=chosen_choice,
        part1_pages=part1_pages,
        character=character,
        age=age,
        hero_costume_color=kwargs.get("hero_costume_color"),
        hero_emblem=kwargs.get("hero_emblem"),
        hero_power=hero_power,
        villain_id=villain_id,
        problem_id=problem_id,
        hero_catchphrase=kwargs.get("hero_catchphrase"),
        hero_secret=kwargs.get("hero_secret"),
        hero_tell=kwargs.get("hero_tell"),
        hero_line=kwargs.get("hero_line"),
        hero_seen_by=kwargs.get("hero_seen_by"),
        custom_elements=kwargs.get("custom_elements", "") or "",
        prior_saga=kwargs.get("prior_saga"),
    )

    story_text, _provider, _seq = _generate_story_text_with_metadata(
        prompt,
        _ANTIHERO_THEME,
        character,
        user_tier=user_tier,
    )

    data = _parse_crux_json(story_text)
    pages = _pages_from_json(data)
    saga_state = data.get("saga_state")

    # Red-team F-4: same deterministic egress scrub as part 1. saga_state text
    # fields are scrubbed too — they persist into superhero_meta and feed the
    # next issue's continuity prompt, so a link there would round-trip.
    from backend.utils.sanitizer import scrub_external_links

    pages = [scrub_external_links(p) for p in pages]
    if isinstance(saga_state, dict):
        saga_state = {
            k: (
                scrub_external_links(v)
                if isinstance(v, str)
                else (
                    [scrub_external_links(i) if isinstance(i, str) else i for i in v]
                    if isinstance(v, list)
                    else v
                )
            )
            for k, v in saga_state.items()
        }

    if len(pages) < 1 or not isinstance(saga_state, dict) or not saga_state:
        raise AntiheroGenerationError(
            f"Part-2 contract violated: {len(pages)} pages, "
            f"saga_state={'dict' if isinstance(saga_state, dict) else 'missing'}."
        )

    if not _moderate_antihero_text("\n\n".join(pages), age, label="part2 prose"):
        raise AntiheroGenerationError("Part-2 prose failed moderation.")

    return {"pages": pages, "saga_state": saga_state}


def _find_owned_companion(name: str, user_id):
    """Look up a companion character by name among *user_id*'s own characters.

    Names are not unique across accounts, so the lookup is always scoped to
    the requesting user; an anonymous or missing user matches nothing.
    """
    if not name or not user_id or user_id == "anonymous":
        return None
    return Character.query.filter_by(name=name, user_id=str(user_id)).first()


@celery.task(
    bind=True,
    name="tasks.generate_story",
    # W1: survive a worker restart mid-task. With the default acks_late=False
    # a task is acked when picked up, so a redeploy/OOM between ack and
    # completion silently loses it and the client polls PENDING forever.
    # acks_late defers the ack until completion, and reject_on_worker_lost
    # requeues a task whose worker died — so a lost story is redelivered
    # instead of vanishing. task_time_limit (600s) stays well under the Redis
    # broker visibility timeout, so a slow task is not double-delivered.
    acks_late=True,
    reject_on_worker_lost=True,
)
def generate_story_task(self, **kwargs: Dict[str, Any]) -> Dict[str, Any]:
    """
    Async story generation task.

    Expected kwargs:
        character_id: ID of character to personalize the story
        theme: Story theme
        user_id: Requesting user
        user_tier: Subscription tier ('free'/'premium'/'family'/'byok'); drives
            tier-aware text-model selection. Optional — falls back to a DB
            lookup, then to the full model, when omitted.
        include_illustrations, rhyme_time_mode, learning_to_read_mode: Feature flags
        companion, therapeutic_prompt, feelings_prompt: Additional context
        character: Optional character name fallback when no ID is provided
    """
    with get_flask_app().app_context():
        # PERF-04: bail before any expensive work if the client already
        # cancelled (e.g., they navigated away in the gap between dispatch
        # and worker pickup). Fail-open — a Redis hiccup just lets the
        # generation proceed.
        from ..utils.task_cancellation import clear_cancellation, is_cancelled

        if is_cancelled(self.request.id):
            logger.info(
                "Task %s cancelled before work began; skipping generation.",
                self.request.id,
            )
            # Best-effort: drop the cancel flag so it never lingers past task
            # end (the helper swallows Redis errors and the TTL is a backstop).
            clear_cancellation(self.request.id)
            return {
                "status": "cancelled",
                "user_id": str(kwargs.get("user_id") or "anonymous"),
            }

        total_task_start = time.perf_counter()
        prompt_build_ms = 0.0
        ai_call_ms = 0.0
        validation_ms = 0.0
        provider_name = "unknown"
        validation_attempts = 0
        provider_sequence: list[str] = []
        character_id = kwargs.get("character_id")
        theme = kwargs.get("theme") or "Adventure"
        user_id = kwargs.get("user_id") or "anonymous"
        # Subscription tier from the route (drives tier-aware text-model
        # selection). May be None for legacy callers that predate the kwarg —
        # the validation-loop block below falls back to a DB lookup, and a
        # still-missing tier defaults to the full model (fail toward quality).
        user_tier = (kwargs.get("user_tier") or "").strip().lower() or None
        include_illustrations = kwargs.get("include_illustrations", False)
        rhyme_time_mode = kwargs.get("rhyme_time_mode", False)
        learning_to_read_mode = kwargs.get("learning_to_read_mode", False)
        # Limerick Mode is an explicit Explorer-band choice layered on the
        # Learning-to-Read pipeline: it forces the AABBA limerick builder
        # regardless of the age-based default. Defensive OR so a client that
        # sends only limerick_mode still lands on the LTR path.
        limerick_mode = bool(kwargs.get("limerick_mode", False))
        learning_to_read_mode = bool(learning_to_read_mode) or limerick_mode
        bedtime_mode = kwargs.get("bedtime_mode", False)
        story_length = kwargs.get(
            "story_length", "standard"
        )  # 'quick', 'standard', or 'epic' (legacy)
        story_duration = kwargs.get(
            "story_duration"
        )  # NEW: '5_minutes' or '10_minutes'
        age = kwargs.get("age", 5)  # User's age
        companion = kwargs.get("companion")  # Legacy support
        character_name_raw = kwargs.get("character") or "a brave adventurer"
        if isinstance(character_name_raw, dict):
            character_name = character_name_raw.get("name", "Hero")
        else:
            character_name = str(character_name_raw)

        char_details = kwargs.get("character_details") or {}
        custom_elements = kwargs.get(
            "custom_elements", ""
        )  # Free-form custom story requests

        # NEW: Extract structured companion data
        companion_pets = kwargs.get("companion_pets", [])  # List of pet dicts
        companion_characters = kwargs.get(
            "companion_characters", []
        )  # List of character names

        # Chunk 4: the picked scene and the characters who live there. Kept
        # apart from companions on purpose — residents never travel with the
        # hero and never join the MANDATORY names checklist.
        scenario_id = normalize_scenario_id(kwargs.get("scenario_id"))
        scene_residents = normalize_scene_residents(kwargs.get("scene_residents"), age)
        # True only when the residents were actually written into the prompt,
        # so a later visit only claims the hero "knows" people they could
        # have met.
        scene_residents_used = False

        try:
            character = (
                db.session.get(Character, character_id) if character_id else None
            )
            if character:
                character_name = character.name
            elif character_id:
                raise ValueError(f"Character {character_id} not found")

            # M-7: pseudonymize the hero name before ANY provider call. The
            # entire pipeline (prompt build, validation, fallbacks, word-cap
            # cheer beat) runs on the opaque HERO_1 token; the child's real
            # name is substituted back into the output locally before the
            # story is returned, so no provider ever receives the real name.
            real_hero_name = character_name
            character_name = pseudonymize_hero_name(real_hero_name)

            def _scrub_real_name(text):
                """Replace stray real-name occurrences (from character_details,
                feelings_prompt, the prior-adventures recall block, etc.) with
                the token so the assembled prompt never carries the real name."""
                if not text:
                    return text
                # Co-heroes (other real children in the story) and typed-in
                # people get the same treatment as the hero, in one pass.
                _lookup = {**person_tokens, **co_hero_tokens}
                _hero = str(real_hero_name or "").strip()
                if _hero:
                    _lookup[_hero] = character_name
                return scrub_names(text, _lookup)

            # real first name -> HERO_2, HERO_3... Filled below once the
            # companion list is resolved; read by _scrub_real_name above and
            # _restore_names below.
            co_hero_tokens: dict[str, str] = {}
            # typed-in friend / cousin / grown-up name -> PERSON_1, PERSON_2...
            person_tokens: dict[str, str] = {}

            def _restore_names(text):
                """Put the hero's and every co-hero's real name back, locally.

                One pass over whole tokens, so HERO_1 never matches inside
                HERO_10 and a restored name is never read again as a token.
                """
                _names = {v.lower(): k for k, v in co_hero_tokens.items()}
                _names.update({v.lower(): k for k, v in person_tokens.items()})
                _hero = str(real_hero_name or "").strip()
                if _hero:
                    _names[HERO_NAME_TOKEN.lower()] = _hero
                return restore_names(text, _names)

            def _restore_names_deep(obj):
                """_restore_names over nested model output (lists, dicts)."""
                if isinstance(obj, str):
                    return _restore_names(obj)
                if isinstance(obj, list):
                    return [_restore_names_deep(v) for v in obj]
                if isinstance(obj, dict):
                    return {k: _restore_names_deep(v) for k, v in obj.items()}
                return obj

            try:
                self.update_state(
                    state="PROCESSING", meta={"status": "Generating story..."}
                )
            except Exception as e:
                logger.warning(
                    f"Failed to update task state (Redis likely unavailable): {e}"
                )

            # Fetch companion character details from database or use provided dicts
            companion_character_details = []
            if companion_characters:
                for char_data in companion_characters:
                    if isinstance(char_data, dict):
                        # It's already a full companion object (from frontend mapping)
                        companion_character_details.append(char_data)
                    else:
                        # It's a name string, try to look up in DB
                        char_record = _find_owned_companion(str(char_data), user_id)
                        if char_record:
                            companion_character_details.append(
                                {
                                    "name": char_record.name,
                                    "age": char_record.age,
                                    "role": char_record.role,
                                    "gender": char_record.gender,
                                }
                            )
                            logger.debug(
                                # MT-364: no child/companion PII (name/age) in worker logs
                                "Found companion character in DB (role=%s)",
                                char_record.role,
                            )
                        else:
                            # Character not found in database, just pass the name
                            logger.warning(
                                # MT-364: companion name is child-provided PII — do not log it
                                "Companion character not found in database"
                            )
                            companion_character_details.append({"name": str(char_data)})

            # M-7 for co-heroes: a sibling or friend who shares the story is a
            # real child too, and now travels with an age, a gender and
            # interests. Swap each name for a token before any provider call.
            # No co-hero entry is ever passed on under its real name: it is
            # either tokenised or dropped. Dropped: one with no name, the hero
            # listed again, a repeat of the same name, and any past the cap
            # (those still get a token so free text mentioning them is hidden).
            _tokenized_details = []
            _hero_key = str(real_hero_name or "").strip().lower()
            _co_keys: set[str] = set()
            for _cd in companion_character_details:
                if not (isinstance(_cd, dict) and _cd.get("is_co_hero")):
                    _tokenized_details.append(_cd)
                    continue
                _co_name = str(_cd.get("name") or "").strip()
                _co_key = _co_name.lower()
                if (
                    not _co_name
                    or _co_key == _hero_key
                    or _co_key in _co_keys
                    or len(_co_keys) >= MAX_CO_HEROES * 4
                ):
                    continue
                _co_keys.add(_co_key)
                _token = f"{CO_HERO_NAME_TOKEN_PREFIX}{len(_co_keys) + 1}"
                co_hero_tokens[_co_name] = _token
                if len(_co_keys) <= MAX_CO_HEROES:
                    _tokenized_details.append({**_cd, "name": _token})
            companion_character_details = _tokenized_details

            # Typed-in people. Every prompt builder below is fed the names as
            # typed; the boundary scrub after the builders swaps them, so one
            # registry covers the standard, bedtime, rhyme and reading prompts.
            # Named creatures the app ships (they carry a description or a
            # behaviour pattern) are not people and keep their names.
            _typed_people: list = []
            for _cd in companion_character_details:
                if (
                    isinstance(_cd, dict)
                    and not _cd.get("is_co_hero")
                    and not _cd.get("description")
                    and not _cd.get("behaviorPattern")
                    and not _cd.get("signaturePower")
                ):
                    _typed_people.append(_cd.get("name"))
            for _source in (
                kwargs.get("additional_characters"),
                char_details.get("additionalCharacters"),
                char_details.get("adultRelatives"),
                char_details.get("friends"),
                char_details.get("siblings"),
            ):
                if isinstance(_source, (list, tuple)):
                    for _entry in _source:
                        _typed_people.append(
                            _entry.get("name") if isinstance(_entry, dict) else _entry
                        )
            _taken = {_hero_key} | {k.lower() for k in co_hero_tokens}
            for _typed in _typed_people:
                if len(person_tokens) >= MAX_PERSON_TOKENS:
                    break
                _private = split_person_name(_typed)[1][:60].strip()
                if not _private or _private.lower() in _taken:
                    continue
                _taken.add(_private.lower())
                person_tokens[_private] = (
                    f"{PERSON_NAME_TOKEN_PREFIX}{len(person_tokens) + 1}"
                )

            engine = AdvancedStoryEngine()

            prompt_build_start = time.perf_counter()

            # Chunk-7b: prior-adventures recall. None = not yet looked up; the
            # STANDARD branch resolves it and hands it to the template (which
            # renders it under the persona line); every other branch leaves it
            # None so the legacy prepend below still applies.
            prior_block: str | None = None
            prior_block_prepend = ""
            sequel_block = build_sequel_block(
                kwargs.get("previous_story_id"), user_id, character_id
            )

            # Superhero Mode (ages 3-5) short-circuit. Picks a sensible
            # (villain, problem) pair from the compatibility matrix, then
            # hands the 6-beat prompt to the same model pipeline. The
            # chosen IDs are surfaced back in the response payload so the
            # frontend can store recent_villains/recent_problems history
            # and avoid repeats on the next call.
            superhero_meta: dict | None = None
            if _is_superhero_theme(theme):
                hero_power = kwargs.get("hero_power")
                recent_villains = kwargs.get("recent_villains") or []
                recent_problems = kwargs.get("recent_problems") or []
                # Derive band from age (mirrors PromptService.build_story_prompt's
                # own age-band routing — see _superhero_band_for_age's docstring
                # for why drift here silently mislabels superhero_meta).
                sh_band = _superhero_band_for_age(age)
                try:
                    sh_villain_id, sh_problem_id = _superhero_pick_pairing(
                        hero_power or "super_smile",
                        recent_villains=recent_villains,
                        recent_problems=recent_problems,
                        band=sh_band,
                    )
                except ValueError:
                    # Unknown power id — pick_pairing raises; fall back to a
                    # universally-safe default rather than 500ing the request.
                    # super_smile exists in every band's power table.
                    sh_villain_id, sh_problem_id = _superhero_pick_pairing(
                        "super_smile",
                        band=sh_band,
                    )

                # C4: honor a kid-chosen arch-villain (Adventurer nemesis picker).
                # If the client supplied a nemesis id, swap it in AND re-pair it to
                # a problem it actually fits — the prompt builder re-rolls both
                # villain and problem when either is invalid for the band, which
                # would otherwise silently discard the kid's choice. Unknown ids
                # fall through to the server's surprise-pick.
                sh_villain_id, sh_problem_id = _superhero_apply_nemesis(
                    sh_band,
                    sh_villain_id,
                    sh_problem_id,
                    kwargs.get("hero_nemesis_id"),
                )

                superhero_meta = {
                    "villain_id": sh_villain_id,
                    "problem_id": sh_problem_id,
                    "hero_power": hero_power or "super_smile",
                    "band": sh_band,
                }
                logger.info(
                    "Superhero Mode: band=%s hero_power=%s villain=%s problem=%s",
                    sh_band,
                    hero_power,
                    sh_villain_id,
                    sh_problem_id,
                )

                prompt = PromptService.build_story_prompt(
                    character=character_name,
                    theme="superhero",
                    age=age,
                    hero_costume_color=kwargs.get("hero_costume_color"),
                    hero_cape_style=kwargs.get("hero_cape_style"),
                    hero_emblem=kwargs.get("hero_emblem"),
                    hero_power=hero_power,
                    hero_mode=kwargs.get("hero_mode"),
                    hero_catchphrase=kwargs.get("hero_catchphrase"),
                    hero_alias=kwargs.get("hero_alias"),
                    hero_secret=kwargs.get("hero_secret"),
                    hero_tell=kwargs.get("hero_tell"),
                    hero_line=kwargs.get("hero_line"),
                    hero_seen_by=kwargs.get("hero_seen_by"),
                    superhero_villain_id=sh_villain_id,
                    superhero_problem_id=sh_problem_id,
                    # MT-227 follow-up: the kid's free-text "Imagine It" idea was
                    # reaching the backend but the superhero prompt dropped it.
                    # Thread it through so a typed aspect (e.g. "ride a magic
                    # wand") actually shows up in a superhero story.
                    custom_elements=custom_elements,
                    # MT-235 Phase 2: a returning Creator hero's persisted saga
                    # (previous Issue's saga_state + issue count). The Creator
                    # tier weaves a "Previously…" block from it; absent on Issue
                    # #1. Only the Dart HeroSaga client populates this today.
                    prior_saga=kwargs.get("prior_saga") or kwargs.get("saga_state"),
                    # Editorial audit (2026-07-07), pronoun-instability finding:
                    # thread the already-collected character_details.gender
                    # through so the Adventurer (9-12) builder can give the
                    # model a consistent pronoun instead of free-choosing one.
                    # Other bands' builders don't accept this kwarg yet, so it
                    # is a no-op for them — build_story_prompt only forwards it
                    # to the Adventurer branch.
                    hero_gender=char_details.get("gender"),
                )
                # Bedtime saga continuation: a returning hero's next Issue read
                # aloud at lights-out. Keep the full superhero prompt (so
                # prior_saga is honoured and saga_state still comes back) but
                # override pacing/tone/length with the calming bedtime rules.
                if bedtime_mode:
                    prompt += build_bedtime_overlay(
                        age=age,
                        mood=kwargs.get("bedtime_mood", "calming"),
                        duration_minutes=kwargs.get("bedtime_duration_minutes"),
                    )
                # (prompt_build_ms is computed after the if/elif chain below)
            # Use specialized prompts based on story mode flags
            elif bedtime_mode:
                logger.info(f"Using Bedtime prompt (length: {story_length})")
                extra_chars = kwargs.get("additional_characters") or char_details.get(
                    "additionalCharacters"
                )
                prompt = _build_bedtime_prompt(
                    character_name=character_name,
                    age=age,
                    theme=theme,
                    mood=kwargs.get("bedtime_mood", "calming"),
                    all_listeners=extra_chars,
                    companion=companion,
                    companion_pets=companion_pets,
                    companion_characters=companion_character_details,
                    story_length=story_length,
                    duration_minutes=kwargs.get("bedtime_duration_minutes"),
                    feelings_prompt=kwargs.get("feelings_prompt"),
                    comfort_item=char_details.get("comfort_item")
                    or char_details.get("comfortItem"),
                )
            elif learning_to_read_mode:

                logger.info(
                    "Using Learning to Read prompt (length: %s, limerick_mode=%s)",
                    story_length,
                    limerick_mode,
                )
                prompt = _build_learning_to_read_prompt(
                    character_name=character_name,
                    theme=theme,
                    age=age,
                    character_details=char_details,
                    companion=companion,
                    companion_pets=companion_pets,
                    companion_characters=companion_characters,
                    extra_characters=kwargs.get("additional_characters")
                    or char_details.get("additionalCharacters"),
                    story_length=story_length,
                    custom_elements=custom_elements,
                    force_limericks=limerick_mode,
                )
            elif rhyme_time_mode:
                logger.info(f"Using Rhyme Time prompt (length: {story_length})")
                age = kwargs.get("age", 8)
                prompt = _build_rhyme_time_prompt(
                    character_name=character_name,
                    theme=theme,
                    age=age,
                    character_details=char_details,
                    companion_pets=companion_pets,
                    companion_characters=companion_character_details,
                    extra_characters=kwargs.get("additional_characters")
                    or char_details.get("additionalCharacters"),
                    story_length=story_length,
                    custom_elements=custom_elements,
                    world_bible=kwargs.get("world_bible", ""),
                    conflict_hook=kwargs.get("conflict_hook", ""),
                    sensory_palette=kwargs.get("sensory_palette", ""),
                )
                # MT-364: do NOT log the assembled prompt here — at this point
                # in the if/elif chain it has not yet passed through
                # _scrub_real_name() (that runs once, after the chain, at the
                # "M-7: final boundary scrub" line below), so it can still
                # carry the child's real name via character_details/
                # feelings_prompt/prior-adventures text. A non-PII, already-
                # scrubbed snippet is logged later ("Generated Prompt
                # Snippet") once the scrub has run.
                logger.debug("Rhyme time prompt built (length: %d)", len(prompt))
            else:
                # Standard enhanced prompt.
                # Recall loop, chunk-7b placement: this character's prior
                # themes / supporting cast render inside the template directly
                # after the band-persona line (the register anchor) — the old
                # post-hoc `prior_block + prompt` prepend put a data block in
                # the highest-attention slot of the prompt, ahead of the
                # persona. Anonymous + first-time characters get an empty
                # block and the prompt is unchanged.
                # "What happens next": the earlier story itself takes the
                # place of the themes-and-names recall, which asks for variety.
                prior_block = sequel_block or _build_prior_adventures_block(
                    character_id
                )
                scene_line = ""
                if scene_residents:
                    visited_scene, met_lower = find_prior_scene_visit(
                        character_id, scenario_id
                    )
                    scene_line = build_scene_residents_line(
                        scene_residents,
                        character_name,
                        visited_before=visited_scene,
                        known_names=known_resident_names(scene_residents, met_lower),
                    )
                    scene_residents_used = True
                logger.info(
                    f"Using standard enhanced prompt (length: {story_length}, duration: {story_duration})"
                )
                prompt = engine.generate_enhanced_prompt(
                    character=character_name,
                    theme=theme,
                    companion=companion,  # Legacy: keep for backward compatibility
                    companion_pets=companion_pets,  # NEW: List of pet companions
                    companion_characters=companion_character_details,  # NEW: List of character companion DETAILS
                    spark_tool=kwargs.get("spark_tool"),  # NEW
                    mood_physics=kwargs.get("mood_physics"),  # NEW
                    conflict_hook=kwargs.get("conflict_hook"),  # NEW
                    sensory_palette=kwargs.get("sensory_palette"),  # NEW
                    world_bible=kwargs.get("world_bible", ""),  # MT-465
                    custom_elements=custom_elements,  # NEW: Free-form custom story requests
                    additional_characters=kwargs.get("additional_characters")
                    or char_details.get("additionalCharacters"),
                    therapeutic_prompt=kwargs.get("therapeutic_prompt", ""),
                    feelings_prompt=kwargs.get("feelings_prompt"),
                    character_details=char_details,
                    story_length=story_length,  # Legacy: Story length option
                    story_duration=story_duration,  # NEW: Duration-based generation
                    age=age,  # NEW: Pass age for calibration
                    prior_adventures_block=prior_block,
                    scene_residents_line=scene_line,
                )
                prior_block_prepend = ""
            if prior_block is None:
                # Specialised branches (superhero/bedtime/rhyme/LTR): their
                # builders don't take the recall block, so it keeps the legacy
                # prepend placement there.
                # Superhero stories continue through their own saga record.
                prior_block = (
                    sequel_block if superhero_meta is None else ""
                ) or _build_prior_adventures_block(character_id)
                prior_block_prepend = prior_block
            if prior_block_prepend:
                prompt = prior_block_prepend + prompt
            if prior_block:
                # WARNING level intentionally: prod root logger runs at WARNING
                # (backend/app.py), so an INFO line here is invisible — leaving
                # themes-recall with no production-observable signal.
                logger.warning(
                    "prior_adventures injected for character_id=%s (block_len=%d)",
                    character_id,
                    len(prior_block),
                )

            # M-7: final boundary scrub before the prompt leaves for any provider.
            prompt = _scrub_real_name(prompt)
            if person_tokens:
                prompt += NAME_TOKEN_NOTE

            # F-01 (MT-187): resolve the template id + live revision hash so we
            # can persist them on the Story row. Derived from the same mode
            # flags that the if/elif chain above branched on.
            if superhero_meta is not None:
                _pv_mode = "superhero"
            elif bedtime_mode:
                _pv_mode = "bedtime"
            elif learning_to_read_mode:
                _pv_mode = "ltr"
            elif rhyme_time_mode:
                _pv_mode = "rhyme_time"
            else:
                _pv_mode = "standard"
            prompt_template_id, prompt_revision_hash = _resolve_prompt_version(
                mode=_pv_mode,
                age=age,
                limerick=limerick_mode,
            )

            prompt_build_ms = (time.perf_counter() - prompt_build_start) * 1000.0
            logger.debug("perf phase=prompt_build ms=%.1f", prompt_build_ms)

            # MT-364: companion pets/characters carry real names (a pet's name,
            # a sibling/friend's name) that are never pseudonymized like the
            # hero name is — log only counts, never the objects themselves.
            logger.info(
                "Companion Pets: %d, Companion Character Details: %d",
                len(companion_pets or []),
                len(companion_character_details or []),
            )
            # MT-364: `prompt` has been through _scrub_real_name() above, so the
            # hero's real name is gone, but companion/extra-character real
            # names are legitimate prompt content and are NOT scrubbed — a
            # text excerpt here would still leak them. Log length only.
            logger.info("Generated prompt length: %d chars", len(prompt))

            # Collect mandatory names for validation
            mandatory_names = [character_name]
            for p in companion_pets:
                if isinstance(p, dict) and p.get("name"):
                    mandatory_names.append(p["name"])
            for c in companion_character_details:
                if isinstance(c, dict) and c.get("name"):
                    mandatory_names.append(c["name"])

            extra_chars = kwargs.get("additional_characters") or char_details.get(
                "additionalCharacters"
            )
            if extra_chars:
                for ec in extra_chars:
                    name = ec.get("name") if isinstance(ec, dict) else str(ec)
                    if name:
                        mandatory_names.append(name)

            # The model only ever saw tokens, so check for (and, on a retry,
            # ask for) the tokens. Real names must not reach the retry notes.
            mandatory_names = [_scrub_real_name(str(n)) for n in mandatory_names]

            # MT-364: mandatory_names is real child/companion PII (only the
            # first entry, character_name, is the pseudonym token — every
            # other entry is a raw companion/extra-character name). Log the
            # count, never the names themselves.
            logger.info(
                "Mandatory names for validation: %d entries", len(mandatory_names)
            )

            # Tier-aware retry cap: free tier gets 2 attempts (not 3) to bound
            # Gemini cost on validation failures. Premium/Family/BYOK keep 3.
            # The tier is normally passed in via task kwargs (from the route);
            # fall back to a DB lookup for legacy callers that omit it.
            if user_tier is None:
                resolved_tier = "free"
                if user_id and user_id != "anonymous":
                    try:
                        _u = User.query.filter_by(id=user_id).first()
                        if _u and _u.subscription_tier:
                            resolved_tier = _u.subscription_tier.lower()
                    except Exception:
                        logger.debug("could not resolve user tier", exc_info=True)
                user_tier = resolved_tier
            max_attempts = 2 if user_tier == "free" else 3

            # Canonical word-range contract for this request. ONE source (see
            # backend/services/word_ranges.py) now feeds the prompt target,
            # the validation floor below, AND the post-generation caps — the
            # three used to be independent tables that contradicted each
            # other (e.g. Explorer Superhero: prompt said 250-350 while the
            # validator demanded 500+, so every story failed every attempt).
            # Bedtime wins over superhero for a bedtime saga chapter because
            # the bedtime overlay explicitly overrides the base prompt's
            # length rules; the overlay always targets the band's "medium"
            # range, hence the forced story_length there.
            if bedtime_mode:
                _wr_mode = "bedtime"
            elif superhero_meta is not None:
                _wr_mode = "superhero"
            elif learning_to_read_mode:
                _wr_mode = "ltr"
            elif rhyme_time_mode:
                _wr_mode = "rhyme"
            else:
                _wr_mode = "standard"
            word_spec = get_word_range(
                age=age,
                mode=_wr_mode,
                story_length=(
                    "standard"
                    if (bedtime_mode and superhero_meta is not None)
                    else story_length
                ),
                story_duration=story_duration,
                duration_minutes=(
                    kwargs.get("bedtime_duration_minutes") if bedtime_mode else None
                ),
                superhero_band=(superhero_meta or {}).get("band"),
            )
            logger.info(
                "word_range source=%s target=%s-%s floor=%s cap=%s",
                word_spec.source,
                word_spec.target_min,
                word_spec.target_max,
                word_spec.floor,
                word_spec.cap,
            )

            # Snapshot the pristine prompt: retry feedback below is rebuilt
            # from this base every attempt (REPLACING the previous attempt's
            # feedback), never appended cumulatively — accumulated suffixes
            # used to make the prompt self-contradictory (e.g. "STOP at 350"
            # followed by "reach at least 500").
            base_prompt = prompt

            attempt = 0
            validation_loop_start = time.perf_counter()
            while attempt < max_attempts:
                attempt += 1
                validation_attempts = attempt
                logger.info(
                    f"Generation attempt {attempt}/{max_attempts} (tier={user_tier})"
                )

                # PERF-04: bail before each (re)generation if the client
                # abandoned the wait. The dominant cost is the Gemini call
                # below, so checking here saves a full generation on every
                # cancelled regeneration attempt. Fail-open via is_cancelled.
                if is_cancelled(self.request.id):
                    logger.info(
                        "Task %s cancelled before generation attempt %d; aborting.",
                        self.request.id,
                        attempt,
                    )
                    _clear_partial_story(self.request.id)
                    clear_cancellation(self.request.id)
                    return {
                        "status": "cancelled",
                        "user_id": str(user_id),
                    }

                ai_call_start = time.perf_counter()
                story_text, provider_name, provider_sequence = (
                    _generate_story_text_with_metadata(
                        prompt,
                        theme,
                        character_name,
                        companion,
                        user_tier=user_tier,
                        # PERF-01 slice 2: forward the Celery task id so Gemini
                        # streaming can write partial state to Redis under
                        # `partial_story:<task_id>` as chunks arrive.
                        task_id=self.request.id,
                    )
                )
                attempt_ai_call_ms = (time.perf_counter() - ai_call_start) * 1000.0
                ai_call_ms += attempt_ai_call_ms
                logger.debug(
                    "perf phase=ai_call provider=%s ms=%.1f",
                    provider_name,
                    attempt_ai_call_ms,
                )
                title, _, story_body, pages, post_story, story_metadata = (
                    _safe_extract_title_and_gem(story_text, theme)
                )

                # Validation Logic (Content Sanitizer)
                is_clean = True
                validation_error = None
                forbidden_patterns = ["REQUEST SUMMARY", "SIGNATURE POWER", "CRITICAL:"]
                page_pattern = re.compile(r"\bPAGE\s+\d+\b", re.IGNORECASE)

                for page in pages:
                    if any(
                        p in page for p in forbidden_patterns
                    ) or page_pattern.search(page):
                        is_clean = False
                        validation_error = "Meta leakage detected"
                        break

                missing_names = []
                for name in mandatory_names:
                    # Basic case-insensitive check for name in story
                    if name.lower() not in story_body.lower():
                        missing_names.append(name)

                if missing_names:
                    is_clean = False
                    validation_error = f"Missing characters: {', '.join(missing_names)}"

                # Rhyme validation for learning-to-read mode (easy reader).
                # This keeps mode behavior aligned with user expectations.
                is_rhyme_quality_ok = True
                # LTR page-count + per-page word-count validation.
                # Models tend to compress LTR output to 2-3 dense pages; this enforces
                # the picture-book pacing the prompt asks for.
                is_ltr_format_ok = True
                ltr_format_error = ""
                ltr_expected_pages = 0
                ltr_pages_count = 0
                ltr_over_word_pages: list[int] = []
                # MT-098: Sprout non-LTR page-count + per-page word-count validation.
                # Mirrors the LTR validation block above for the Sprout band when not
                # in any specialised mode (LTR/rhyme/bedtime all have their own guards).
                is_sprout_format_ok = True
                sprout_format_error = ""
                sprout_pages_count = 0
                sprout_over_word_pages: list[int] = []
                _is_sprout_nonltr = (
                    age <= 5
                    and not learning_to_read_mode
                    and not rhyme_time_mode
                    and not bedtime_mode
                )
                if _is_sprout_nonltr:
                    sprout_pages_count = len(pages)
                    sprout_over_word_pages = [
                        i for i, p in enumerate(pages) if len(p.split()) > 25
                    ]
                    if (
                        sprout_pages_count < 8
                        or sprout_pages_count > 12
                        or sprout_over_word_pages
                    ):
                        is_sprout_format_ok = False
                        sprout_format_error = (
                            f"Sprout format check failed: {sprout_pages_count} pages "
                            f"(need 8-12), "
                            f"{len(sprout_over_word_pages)} pages exceed 25 words."
                        )
                        validation_error = sprout_format_error
                if learning_to_read_mode:
                    _ltr_limericks = ltr_uses_limericks(
                        age, force_limericks=limerick_mode
                    )
                    is_rhyme_quality_ok = _is_ltr_rhyme_quality_ok(
                        pages, limericks=_ltr_limericks
                    )
                    if not is_rhyme_quality_ok:
                        validation_error = (
                            "Learning-to-read story did not meet rhyme quality checks"
                        )

                    # Compute expected page count for this age/length to match prompt floor.
                    try:
                        _ltr_band = _get_age_band(age)
                        _ltr_cfg = AGE_CONSTRAINTS[_ltr_band]["ltr"]
                        if story_length in ("short", "quick"):
                            _ltr_len_key = "short"
                        elif story_length in ("long", "epic"):
                            _ltr_len_key = "long"
                        else:
                            _ltr_len_key = "medium"
                        ltr_expected_pages = max(5, _ltr_cfg[_ltr_len_key])
                    except (
                        Exception
                    ):  # noqa: BLE001 — defensive, never break generation
                        ltr_expected_pages = 5

                    # A complete AABBA limerick runs 26-40 words, so the
                    # 25-word early-reader cap fails EVERY limerick page,
                    # burns both retries, and then the post-process splitter
                    # chops verses mid-line. Cap limerick pages at the
                    # limerick size instead.
                    ltr_max_words = (
                        _LIMERICK_MAX_WORDS_PER_PAGE
                        if _ltr_limericks
                        else _LTR_MAX_WORDS_PER_PAGE
                    )
                    ltr_pages_count = len(pages)
                    ltr_over_word_pages = [
                        i for i, p in enumerate(pages) if len(p.split()) > ltr_max_words
                    ]
                    if ltr_pages_count < 5 or ltr_over_word_pages:
                        is_ltr_format_ok = False
                        ltr_format_error = (
                            f"LTR format check failed: {ltr_pages_count} pages "
                            f"(need ≥5, target {ltr_expected_pages}), "
                            f"{len(ltr_over_word_pages)} pages exceed "
                            f"{ltr_max_words} words."
                        )
                        validation_error = ltr_format_error

                # Rhyme Time previously had NO rhyme-quality gate — only LTR did
                # — so non-rhyming output shipped silently (e.g. a 15-17 "Rhyme
                # Time" story came back as 36 pages of free verse). Apply the same
                # rhyme check here so a "rhyme" that doesn't rhyme is retried.
                if rhyme_time_mode:
                    is_rhyme_quality_ok = _is_ltr_rhyme_quality_ok(pages)
                    if not is_rhyme_quality_ok:
                        validation_error = (
                            "Rhyme Time story did not meet rhyme quality checks"
                        )

                # Length Validation — the floor derives from the SAME
                # canonical range the prompt stated (word_spec, computed
                # above): ~75% of the prompt's target_min. Tolerant on
                # purpose — this catches pathologically short output, not
                # near-misses. The old hardcoded per-age table demanded
                # lengths some prompts explicitly forbade (Explorer
                # Superhero 250-350 vs a 500-word floor; 9+ bedtime 650-900
                # vs an 1100-word floor), making those stories unsatisfiable.
                # LTR mode is measured in pages (not words), so skip word-count check.
                is_long_enough = True
                if not learning_to_read_mode:
                    total_words = sum(len(p.split()) for p in pages)
                    min_words_threshold = word_spec.floor

                    if total_words < min_words_threshold:
                        is_long_enough = False
                        validation_error = f"Story too short ({total_words} words, needed {min_words_threshold})"

                if (
                    is_clean
                    and is_long_enough
                    and is_rhyme_quality_ok
                    and is_ltr_format_ok
                    and is_sprout_format_ok
                ):
                    logger.info("Story passed validation.")
                    break
                else:
                    logger.warning(
                        f"Validation failed on attempt {attempt}: {validation_error}"
                    )
                    if attempt < max_attempts:
                        # Rebuild the prompt for the next attempt as
                        # base_prompt + THIS attempt's feedback. Feedback
                        # REPLACES the previous attempt's feedback (it never
                        # accumulates): stacked suffixes used to leave the
                        # prompt telling the model both "STOP at 350" and
                        # "reach at least 500" at once.
                        retry_notes: list[str] = []
                        if not is_clean:
                            retry_notes.append(
                                "\n\nRETRY INSTRUCTION: Never output internal meta or 'PAGE X' markers. Return ONLY story text in the pages array."
                            )
                            if missing_names:
                                retry_notes.append(
                                    "\n\nRETRY INSTRUCTION: The story MUST include these characters by name: "
                                    + ", ".join(missing_names)
                                )
                        if not is_long_enough:
                            # Ask for the prompt's own target_min (not the
                            # tolerant floor) so this instruction can never
                            # contradict the base prompt's stated range.
                            retry_notes.append(
                                f"\n\nRETRY INSTRUCTION: The story was too short ({total_words} words). "
                                f"Please expand descriptions, dialogue, and scenes to reach at least "
                                f"{word_spec.target_min} words (stay within the length rules above)."
                            )
                        if not is_rhyme_quality_ok:
                            _rhyme_mode_label = (
                                "LEARNING TO READ"
                                if learning_to_read_mode
                                else "RHYME TIME"
                            )
                            if learning_to_read_mode and ltr_uses_limericks(
                                age, force_limericks=limerick_mode
                            ):
                                # Limerick pages are judged line-by-line, so
                                # the couplet instruction below would steer the
                                # retry AWAY from the format we asked for.
                                _rhyme_fix = (
                                    "Every page must be ONE complete limerick: exactly 5 lines, "
                                    "where lines 1, 2 and 5 rhyme with each other and lines 3 and 4 "
                                    "rhyme with each other (AABBA). Put each line on its own line. "
                                )
                            else:
                                _rhyme_fix = "Use strong end-rhyming couplets by page endings: pages 1&2 rhyme, 3&4 rhyme, 5&6 rhyme. "
                            retry_notes.append(
                                f"\n\nRETRY INSTRUCTION: This is {_rhyme_mode_label} mode and MUST rhyme. "
                                + _rhyme_fix
                                + "Prefer simple child-hearable rhymes like cat/hat, sun/fun, hop/top. "
                                "Do NOT use forced or made-up rhymes (e.g. 'gear-a', 'of lea') and never break "
                                "grammar to force a rhyme — every line must be natural, correct English."
                            )
                        if not is_ltr_format_ok:
                            _ltr_split_hint = (
                                "Keep each page to ONE complete five-line limerick — trim words, never split a verse across pages."
                                if _ltr_limericks
                                else "Split any long page into two shorter pages. Do not compress the story into a few dense pages."
                            )
                            retry_notes.append(
                                f"\n\nRETRY INSTRUCTION: Your previous response had {ltr_pages_count} pages "
                                f"with {len(ltr_over_word_pages)} pages exceeding {ltr_max_words} words. "
                                f"You MUST return EXACTLY {ltr_expected_pages} pages, with each page {ltr_max_words} words or fewer. "
                                f"{_ltr_split_hint}"
                            )
                        if not is_sprout_format_ok:
                            retry_notes.append(
                                f"\n\nRETRY INSTRUCTION: This is a Sprout (3-4 year old) story and MUST be between 8 and 12 short pages "
                                f"(10-25 words each). Your previous response had {sprout_pages_count} pages "
                                f"with {len(sprout_over_word_pages)} pages exceeding 25 words. "
                                f"Return EXACTLY 8-12 pages. Split any dense page into two shorter ones. "
                                f"Traditional picture-book pacing: one short scene per page, never more than 25 words per page."
                            )
                        # Chunk-7b: revision-style retry — feed the failing
                        # draft back and ask for a targeted fix instead of a
                        # from-scratch regeneration (which discarded everything
                        # the draft got right and re-rolled every other
                        # constraint). Feedback still REPLACES rather than
                        # accumulates: each retry is base + THIS attempt's
                        # draft + THIS attempt's notes. Falls back to the
                        # legacy from-scratch retry when extraction yielded no
                        # usable pages to revise.
                        revision_block = _build_revision_block(title, pages)
                        prompt = base_prompt + revision_block + "".join(retry_notes)
                        if revision_block:
                            logger.info(
                                "Retry %d will run as revision (draft_len=%d)",
                                attempt + 1,
                                len(revision_block),
                            )
                    else:
                        logger.error("Max attempts reached. Returning best effort.")
            validation_loop_ms = (time.perf_counter() - validation_loop_start) * 1000.0
            validation_ms = max(validation_loop_ms - ai_call_ms, 0.0)
            logger.debug("perf phase=validation ms=%.1f", validation_ms)

            # SE1/G2: provider_name == "static" means BOTH Gemini and
            # OpenRouter failed and the child received the generic canned
            # fallback story. This is invisible to the user, so surface it as
            # an alertable Sentry signal — a spike means an all-providers-down
            # outage that no exception would otherwise report.
            if provider_name == "static":
                logger.error(
                    "story_generation_static_fallback theme=%s user_tier=%s sequence=%s",
                    theme,
                    user_tier,
                    provider_sequence,
                )
                try:
                    import sentry_sdk

                    with sentry_sdk.push_scope() as _scope:
                        _scope.set_tag("reliability_signal", "static_fallback")
                        _scope.set_tag("user_tier", user_tier or "unknown")
                        _scope.set_context(
                            "provider_sequence", {"attempts": provider_sequence}
                        )
                        sentry_sdk.capture_message(
                            "story_generation_static_fallback", level="warning"
                        )
                except Exception:  # noqa: BLE001 — never break generation on telemetry
                    logger.debug("Sentry static-fallback signal failed", exc_info=True)

            if learning_to_read_mode and not is_ltr_format_ok:
                _ltr_target = ltr_expected_pages or 5
                _ltr_pp_limericks = ltr_uses_limericks(
                    age, force_limericks=limerick_mode
                )
                _ltr_pp_max_words = (
                    _LIMERICK_MAX_WORDS_PER_PAGE
                    if _ltr_pp_limericks
                    else _LTR_MAX_WORDS_PER_PAGE
                )
                pre_split = [(i, len(p.split())) for i, p in enumerate(pages)]
                pages = _post_process_ltr_pages(
                    pages,
                    target_pages=_ltr_target,
                    max_words=_ltr_pp_max_words,
                    limericks=_ltr_pp_limericks,
                )
                story_body = "\n\n".join(pages)
                post_split = [(i, len(p.split())) for i, p in enumerate(pages)]
                logger.warning(
                    "LTR post-process split applied: pages %s → %s",
                    pre_split,
                    post_split,
                )

            # MT-098: Sprout non-LTR page-count post-process fallthrough.
            # When the validation+retry loop exhausts without producing a
            # conforming 8-12 page story, split programmatically at sentence
            # boundaries (same pattern as LTR post-process above).
            if _is_sprout_nonltr and not is_sprout_format_ok:
                pre_split = [(i, len(p.split())) for i, p in enumerate(pages)]
                pages = _post_process_sprout_pages(
                    pages, min_pages=8, max_pages=12, max_words=25
                )
                story_body = "\n\n".join(pages)
                post_split = [(i, len(p.split())) for i, p in enumerate(pages)]
                logger.warning(
                    "Sprout non-LTR post-process split applied: pages %s → %s",
                    pre_split,
                    post_split,
                )

            # --- Sprout (ages 3-5) post-generation word-cap belt ---
            # Two-stage safety belt: one stricter regen attempt, then page-
            # preserving sentence-boundary truncation. The cap is the
            # CANONICAL cap for the story's actual mode/length (word_spec.cap
            # — e.g. 300 for a standard/medium Sprout, 156 for Sprout
            # Superhero), not the old flat 150 that contradicted the standard
            # Sprout prompt's own 300-word ceiling. Bedtime and explicit-
            # duration stories are EXEMPT: bedtime Sprout targets 260-380+
            # words by design and an explicit duration overrides band caps
            # (that override is the feature, not a bug) — the old
            # unconditional belt forced a contradictory regen + truncation
            # on every one of them.
            try:
                _sprout_age = int(age) if age is not None else 5
            except (TypeError, ValueError):
                _sprout_age = 5
            _has_explicit_duration = bool(kwargs.get("bedtime_duration_minutes"))
            _superhero_validation_issues: list[dict] = []
            if _sprout_age <= 5 and not bedtime_mode and not _has_explicit_duration:
                story_body, pages, _sprout_info = _enforce_sprout_word_cap(
                    age=_sprout_age,
                    theme=theme,
                    pages=pages,
                    story_body=story_body,
                    title=title,
                    post_story=post_story,
                    character_name=character_name,
                    base_prompt=base_prompt,
                    regen_fn=lambda p: _generate_story_text(
                        p, theme, character_name, companion, user_tier=user_tier
                    ),
                    cap=word_spec.cap,
                )
                if _sprout_info.get("original_words", 0) > word_spec.cap:
                    logger.info(
                        "sprout_word_cap event=enforced theme=%s cap=%s original=%s "
                        "regen=%s truncated=%s final=%s",
                        _sprout_info.get("theme"),
                        word_spec.cap,
                        _sprout_info.get("original_words"),
                        _sprout_info.get("regen_used"),
                        _sprout_info.get("truncated"),
                        _sprout_info.get("final_words"),
                    )

            # --- MT-108: Explorer (ages 6-8) Superhero post-gen cap ---
            # Mirrors the Sprout safety belt above, reusing the same
            # retry+truncate helper with the canonical Explorer Superhero cap
            # (word_spec.cap — 20% headroom above the prompt's 350-word
            # target). Bedtime saga chapters are exempt: the bedtime overlay
            # overrides the superhero length rules with the (longer) bedtime
            # band target.
            elif (
                _sprout_age >= 6
                and _sprout_age <= 8
                and _is_superhero_theme(theme)
                and not bedtime_mode
            ):
                story_body, pages, _explorer_info = _enforce_sprout_word_cap(
                    age=_sprout_age,
                    theme=theme,
                    pages=pages,
                    story_body=story_body,
                    title=title,
                    post_story=post_story,
                    character_name=character_name,
                    base_prompt=base_prompt,
                    regen_fn=lambda p: _generate_story_text(
                        p, theme, character_name, companion, user_tier=user_tier
                    ),
                    cap=word_spec.cap,
                    band_label="Explorer",
                    age_max=8,
                )
                if _explorer_info.get("original_words", 0) > word_spec.cap:
                    logger.info(
                        "explorer_superhero_word_cap event=enforced theme=%s cap=%s "
                        "original=%s regen=%s truncated=%s final=%s",
                        _explorer_info.get("theme"),
                        word_spec.cap,
                        _explorer_info.get("original_words"),
                        _explorer_info.get("regen_used"),
                        _explorer_info.get("truncated"),
                        _explorer_info.get("final_words"),
                    )

            # --- Adventurer/Creator/Adolescent (ages 9-17+) Superhero post-gen
            # structural validation + capped regen retry ---
            # No truncation-based safety belt exists for these bands (unlike
            # Sprout/Explorer above) — see _validate_and_regen_superhero for
            # why a full regen is used instead. Populates validation_issues
            # (previously always [] for every Superhero story regardless of
            # band — see backend/services/superhero_validation.py).
            elif _sprout_age >= 9 and superhero_meta is not None:
                (
                    title,
                    story_body,
                    pages,
                    post_story,
                    story_metadata,
                    _superhero_validation_issues,
                ) = _validate_and_regen_superhero(
                    band=superhero_meta["band"],
                    theme=theme,
                    title=title,
                    story_body=story_body,
                    pages=pages,
                    post_story=post_story,
                    story_metadata=story_metadata,
                    base_prompt=base_prompt,
                    regen_fn=lambda p: _generate_story_text(
                        p, theme, character_name, companion, user_tier=user_tier
                    ),
                )
                if _superhero_validation_issues:
                    logger.info(
                        "superhero_validation band=%s issues=%s",
                        superhero_meta["band"],
                        _superhero_validation_issues,
                    )

            # PERF-04: last cancellation gate before the moderation phase.
            # Moderation is an LLM call (and a flag can trigger a safe-fallback
            # regeneration) — skip it if the client already abandoned the wait.
            if is_cancelled(self.request.id):
                logger.info(
                    "Task %s cancelled before moderation; aborting.",
                    self.request.id,
                )
                _clear_partial_story(self.request.id)
                clear_cancellation(self.request.id)
                return {
                    "status": "cancelled",
                    "user_id": str(user_id),
                }

            # --- Output content moderation ---
            # Two-layer safety check on the generated story before it reaches the child.
            # Layer 1: fast age-band-aware keyword filter.
            # Layer 2: LLM-based contextual classifier (skipped if Layer 1 already flagged).
            # Both layers fail open — story is delivered and logged rather than crashed.
            from backend.utils.app_helpers import make_filter_story_content
            from backend.utils.content_moderator import moderate_story_content

            _filter_fn = make_filter_story_content(logger)
            # F-13: screen the title too — it is as child-visible as the body.
            _, _keyword_flagged_body = _filter_fn(story_body, age)
            _, _keyword_flagged_title = _filter_fn(title or "", age)
            keyword_flagged = _keyword_flagged_body or _keyword_flagged_title

            # A provider safety refusal that survived every validation attempt
            # would otherwise ship as a one-page "story". Flag it here so it
            # takes the same safe-fallback regeneration as moderated content —
            # the fallback prompt strips the custom elements that most likely
            # triggered the block.
            refusal_flagged = _REFUSAL_SENTINEL in (story_body or "")[:160]

            llm_flagged = False
            llm_flag_reason = ""
            if not keyword_flagged and not refusal_flagged:
                # F-04/F-06: fail closed for every minor (age <= 17) so a
                # classifier outage routes a child's OR teen's story into the
                # safe-fallback regeneration below instead of serving it
                # unverified. (Audit P1#8: the prior `<= 12` bound left the
                # 13-17 bands fail-OPEN on the prod 'openai' path — proven to
                # serve unmoderated text during a real Gemini classifier 503.)
                # F-05: also fail closed when the weaker OpenRouter fallback
                # model produced the story — it has no provider-side filtering.
                try:
                    _mod_age = int(age) if age is not None else 5
                except (TypeError, ValueError):
                    _mod_age = 5
                _fail_closed = _mod_age <= 17 or provider_name == "openrouter"
                # Moderate title + body together (F-13).
                _moderation_text = f"{title}\n\n{story_body}" if title else story_body
                llm_safe, llm_flag_reason = moderate_story_content(
                    _moderation_text, age, fail_closed=_fail_closed
                )
                llm_flagged = not llm_safe

            if keyword_flagged or llm_flagged or refusal_flagged:
                flag_source = (
                    "keyword filter"
                    if keyword_flagged
                    else (
                        "provider safety refusal"
                        if refusal_flagged
                        else f"LLM classifier ({llm_flag_reason})"
                    )
                )
                logger.warning(
                    f"Story flagged by {flag_source} for age {age} — "
                    f"substituting safe fallback story."
                )
                # Replace with a safe, generic story using the character and theme
                # but without the custom elements that may have contributed to the issue.
                fallback_prompt = engine.generate_enhanced_prompt(
                    character=character_name,
                    theme=theme,
                    companion=companion,
                    companion_pets=companion_pets,
                    companion_characters=companion_character_details,
                    custom_elements="",  # Strip custom elements for fallback
                    additional_characters=kwargs.get("additional_characters")
                    or char_details.get("additionalCharacters"),
                    therapeutic_prompt=kwargs.get("therapeutic_prompt", ""),
                    feelings_prompt=kwargs.get("feelings_prompt"),
                    character_details=char_details,
                    story_length=story_length,
                    story_duration=story_duration,
                    age=age,
                )
                fallback_prompt = _scrub_real_name(fallback_prompt)  # M-7
                fallback_text = _generate_story_text(
                    fallback_prompt,
                    theme,
                    character_name,
                    companion,
                    user_tier=user_tier,
                )
                (
                    fallback_title,
                    _,
                    fallback_body,
                    fallback_pages,
                    fallback_post,
                    fallback_metadata,
                ) = _safe_replacement_story(
                    _filter_fn,
                    fallback_text,
                    theme,
                    character_name,
                    companion,
                    age,
                    flag_source,
                )
                if fallback_body:
                    title = fallback_title
                    story_body = fallback_body
                    pages = fallback_pages
                    post_story = fallback_post
                    # Fallback path replaces story body; metadata must follow or
                    # we'd be tagging the new story with the flagged story's themes.
                    story_metadata = fallback_metadata
                    # F-01: the safety fallback always uses the standard prompt
                    # builder regardless of the original mode — re-tag so the
                    # row reflects what actually produced the persisted body.
                    prompt_template_id, prompt_revision_hash = _resolve_prompt_version(
                        mode="standard",
                        age=age,
                    )

            # --- End output content moderation ---

            # NEW: Page-based story structure for duration-based generation
            adventure_steps = []
            # Seed with any Adventurer/Creator/Adolescent Superhero structural
            # issues found above (word count / page count / saga_state
            # completeness) — the duration-based branch below may still
            # append its own issues for non-Superhero story types.
            validation_issues = list(_superhero_validation_issues)

            if story_duration and not rhyme_time_mode and not learning_to_read_mode:
                # Use page-based system for regular duration stories
                try:
                    from backend.services.story_duration_service import (
                        AdventureStepGenerator,
                        DurationConfig,
                    )

                    # Get configuration
                    config = DurationConfig.get_config(story_duration, age)

                    # Use pages from LLM if it returned at least min_pages; otherwise re-split.
                    # Models routinely under-paginate (3 dense pages instead of 5-8), leaving a
                    # tiny tail page or unbalanced pacing — PageSplitter rebalances on word counts.
                    _min_pages = max(2, int(config.get("min_pages", 2)))
                    if not pages or len(pages) < _min_pages:
                        from backend.services.story_duration_service import PageSplitter

                        if pages:
                            logger.info(
                                "Under-paginated: model returned %d pages, "
                                "min %d expected — re-splitting body.",
                                len(pages),
                                _min_pages,
                            )
                        pages = PageSplitter.split_into_pages(
                            story_body,
                            target_words_per_page=config["words_per_page"],
                            min_pages=config["min_pages"],
                            max_pages=config["max_pages"],
                        )

                    # Generate adventure step labels
                    adventure_steps = AdventureStepGenerator.generate_steps(
                        story_duration, age, len(pages)
                    )

                    # Validate story
                    from backend.services.story_duration_service import StoryValidator

                    is_valid, issues = StoryValidator.validate_story(
                        story_body, pages, story_duration, age
                    )

                    from backend.services.story_duration_service import PageSplitter

                    total_words = sum(len(p.split()) for p in pages)

                    if not is_valid:
                        # Extend (not overwrite) — preserves any Superhero
                        # structural issues seeded above, though in practice
                        # story_duration and Superhero Mode are mutually
                        # exclusive request shapes.
                        validation_issues.extend(issues)
                        logger.warning(f"Story validation issues: {', '.join(issues)}")

                    logger.info(
                        f"Generated {len(pages)} pages, {total_words} words "
                        f"(target: {config['min_words']}-{config['max_words']} words, "
                        f"{config['min_pages']}-{config['max_pages']} pages)"
                    )

                except ImportError as e:
                    logger.error(f"Failed to import story_duration_service: {e}")
                    # Fallback to single-page mode
                    pages = [story_body]
                    adventure_steps = ["The Story"]
                    total_words = len(story_body.split())
                except Exception as e:
                    logger.exception(f"Error during page splitting: {e}")
                    # Fallback to single-page mode
                    pages = [story_body]
                    adventure_steps = ["The Story"]
                    total_words = len(story_body.split())
            else:
                # Legacy mode: no page splitting
                pages = pages if pages else [story_body]
                adventure_steps = ["The Story"]
                total_words = sum(len(p.split()) for p in pages)

            # Audit P1#2: deterministic external-link scrub on the final
            # child-visible text (title + every page). Belt to the moderator's
            # suspenders — guarantees no web address / email reaches the reader
            # even if the model emitted one and the classifier was unavailable.
            from backend.utils.sanitizer import (
                scrub_external_links,
                scrub_external_links_deep,
            )

            title = scrub_external_links(title)
            story_body = scrub_external_links(story_body)
            pages = [scrub_external_links(p) for p in pages]

            # Illustrations are now generated separately via /generate-illustrations endpoint
            # Initialize as empty list - frontend will request illustrations async if needed
            illustrations = []

            # Generate a unique ID for the story
            story_id = str(uuid.uuid4())
            total_ms = (time.perf_counter() - total_task_start) * 1000.0
            logger.debug("perf phase=total_task ms=%.1f", total_ms)

            # MT-111 diagnostic: log final page shape before handoff to the
            # frontend. If a Superhero/age-band-locked story renders with a
            # different page count than expected, this is the boundary log
            # to compare against the rendered output.
            try:
                _page_word_counts = [len(p.split()) for p in (pages or [])]
                logger.info(
                    "story_handoff: theme=%s age=%s pages=%d page_word_counts=%s total_words=%s",
                    theme,
                    age,
                    len(pages or []),
                    _page_word_counts,
                    sum(_page_word_counts),
                )
            except Exception:  # noqa: BLE001 — never break the response on logging
                logger.debug("story_handoff diagnostic log failed", exc_info=True)

            # Metadata may not exist if all generation paths bailed before reaching
            # the extractor (very rare); default to empty shape so downstream is safe.
            try:
                _themes = list(story_metadata.get("themes") or [])
                _characters = list(story_metadata.get("characters_featured") or [])
                _arc = story_metadata.get("emotional_arc")
            except NameError:
                _themes, _characters, _arc = [], [], None
            # Egress scrub (extends Audit P1#2 to model-authored metadata):
            # emotional_arc is free model text returned to the client on every
            # theme — strip any injected link from it too, not just page prose.
            _arc = scrub_external_links_deep(_arc)
            # Red-team 2026-07-17 MEDIUM-4: themes/characters_featured are also
            # model-authored strings that reach the client, and they bypass the
            # moderator (which sees only title+body) — a coaxed URL/handle in a
            # theme tag or "character name" was the one unscrubbed egress left.
            _themes = scrub_external_links_deep(_themes)
            _characters = scrub_external_links_deep(_characters)

            # M-7: substitute the real hero name back into every output surface
            # locally — the child sees their own name even though every provider
            # only ever saw the HERO_1 token. Stored Story rows also carry the
            # real name (consistent with the interactive path).
            title = _restore_names(title)
            story_body = _restore_names(story_body)
            pages = [_restore_names(p) for p in pages]
            _characters = _restore_names_deep(_characters)
            _themes = _restore_names_deep(_themes)
            _arc = _restore_names_deep(_arc)
            post_story = _restore_names_deep(post_story)

            story_payload = {
                "id": story_id,
                "title": title,
                "story_text": story_body,
                "theme": theme,
                "themes": _themes,
                "characters_featured": _characters,
                "emotional_arc": _arc,
                "wisdom_gem": None,  # Removed: no longer generated
                "include_illustrations": include_illustrations,
                "illustrations": illustrations,
                "rhyme_time_mode": rhyme_time_mode,
                "learning_to_read_mode": learning_to_read_mode,
                "pages": pages,
                "adventure_steps": adventure_steps,
                "total_words": total_words,
                "total_pages": len(pages),
                "validation_issues": validation_issues,
                "story_duration": story_duration,
                "adventure_report": post_story.get("adventure_report", {}),
            }
            # Story Notes (MT-254): echo the parent-selected focus this story was
            # guided toward, so the client can offer the age-gated "Why this
            # story? 💛" disclosure. Only present for Big Feelings stories that
            # carried a hidden parent context; absent otherwise.
            _practiced_focus = kwargs.get("practiced_focus")
            if _practiced_focus:
                story_payload["practiced"] = _practiced_focus
            if superhero_meta is not None:
                # Frontend uses these IDs to track recent_villains/recent_problems
                # and avoid back-to-back duplicates on the next /generate-story call.
                #
                # MT-235 Phase 2 (the returnable saga): the Creator (T9) and
                # Adolescent (T10) tiers emit a `saga_state` object {nemesis,
                # nemesis_status, what_changed, what_it_cost, next_hook,
                # allies, defining_choice} the model wrote for THIS Issue —
                # `_validate_and_regen_superhero` above backfills any keys the
                # model omitted (see backend/services/superhero_validation.py)
                # so this always has the full shape for those two bands. Fold
                # it onto superhero_meta so the Dart HeroSaga client can persist
                # it and replay it as `prior_saga` on the next Issue. Absent /
                # bands without saga_state leave this off. Names are restored
                # so the child sees their own hero name in the continuity recap.
                try:
                    _saga_state = story_metadata.get("saga_state")
                except NameError:
                    _saga_state = None
                if isinstance(_saga_state, dict) and _saga_state:
                    _saga_state = _restore_names_deep(_saga_state)
                    # Egress scrub: saga_state is free model text that reaches the
                    # child AND round-trips into the next Issue as prior_saga —
                    # strip any injected link (mirrors run_antihero_part2 / F-4).
                    _saga_state = scrub_external_links_deep(_saga_state)
                    superhero_meta = {**superhero_meta, "saga_state": _saga_state}
                story_payload["superhero_meta"] = superhero_meta

            # Persist Story row (skipped for anonymous — Story.user_id is NOT NULL
            # and references user.id). Failure must not break the response — the
            # story is already generated and the client expects it.
            if user_id and user_id != "anonymous":
                # Chunk 4: remember which scene this was (and who lived there,
                # if the prompt introduced them) for the return-visit lookup.
                # Persist-only — the client response payload is unchanged.
                persisted_content = story_payload
                if scenario_id:
                    persisted_content = {
                        **story_payload,
                        "scenario_id": scenario_id,
                        "scene_residents": (
                            scene_residents if scene_residents_used else []
                        ),
                    }
                try:
                    db.session.add(
                        Story(
                            id=story_id,
                            user_id=str(user_id),
                            character_id=character_id if character_id else None,
                            title=title[:200] if title else None,
                            theme=theme[:100] if theme else None,
                            themes=_themes,
                            characters_featured=_characters,
                            emotional_arc=_arc,
                            # R2: persist the Celery task id and the full story
                            # payload so /task-status can recover a finished story
                            # from the DB once the Celery result expires (1h).
                            task_id=self.request.id,
                            content=persisted_content,
                            # F-01 (MT-187): tag the row with which prompt template
                            # produced it (sha256[:16] of the builder's live source).
                            prompt_template_id=prompt_template_id,
                            prompt_revision_hash=prompt_revision_hash,
                        )
                    )
                    db.session.commit()
                    # MT-364: `_characters` (characters_featured) has already
                    # been through _restore_names() above, so it carries
                    # the child's real name (and any companion real names) —
                    # log a count, never the list itself. `_themes`/`_arc` are
                    # story-metadata labels, not PII.
                    logger.info(
                        "story_persisted id=%s character_id=%s themes=%s chars=%d arc=%s",
                        story_id,
                        character_id,
                        _themes,
                        len(_characters),
                        _arc,
                    )
                except Exception:  # noqa: BLE001
                    db.session.rollback()
                    logger.exception(
                        "Failed to persist Story row (story still returned to caller)."
                    )

            # PERF-04 hardening: clear the cancel flag on normal completion too,
            # so a cancel that lost the race against the worker finishing never
            # lingers in Redis past task end. Best-effort (helper swallows errors;
            # the 10-min TTL is the backstop).
            clear_cancellation(self.request.id)

            return {
                "status": "complete",
                "story": {
                    **story_payload,
                    "_perf": {
                        "prompt_build_ms": round(prompt_build_ms, 1),
                        "ai_call_ms": round(ai_call_ms, 1),
                        "validation_ms": round(validation_ms, 1),
                        "total_ms": round(total_ms, 1),
                        "provider": provider_name,
                        "provider_sequence": provider_sequence,
                        "validation_attempts": validation_attempts,
                    },
                },
                "user_id": str(user_id),
            }

        except Exception as exc:
            db.session.rollback()
            error_msg = str(exc)
            total_ms = (time.perf_counter() - total_task_start) * 1000.0
            logger.debug("perf phase=total_task ms=%.1f", total_ms)
            logger.error("generate_story_task failed: %s", error_msg, exc_info=True)
            try:
                self.update_state(
                    state="FAILURE",
                    meta={"error": error_msg, "traceback": traceback.format_exc()},
                )
            except Exception as e:
                logger.warning(
                    f"Failed to update task state (Redis likely unavailable): {e}"
                )
            raise
