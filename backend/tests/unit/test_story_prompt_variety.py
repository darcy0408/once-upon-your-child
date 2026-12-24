"""The story instructions must not push every story into the same shape.

Each assertion here is a habit that was read in real generated stories and
traced back to one line of the instructions.
"""

import pytest

from backend.services.story_service import (
    _IMPOSSIBLE_ELEMENT_POOLS,
    AdvancedStoryEngine,
)


@pytest.fixture
def engine():
    return AdvancedStoryEngine()


def _prompt(engine, age=8):
    return engine.generate_enhanced_prompt(
        character="HERO_1", theme="Adventure", companion="Pip the fox", age=age
    )


def test_the_impossible_ideas_change_from_story_to_story(engine):
    def line(prompt):
        return next(row for row in prompt.splitlines() if "IMPOSSIBLE ELEMENTS" in row)

    seen = {line(_prompt(engine)) for _ in range(12)}

    assert len(seen) > 1


def test_every_pool_is_wide_enough_to_vary():
    for band, pool in _IMPOSSIBLE_ELEMENT_POOLS.items():
        assert len(pool) >= 25, band
        assert len(set(pool)) == len(pool), band


def test_no_made_up_feeling_word_is_asked_for(engine):
    prompt = _prompt(engine)

    assert "invented fresh" not in prompt
    assert "no made-up feeling words" in prompt


def test_no_feat_of_strength_is_required(engine):
    for age in (4, 8, 11):
        prompt = _prompt(engine, age=age)
        assert "unexpected strength" not in prompt
        assert "somehow" in prompt


def test_the_companion_habit_need_not_cause_the_trouble(engine):
    prompt = _prompt(engine)

    assert "blind spot cost" not in prompt
    assert "does not have to be what causes the trouble" in prompt


def test_the_skill_moment_is_not_the_plot(engine):
    prompt = _prompt(engine)

    assert "REAL-LIFE ECHO" in prompt
    assert "It is one moment, not the plot" in prompt
    assert "the plot visibly improves BECAUSE" not in prompt


def test_trouble_need_not_be_the_heros_mistake(engine):
    prompt = _prompt(engine)

    assert "rushes in then reflects" not in prompt
    assert "must go wrong or backfire" not in prompt
    assert "does not have to start with HERO_1's mistake" in prompt


def test_no_countdown_is_required(engine):
    prompt = _prompt(engine)

    assert "less time, a higher cost" not in prompt
    assert "not because of a countdown" in prompt


def test_the_example_story_changes_from_story_to_story(engine):
    from backend.services import story_exemplars as ex

    assert len(set(ex._EXPLORER_POOL)) == 3
    for story in ex._EXPLORER_POOL:
        assert 350 <= len(story.split()) <= 700

    titles = {
        ex.build_exemplar_block(7).split("<example_story>")[1].strip().split("\n")[0]
        for _ in range(40)
    }
    assert len(titles) == 3


def _prompt_with_interests(engine, interests, age=8):
    return engine.generate_enhanced_prompt(
        character="HERO_1",
        theme="Adventure",
        companion="Pip the fox",
        age=age,
        character_details={"interests": interests},
    )


def _interest_rule(prompt):
    return next(row for row in prompt.splitlines() if "INTERESTS IN ACTION" in row)


def test_each_story_leans_on_one_interest_not_all(engine):
    interests = ["beetles", "building dens", "swimming"]

    rules = {
        _interest_rule(_prompt_with_interests(engine, interests)) for _ in range(40)
    }

    assert all("Each one must" not in rule for rule in rules)
    assert all("none of them moves the plot" in rule for rule in rules)
    for interest in interests:
        assert any(f"leans on one of them: {interest}." in rule for rule in rules)


def test_a_single_interest_still_has_to_matter(engine):
    rule = _interest_rule(_prompt_with_interests(engine, ["beetles"]))

    assert "It must matter at least once" in rule
    assert "leans on one of them" not in rule


def test_the_youngest_keep_their_own_interest_rule(engine):
    rule = _interest_rule(
        _prompt_with_interests(engine, ["beetles", "swimming"], age=4)
    )

    assert "At least one of these" in rule


def test_children_are_not_shown_risks_they_could_copy(engine):
    for age in (4, 8, 12):
        prompt = _prompt(engine, age=age)
        assert "SAFE TO COPY" in prompt, age
        assert "does not go alone into deep, cold or fast water" in prompt, age

    assert "SAFE TO COPY" not in _prompt(engine, age=14)


def test_one_example_at_a_time(engine):
    prompt = _prompt(engine)

    assert prompt.count("<example_story>") == 1
