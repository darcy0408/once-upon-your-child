"""The story that replaces a moderation-rejected one is screened too.

When the LLM classifier is unavailable it fails closed and the story is
regenerated. Before this, that regenerated story was saved with no check at
all, and if it came back empty or refused, the rejected story was kept.
"""

import json
import logging

from backend.tasks.story_tasks import _REFUSAL_SENTINEL, _safe_replacement_story
from backend.utils.app_helpers import make_filter_story_content

_filter = make_filter_story_content(logging.getLogger(__name__))


def _story(title, *pages):
    return json.dumps({"title": title, "pages": [{"text": p} for p in pages]})


def _pick(fallback_text, theme="Mystery", name="Maya", companion=None, age=7):
    return _safe_replacement_story(
        _filter, fallback_text, theme, name, companion, age, "LLM classifier (test)"
    )


def test_clean_regenerated_story_is_kept():
    text = _story("The Quiet Lighthouse", "Maya found a map.", "She followed it home.")
    title, _, body, *_ = _pick(text)
    assert title == "The Quiet Lighthouse"
    assert "Maya found a map." in body


def test_keyword_flagged_body_is_replaced_by_the_template():
    text = _story("The Long Night", "Maya thought about suicide all evening.")
    title, _, body, *_ = _pick(text)
    assert "suicide" not in body.lower()
    assert "One bright morning, Maya" in body
    assert title == "The Mystery Adventure"


def test_keyword_flagged_title_is_replaced_by_the_template():
    text = _story("A Suicide Note", "Maya found a map.", "She followed it home.")
    title, _, body, *_ = _pick(text)
    assert "suicide" not in (title or "").lower()
    assert "One bright morning, Maya" in body


def test_refused_regeneration_is_replaced_by_the_template():
    text = _story("Sorry", f"I {_REFUSAL_SENTINEL}. Please try another idea.")
    _, _, body, *_ = _pick(text)
    assert _REFUSAL_SENTINEL not in body
    assert "One bright morning, Maya" in body


def test_empty_regeneration_is_replaced_by_the_template():
    _, _, body, *_ = _pick("")
    assert "One bright morning, Maya" in body


def test_template_that_trips_the_filter_drops_the_name_and_theme():
    text = _story("The Long Night", "Maya thought about suicide all evening.")
    title, _, body, *_ = _pick(text, theme="Suicide")
    assert "suicide" not in body.lower()
    assert "suicide" not in (title or "").lower()
    assert "One bright morning, our hero" in body
