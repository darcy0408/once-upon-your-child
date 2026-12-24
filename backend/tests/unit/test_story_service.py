"""
Comprehensive unit tests for Story Service (AdvancedStoryEngine)

Tests cover:
- Age band classification
- Age-appropriate word count constraints
- Prompt generation with various parameters
- Custom elements inclusion
- Companion character handling (pets, friends, guests)
- Story length variations (quick, standard, epic)
- Rhyme time mode constraints
- Validation and error handling
- Edge cases
"""

import pytest

from backend.services.story_service import (
    AGE_CONSTRAINTS,
    AdvancedStoryEngine,
    _build_learning_to_read_prompt,
    _get_age_band,
    ltr_uses_limericks,
    transform_parent_context_to_story_guidance,
)


class TestAgeBandClassification:
    """Test age band calculation logic"""

    def test_age_band_toddler(self):
        """Test ages 3-5 are classified correctly (Sprout is app-wide age<=5)"""
        assert _get_age_band(3) == "3-4"
        assert _get_age_band(4) == "3-4"
        assert _get_age_band(5) == "3-4"

    def test_age_band_early_elementary(self):
        """Test ages 6-7 are classified correctly"""
        assert _get_age_band(6) == "5-7"
        assert _get_age_band(7) == "5-7"

    def test_age_band_late_elementary(self):
        """Test ages 8-10 are classified correctly"""
        assert _get_age_band(8) == "8-10"
        assert _get_age_band(9) == "8-10"
        assert _get_age_band(10) == "8-10"

    def test_age_band_middle_school(self):
        """Test ages 11-13 are classified correctly"""
        assert _get_age_band(11) == "11-13"
        assert _get_age_band(12) == "11-13"
        assert _get_age_band(13) == "11-13"

    def test_age_band_early_teens(self):
        """Test ages 13-15 are classified correctly"""
        assert _get_age_band(14) == "13-15"

    def test_age_band_late_teens(self):
        """Test ages 15-17 are classified as the teen (15-18) tier"""
        assert _get_age_band(15) == "15-18"
        assert _get_age_band(16) == "15-18"
        assert _get_age_band(17) == "15-18"

    def test_age_band_adult(self):
        """Test ages 18+ are classified as adult (18 is the Adult-band floor)"""
        assert _get_age_band(18) == "adult"
        assert _get_age_band(19) == "adult"
        assert _get_age_band(25) == "adult"
        assert _get_age_band(99) == "adult"


class TestAdvancedStoryEngine:
    """Test AdvancedStoryEngine prompt generation"""

    @pytest.fixture
    def engine(self):
        """Create a story engine instance"""
        return AdvancedStoryEngine()

    # ========================================================================
    # AGE-APPROPRIATE WORD COUNTS
    # ========================================================================

    def test_word_count_sprout_is_picture_book(self, engine):
        """Sprout (age <= 5) must get a picture-book length consistent with the
        300-word ceiling — NOT the contradictory regular-band 650-900 range that
        used to sit right next to "HARD LIMIT: do not exceed 300 words total"."""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=5
        )

        # The stated Word Count must agree with the Sprout ceiling, not fight it.
        assert "650-900 words" not in prompt
        assert "do not exceed 300 words" in prompt

    def test_word_count_early_reader(self, engine):
        """Age 6-7 (5-7 band, above the Sprout picture-book clamp) gets the
        650-900 medium word range."""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=6
        )

        assert "650-900 words" in prompt or ("650" in prompt and "900" in prompt)

    def test_word_count_teen(self, engine):
        """Test 15-year-old gets age-appropriate word count (3000-4200)"""
        prompt = engine.generate_enhanced_prompt(
            character="Alex", theme="Mystery", age=15
        )

        # Should specify 3000-4200 word range for 15-18 age band, medium length
        assert "3000-4200 words" in prompt or ("3000" in prompt and "4200" in prompt)

    def test_word_count_adult(self, engine):
        """Test adult gets therapeutic word count (3200-5200)"""
        prompt = engine.generate_enhanced_prompt(
            character="Sam", theme="Self-Discovery", age=25
        )

        # Should specify 3200-5200 word range for adult, medium length
        assert "3200-5200 words" in prompt or ("3200" in prompt and "5200" in prompt)

    def test_hard_complexity_targets_for_preteen(self, engine):
        """Age 12 prompt should include hard complexity targets."""
        prompt = engine.generate_enhanced_prompt(
            character="Riley", theme="Mystery", age=12
        )

        assert "Hard Complexity Targets" in prompt
        assert "30% of sentences" in prompt
        assert "tradeoff" in prompt

    def test_hard_complexity_targets_for_adult(self, engine):
        """Adult prompt should include strongest hard complexity targets."""
        prompt = engine.generate_enhanced_prompt(
            character="Jordan", theme="Self-Discovery", age=46
        )

        assert "Hard Complexity Targets" in prompt
        assert "40% of sentences" in prompt
        assert "genuinely earned through the character's actions" in prompt

    # ========================================================================
    # STORY LENGTH VARIATIONS
    # ========================================================================

    def test_story_length_quick(self, engine):
        """Test 'quick' story length uses short word count"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, story_length="quick"
        )

        # Quick maps to short: 450-650 for 5-7 age band
        assert "450-650 words" in prompt or ("450" in prompt and "650" in prompt)

    def test_story_length_standard(self, engine):
        """Test 'standard' story length uses medium word count"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, story_length="standard"
        )

        # Standard maps to medium: 650-900 for 5-7 age band
        assert "650-900 words" in prompt or ("650" in prompt and "900" in prompt)

    def test_story_length_epic(self, engine):
        """Test 'epic' story length uses long word count"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, story_length="epic"
        )

        # Epic maps to long: 900-1200 for 5-7 age band
        assert "900-1200 words" in prompt or ("900" in prompt and "1200" in prompt)

    def test_story_length_case_insensitive(self, engine):
        """Test story length is case-insensitive"""
        prompt_upper = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, story_length="QUICK"
        )

        prompt_lower = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, story_length="quick"
        )

        # Both should use short word count
        assert "450-650" in prompt_upper
        assert "450-650" in prompt_lower

    # ========================================================================
    # CUSTOM ELEMENTS
    # ========================================================================

    def test_custom_elements_included(self, engine):
        """Test custom elements are mentioned in prompt"""
        custom_elements = "talking owl, rainbow bridge, magic compass"

        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, custom_elements=custom_elements
        )

        assert "talking owl" in prompt
        assert "rainbow bridge" in prompt
        assert "magic compass" in prompt

    def test_custom_elements_empty(self, engine):
        """Test prompt generation works without custom elements"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, custom_elements=""
        )

        # Should generate successfully
        assert "Luna" in prompt
        assert len(prompt) > 100

    # ========================================================================
    # COMPANION CHARACTERS
    # ========================================================================

    def test_companion_pets(self, engine):
        """Test pet companions are included in prompt"""
        companion_pets = [
            {"name": "Fluffy", "species": "cat"},
            {"name": "Rex", "species": "dog"},
        ]

        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, companion_pets=companion_pets
        )

        assert "Fluffy" in prompt
        assert "Rex" in prompt
        assert "PETS" in prompt or "pets" in prompt.lower()

    def test_companion_friends(self, engine):
        """Test friend companions are included in prompt"""
        companion_characters = [
            {"name": "Sam", "signaturePower": "Super Speed"},
            {"name": "Maya", "signaturePower": "Telepathy"},
        ]

        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Adventure",
            age=7,
            companion_characters=companion_characters,
        )

        assert "Sam" in prompt
        assert "Maya" in prompt
        assert "FRIENDS" in prompt or "friends" in prompt.lower()

    def test_additional_characters_guests(self, engine):
        """Test additional characters (guests) are included"""
        additional_characters = [{"name": "Grandma Rose"}, {"name": "Uncle Tom"}]

        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Adventure",
            age=7,
            additional_characters=additional_characters,
        )

        assert "Grandma Rose" in prompt
        assert "Uncle Tom" in prompt
        assert "GUESTS" in prompt or "guests" in prompt.lower()

    def test_companion_string_format(self, engine):
        """Test companion as simple string"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, companion="Sparkle the Unicorn"
        )

        assert "Sparkle the Unicorn" in prompt

    def test_companion_dict_format(self, engine):
        """Test companion as dictionary"""
        companion_dict = {"name": "Sparkle", "type": "Unicorn", "species": "Mythical"}

        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, companion=companion_dict
        )

        assert "Sparkle" in prompt

    def test_all_companion_types_together(self, engine):
        """Test all companion types in one story"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Adventure",
            age=7,
            companion_pets=[{"name": "Fluffy", "species": "cat"}],
            companion_characters=[{"name": "Sam"}],
            additional_characters=[{"name": "Grandma"}],
        )

        # All should be present
        assert "Fluffy" in prompt
        assert "Sam" in prompt
        assert "Grandma" in prompt

    # ========================================================================
    # CHARACTER DETAILS
    # ========================================================================

    def test_character_details_gender(self, engine):
        """Test character gender is included"""
        character_details = {"gender": "female", "pronouns": "she/her"}

        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Adventure",
            age=7,
            character_details=character_details,
        )

        assert "female" in prompt.lower() or "she/her" in prompt.lower()

    def test_character_details_strengths(self, engine):
        """Test character strengths are included"""
        character_details = {"strengths": ["brave", "curious", "kind"]}

        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Adventure",
            age=7,
            character_details=character_details,
        )

        # Strengths should be mentioned
        assert "brave" in prompt.lower() or "curious" in prompt.lower()

    def test_character_details_special_ability(self, engine):
        """Test special ability is included"""
        character_details = {"specialAbility": "Can talk to animals"}

        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Adventure",
            age=7,
            character_details=character_details,
        )

        assert "talk to animals" in prompt.lower()

    # ========================================================================
    # THERAPEUTIC MODE
    # ========================================================================

    def test_therapeutic_prompt_parameter(self, engine):
        """Test therapeutic prompt parameter is accepted"""
        # Note: therapeutic_prompt may be used in other parts of the system
        # Here we just verify the parameter is accepted without error
        therapeutic_prompt = "Help Luna deal with anxiety about starting school"

        prompt = engine.generate_enhanced_prompt(
            character="Luna",
            theme="Self-Discovery",
            age=7,
            therapeutic_prompt=therapeutic_prompt,
        )

        # Should generate successfully
        assert len(prompt) > 100
        assert "Luna" in prompt

    def test_feelings_prompt_parameter(self, engine):
        """Test feelings prompt parameter is accepted"""
        # Note: feelings_prompt may be used in other parts of the system
        # Here we just verify the parameter is accepted without error
        feelings_prompt = "Luna is feeling nervous but excited"

        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, feelings_prompt=feelings_prompt
        )

        # Should generate successfully
        assert len(prompt) > 100
        assert "Luna" in prompt

    # ========================================================================
    # MOOD PHYSICS
    # ========================================================================

    def test_mood_physics_included(self, engine):
        """Test mood physics rules are added to prompt"""
        mood_physics = {
            "mood": "Excited",
            "worldRule": "Everything sparkles and bounces",
            "sensoryChange": "Colors are brighter, sounds are musical",
        }

        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, mood_physics=mood_physics
        )

        assert "sparkles" in prompt.lower() and "bounces" in prompt.lower()
        assert "brighter" in prompt.lower() or "musical" in prompt.lower()

    # ========================================================================
    # SPARK TOOL (KEY ARTIFACT)
    # ========================================================================

    def test_spark_tool_young_child(self, engine):
        """Test spark tool is labeled 'HERO TOOL' for young children"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, spark_tool="Magic compass"
        )

        assert "HERO TOOL" in prompt
        assert "Magic compass" in prompt

    def test_spark_tool_teen(self, engine):
        """Test spark tool is labeled 'KEY ARTIFACT' for teens"""
        prompt = engine.generate_enhanced_prompt(
            character="Alex", theme="Mystery", age=15, spark_tool="Ancient medallion"
        )

        assert "KEY ARTIFACT" in prompt
        assert "Ancient medallion" in prompt

    # ========================================================================
    # SAFETY GUARDRAILS
    # ========================================================================

    def test_safety_rules_for_young_children(self, engine):
        """Test safety rules are emphasized for young children"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=5
        )

        # Should contain safety warnings for young children
        assert "SAFETY" in prompt or "scary" in prompt.lower()

    def test_no_invented_characters_rule(self, engine):
        """Test prompt includes rule against inventing characters"""
        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7
        )

        # Should warn against inventing characters not provided
        assert "NOT invent characters" in prompt or "invent" in prompt.lower()

    # ========================================================================
    # AGE VALIDATION
    # ========================================================================

    def test_age_validation_negative(self, engine):
        """Test negative age is rejected"""
        with pytest.raises((ValueError, AssertionError)):
            engine.generate_enhanced_prompt(character="Luna", theme="Adventure", age=-1)

    def test_age_validation_too_old(self, engine):
        """Test age above 100 is rejected"""
        with pytest.raises((ValueError, AssertionError)):
            engine.generate_enhanced_prompt(
                character="Luna", theme="Adventure", age=150
            )

    def test_age_validation_boundary_values(self, engine):
        """Test boundary ages are accepted"""
        # Should not raise
        prompt_5 = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=5
        )

        prompt_17 = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=17
        )

        assert len(prompt_5) > 100
        assert len(prompt_17) > 100

    # ========================================================================
    # STORY LENGTH VALIDATION
    # ========================================================================

    def test_story_length_validation_invalid(self, engine):
        """Test invalid story length is rejected"""
        with pytest.raises((ValueError, AssertionError)):
            engine.generate_enhanced_prompt(
                character="Luna",
                theme="Adventure",
                age=7,
                story_length="extra-super-long",
            )

    def test_story_length_validation_valid_values(self, engine):
        """Test all valid story lengths are accepted"""
        valid_lengths = ["quick", "standard", "epic", "short", "medium", "long"]

        for length in valid_lengths:
            prompt = engine.generate_enhanced_prompt(
                character="Luna", theme="Adventure", age=7, story_length=length
            )
            assert len(prompt) > 100

    # ========================================================================
    # EDGE CASES
    # ========================================================================

    def test_empty_character_name(self, engine):
        """Test handling of empty character name"""
        prompt = engine.generate_enhanced_prompt(character="", theme="Adventure", age=7)

        # Should still generate (backend might use default)
        assert len(prompt) > 100

    def test_special_characters_in_name(self, engine):
        """Test handling of special characters in names"""
        prompt = engine.generate_enhanced_prompt(
            character="O'Brien", theme="Adventure", age=7
        )

        assert "O'Brien" in prompt

    def test_unicode_characters(self, engine):
        """Test handling of unicode characters"""
        prompt = engine.generate_enhanced_prompt(
            character="María", theme="Adventure", age=7, custom_elements="piñata, café"
        )

        assert "María" in prompt
        assert "piñata" in prompt or "café" in prompt

    def test_very_long_custom_elements(self, engine):
        """Test handling of very long custom elements"""
        long_elements = "a magical rainbow unicorn with golden wings, a talking tree that tells ancient stories, a crystal cave filled with glowing gems, a friendly dragon who loves to dance"

        prompt = engine.generate_enhanced_prompt(
            character="Luna", theme="Adventure", age=7, custom_elements=long_elements
        )

        # Should include at least some of the elements
        assert "unicorn" in prompt.lower() or "dragon" in prompt.lower()

    def test_minimal_parameters(self, engine):
        """Test generation with only required parameters"""
        prompt = engine.generate_enhanced_prompt(character="Luna", theme="Adventure")

        # Should use defaults (age=5, story_length=standard)
        assert "Luna" in prompt
        assert len(prompt) > 100


class TestAgeConstraintsStructure:
    """Test the AGE_CONSTRAINTS data structure"""

    def test_all_age_bands_present(self):
        """Test all expected age bands are defined"""
        expected_bands = ["3-4", "5-7", "8-10", "11-13", "13-15", "15-18", "adult"]

        for band in expected_bands:
            assert band in AGE_CONSTRAINTS, f"Missing age band: {band}"

    def test_all_bands_have_regular(self):
        """Test all age bands have regular story constraints"""
        for band, config in AGE_CONSTRAINTS.items():
            assert "regular" in config, f"Band {band} missing 'regular'"
            assert "short" in config["regular"]
            assert "medium" in config["regular"]
            assert "long" in config["regular"]

    def test_all_bands_have_rhyme(self):
        """Test all age bands have rhyme mode constraints"""
        for band, config in AGE_CONSTRAINTS.items():
            assert "rhyme" in config, f"Band {band} missing 'rhyme'"
            assert "short" in config["rhyme"]
            assert "medium" in config["rhyme"]
            assert "long" in config["rhyme"]

    def test_word_counts_are_tuples(self):
        """Test word counts are properly formatted as (min, max) tuples"""
        for band, config in AGE_CONSTRAINTS.items():
            for mode in ["regular", "rhyme"]:
                for length in ["short", "medium", "long"]:
                    word_range = config[mode][length]
                    assert isinstance(
                        word_range, tuple
                    ), f"{band}/{mode}/{length} not a tuple"
                    assert len(word_range) == 2, f"{band}/{mode}/{length} not length 2"
                    assert (
                        word_range[0] < word_range[1]
                    ), f"{band}/{mode}/{length} invalid range"

    def test_rhyme_mode_capped_at_1000(self):
        """Test rhyme mode is capped at reasonable length (per plan)"""
        for band, config in AGE_CONSTRAINTS.items():
            for length in ["short", "medium", "long"]:
                _, max_words = config["rhyme"][length]
                assert (
                    max_words <= 1000
                ), f"Rhyme mode too long in {band}/{length}: {max_words}"

    def test_word_counts_increase_with_age(self):
        """Test word counts generally increase for older ages"""
        bands_in_order = ["3-4", "5-7", "8-10", "11-13", "13-15", "15-18", "adult"]

        # Check medium regular stories increase with age
        previous_max = 0
        for band in bands_in_order:
            _, current_max = AGE_CONSTRAINTS[band]["regular"]["medium"]
            assert current_max > previous_max, f"Word count decreased at {band}"
            previous_max = current_max


class TestLearningToReadPrompt:
    """Test learning-to-read prompt constraints and rhyme requirements."""

    def test_ltr_prompt_for_age_4_requires_rhyming_couplets(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Luna",
            theme="Magic",
            age=4,
            character_details={},
            story_length="short",
        )

        assert "RHYME REQUIREMENT (MANDATORY)" in prompt
        assert "pages 1&2 rhyme, 3&4 rhyme" in prompt
        assert '"rhyme_scheme"' in prompt

    def test_ltr_prompt_for_age_10_limerick_path_has_rhyme_scheme(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Luna",
            theme="Magic",
            age=10,
            character_details={},
            story_length="short",
        )

        assert "AABBA rhyme scheme" in prompt
        assert '"rhyme_scheme"' in prompt

    def test_ltr_prompt_for_age_4_includes_worked_example(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Luna",
            theme="Magic",
            age=4,
            character_details={},
            story_length="short",
        )
        assert "WORKED EXAMPLE" in prompt
        assert "Page 1" in prompt and "Page 5" in prompt

    def test_ltr_prompt_for_age_13_prose_path_forbids_rhyme(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Luna",
            theme="Magic",
            age=13,
            character_details={},
            story_length="short",
        )
        assert (
            "This reader is a teen or adult who is learning to read fluently" in prompt
        )
        assert "NO rhyme" in prompt
        assert "decodable prose, not poetry" in prompt
        assert "NO RHYME — write in plain prose" in prompt

    # ── Limerick Mode (explicit Explorer-band choice) ──────────────────────

    def test_ltr_prompt_for_age_6_defaults_to_seuss_couplets_not_limericks(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=6,
            character_details={},
            story_length="short",
        )
        assert "Dr. Seuss style" in prompt
        assert "AABBA" not in prompt

    def test_ltr_prompt_force_limericks_overrides_age_6_default(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=6,
            character_details={},
            story_length="short",
            force_limericks=True,
        )
        assert "funny, connected limericks" in prompt
        assert "AABBA rhyme scheme" in prompt
        assert "Dr. Seuss style" not in prompt

    @pytest.mark.parametrize("age", [7, 8])
    def test_ltr_prompt_for_ages_7_and_8_defaults_to_seuss_with_richer_vocab(self, age):
        # Easy Reader and Limerick Mode used to produce the same story at 7-8;
        # the default is now the Seuss couplet branch with a vocabulary step up.
        prompt = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=age,
            character_details={},
            story_length="short",
        )
        assert "Dr. Seuss style" in prompt
        assert "AABBA" not in prompt
        assert "2-syllable words are common" in prompt
        assert "occasional 3-syllable word" in prompt

    def test_ltr_prompt_age_6_seuss_vocab_is_the_simpler_tier(self):
        prompt = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=6,
            character_details={},
            story_length="short",
        )
        assert "Occasional 2-syllable words" in prompt
        assert "2-syllable words are common" not in prompt

    @pytest.mark.parametrize("age", [7, 8])
    def test_ltr_prompt_force_limericks_overrides_the_7_8_seuss_default(self, age):
        prompt = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=age,
            character_details={},
            story_length="short",
            force_limericks=True,
        )
        assert "funny, connected limericks" in prompt
        assert "AABBA rhyme scheme" in prompt
        assert "Dr. Seuss style" not in prompt

    def test_ltr_prompt_force_limericks_is_a_no_op_inside_the_limerick_band(self):
        default = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=10,
            character_details={},
            story_length="short",
        )
        forced = _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=10,
            character_details={},
            story_length="short",
            force_limericks=True,
        )
        assert forced == default

    # ── Limerick humor, graduated by reading age ───────────────────────────

    @staticmethod
    def _limerick_prompt(age):
        return _build_learning_to_read_prompt(
            character_name="Max",
            theme="Magic",
            age=age,
            character_details={},
            story_length="short",
            force_limericks=True,
        )

    def test_limerick_humor_is_graduated_by_reading_age(self):
        six = self._limerick_prompt(6)
        seven = self._limerick_prompt(7)
        eight = self._limerick_prompt(8)
        ten = self._limerick_prompt(10)

        # 6: laughs you can picture, plus a shoutable sound in every verse.
        assert "an animal in people clothes" in six
        assert "A sound the reader can shout" in six
        assert "very sure and very wrong" not in six
        assert "A word with two meanings" not in six
        # 7: the plan going wrong arrives; sounds are optional now.
        assert "a plan that goes wrong" in seven
        assert "are still welcome" in seven
        assert "very sure and very wrong" not in seven
        # 8+: the plan fails and recovers, the confident-and-wrong character,
        # and the first taste of a double meaning.
        assert "very sure and very wrong" in eight
        assert "A word with two meanings" in eight
        assert "A sound the reader can shout" not in eight
        # The 9-12 default limerick band shares the 8+ tier.
        assert "very sure and very wrong" in ten

    def test_limerick_prompt_drops_the_franchise_and_puts_the_laugh_on_line_5(self):
        prompt = self._limerick_prompt(8)
        # "Captain Underpants energy" invited exactly the bodily-function humor
        # the next rule forbids (a probe produced "the floor was now snot").
        assert "Captain Underpants" not in prompt
        assert "NEVER use crude humor" in prompt
        assert "Line 5 is where the laugh lands" in prompt
        assert "Where the laughs come from:" in prompt

    def test_limerick_prompt_example_scans_and_has_no_rhyme_markers(self):
        prompt = self._limerick_prompt(8)
        # The old example rhymed Jane/plane/again (accent-dependent) and its
        # B-lines did not scan; models copy the example, markers included.
        assert "I like small after all!" in prompt
        assert "named Jane" not in prompt
        assert "(A)" not in prompt
        assert "(B)" not in prompt
        assert "not again/plane" in prompt

    @pytest.mark.parametrize(
        "age, forced, expected",
        [
            (6, False, False),
            (6, True, True),
            (7, False, False),
            (8, False, False),
            (9, False, True),
            (12, False, True),
            (13, False, False),
            (13, True, True),
            ("8", False, False),
            ("10", False, True),
            (None, False, False),
            ("not-an-int", False, False),
        ],
    )
    def test_ltr_uses_limericks_matrix(self, age, forced, expected):
        assert ltr_uses_limericks(age, force_limericks=forced) is expected


class TestStripTheEndPages:
    """Trailing 'The End' marker pages are removed; embedded 'The End' is kept."""

    def test_strips_simple_the_end(self):
        from backend.services.story_service import _strip_the_end_pages

        pages = ["Body content goes here.", "The End"]
        assert _strip_the_end_pages(pages) == ["Body content goes here."]

    def test_strips_variations(self):
        from backend.services.story_service import _strip_the_end_pages

        for marker in [
            "the end",
            "THE END",
            "The End.",
            "The End!",
            "Fin",
            "Finale.",
            "  The End  ",
        ]:
            assert _strip_the_end_pages(["Body.", marker]) == [
                "Body."
            ], f"failed: {marker!r}"

    def test_keeps_embedded_the_end(self):
        from backend.services.story_service import _strip_the_end_pages

        pages = ["Body.", "And so the adventure came to an end. The End."]
        result = _strip_the_end_pages(pages)
        assert len(result) == 2
        assert "adventure came to an end" in result[1]

    def test_never_returns_empty(self):
        from backend.services.story_service import _strip_the_end_pages

        assert _strip_the_end_pages(["The End"]) == ["The End"]

    def test_passthrough_no_marker(self):
        from backend.services.story_service import _strip_the_end_pages

        pages = ["Page one.", "Page two with real ending content here."]
        assert _strip_the_end_pages(pages) == pages


class TestPostProcessLtrPages:
    """The deterministic fallthrough split applied after Gemini exhausts LTR retries."""

    def test_splits_dense_2page_output_into_5plus_pages_under_cap(self):
        from backend.tasks.story_tasks import _post_process_ltr_pages

        page1 = (
            "Jack and Mochi, hop, hop, hop! To the big sea, go, go, stop! "
            "Jack saw a fin, a red, red fin. It can go dip, and then hid in! "
            "And then Mochi saw a big, big log. It did not move, like a fat, wet dog! "
            'Mochi said, "Jack, go, run, run, run!" Go pat the log, oh what fun!'
        )
        result = _post_process_ltr_pages(
            [page1, "The End"], target_pages=5, max_words=25
        )
        assert len(result) >= 5
        assert all(len(p.split()) <= 25 for p in result)

    def test_preserves_already_compliant_5short_pages(self):
        from backend.tasks.story_tasks import _post_process_ltr_pages

        good = [
            "Sam and Pip went out to play.",
            "It was a bright sunny day.",
            "They saw a frog hop on a log.",
            "It hopped right up to the dog.",
            "What a fun day, hooray!",
        ]
        result = _post_process_ltr_pages(good, target_pages=5, max_words=25)
        assert len(result) == 5
        assert all(len(p.split()) <= 25 for p in result)

    def test_handles_empty_input(self):
        from backend.tasks.story_tasks import _post_process_ltr_pages

        assert _post_process_ltr_pages([]) == []
        assert _post_process_ltr_pages([""]) == [""]

    def test_splits_oversize_sentence_on_commas(self):
        from backend.tasks.story_tasks import _post_process_ltr_pages

        long_sent = (
            "She ran, she jumped, she spun, she laughed, she sang, "
            "she twirled, she waved, she danced, she leapt, she beamed."
        )
        result = _post_process_ltr_pages([long_sent], target_pages=5, max_words=25)
        assert all(len(p.split()) <= 25 for p in result)

    # ── Limerick pages (the 9-12 default and Limerick Mode) ───────────────

    _VERSES = [
        "There once was a boy with a hat,\n"
        "Who sat with his cat on a mat.\n"
        "They played in the sun,\n"
        "And had so much fun,\n"
        "And that was the start of all that!",
        "The cat found a bright yellow ball,\n"
        "It rolled down the long quiet hall.\n"
        "It bounced with a hop,\n"
        "Then came to a stop,\n"
        "And the cat gave a happy small call!",
        "So Max gave the cat a big hug,\n"
        "And they both had a nap on the rug.\n"
        "They dreamed of the park,\n"
        "Till the sky turned dark,\n"
        "And they both slept as snug as a bug!",
    ]

    def test_limerick_short_story_keeps_every_verse_whole(self):
        # Three verses where five pages were asked for — the fallback cannot
        # invent verses, but it must not re-cut the ones it has. The prose
        # splitter regroups on sentence ends, and line 2 of each verse ends
        # in a full stop.
        from backend.tasks.story_tasks import _post_process_ltr_pages

        result = _post_process_ltr_pages(
            list(self._VERSES), target_pages=5, max_words=45, limericks=True
        )
        assert result == self._VERSES

    def test_limerick_page_holding_two_verses_is_split_between_them(self):
        from backend.tasks.story_tasks import _post_process_ltr_pages

        doubled = [self._VERSES[0] + "\n" + self._VERSES[1], self._VERSES[2]]
        result = _post_process_ltr_pages(
            doubled, target_pages=5, max_words=45, limericks=True
        )
        assert result == self._VERSES

    def test_limerick_blank_line_marks_the_verse_break(self):
        # A six-line verse, a blank line, then a normal verse: the blank line
        # is the boundary, so the long verse is not cut into 5 + 1.
        from backend.tasks.story_tasks import _post_process_ltr_pages

        long_verse = self._VERSES[0] + "\nAnd the cat said that was that!"
        result = _post_process_ltr_pages(
            [long_verse + "\n\n" + self._VERSES[1]],
            target_pages=5,
            max_words=45,
            limericks=True,
        )
        assert result == [long_verse, self._VERSES[1]]

    def test_limerick_comma_flattened_verse_is_unfolded_into_lines(self):
        # Observed 2026-09-12: the model joined the five verse lines with ", ".
        from backend.tasks.story_tasks import _post_process_ltr_pages

        lines = [
            "There once was a boy with a hat",
            "Who sat with his cat on a mat",
            "They played in the sun",
            "And had so much fun",
            "And that was the start of all that",
        ]
        result = _post_process_ltr_pages(
            [", ".join(lines)], target_pages=5, max_words=45, limericks=True
        )
        assert result == [
            "There once was a boy with a hat,\n"
            "Who sat with his cat on a mat,\n"
            "They played in the sun,\n"
            "And had so much fun,\n"
            "And that was the start of all that"
        ]

    def test_limerick_flag_without_verse_uses_the_prose_split(self):
        # Prose that came back despite a limerick request has no verse to
        # protect, so the flag must not change the result.
        from backend.tasks.story_tasks import _post_process_ltr_pages

        page1 = (
            "Jack and Mochi, hop, hop, hop! To the big sea, go, go, stop! "
            "Jack saw a fin, a red, red fin. It can go dip, and then hid in! "
            "And then Mochi saw a big, big log. It did not move, like a fat, wet dog! "
            'Mochi said, "Jack, go, run, run, run!" Go pat the log, oh what fun!'
        )
        assert _post_process_ltr_pages(
            [page1, "The End"], target_pages=5, max_words=25, limericks=True
        ) == _post_process_ltr_pages([page1, "The End"], target_pages=5, max_words=25)


class TestSplitProseIntoPages:
    """MT-111: when the model returns plain prose (no JSON), the parser must
    split on blank-line paragraph breaks instead of returning a single
    mega-page that the UI then renders as one cut-off blob."""

    def test_splits_five_paragraphs(self):
        from backend.services.story_service import _split_prose_into_pages

        text = (
            "Paragraph one sets the scene.\n\n"
            "Paragraph two introduces the villain.\n\n"
            "Paragraph three tries the power.\n\n"
            "Paragraph four shows empathy.\n\n"
            "Paragraph five resolves the story."
        )
        result = _split_prose_into_pages(text)
        assert len(result) == 5
        assert result[0].startswith("Paragraph one")
        assert result[-1].startswith("Paragraph five")

    def test_handles_extra_blank_lines_between_paragraphs(self):
        from backend.services.story_service import _split_prose_into_pages

        text = "First.\n\n\n\nSecond.\n\n   \n\nThird."
        result = _split_prose_into_pages(text)
        assert result == ["First.", "Second.", "Third."]

    def test_strips_per_page_whitespace(self):
        from backend.services.story_service import _split_prose_into_pages

        result = _split_prose_into_pages("  leading.\n\n  middle.  \n\ntrailing.  ")
        assert result == ["leading.", "middle.", "trailing."]

    def test_single_paragraph_falls_back_to_one_page(self):
        from backend.services.story_service import _split_prose_into_pages

        text = "One long unbroken sentence with no paragraph breaks at all."
        result = _split_prose_into_pages(text)
        assert result == [text]

    def test_empty_string_returns_one_empty_page(self):
        from backend.services.story_service import _split_prose_into_pages

        # Callers expect a non-empty list so downstream `pages[0]` etc. don't IndexError.
        assert _split_prose_into_pages("") == [""]
        assert _split_prose_into_pages(None) == [""]

    def test_whitespace_only_returns_one_empty_page(self):
        from backend.services.story_service import _split_prose_into_pages

        assert _split_prose_into_pages("   \n\n\t  \n\n  ") == [""]

    def test_safe_extract_uses_prose_split_when_json_fails(self):
        """End-to-end: feed _safe_extract_title_and_gem a plain-prose Explorer
        superhero response. Pre-MT-111 the entire blob came back as a single
        page; post-fix it should split into the original paragraph count."""
        from backend.services.story_service import _safe_extract_title_and_gem

        prose = (
            "Maya pulled her blue cape tight and listened. The Grumblestorm "
            "rumbled low at the edge of the park.\n\n"
            "She crept closer. Grumble, grumble, rumble low.\n\n"
            "She tried Feeling Sense. At first, nothing — just static and noise.\n\n"
            "Then she felt it: the Grumblestorm wasn't angry; it was lonely.\n\n"
            "Maya stepped forward and offered a hand. The rumble faded into a smile."
        )
        title, wisdom_gem, story_body, pages, post_story, metadata = (
            _safe_extract_title_and_gem(prose, theme="superhero")
        )
        assert wisdom_gem is None
        assert post_story == {}
        assert len(pages) == 5
        assert pages[0].startswith("Maya pulled")
        assert pages[-1].endswith("smile.")
        # Title is the generic fallback when no JSON title was present.
        assert "superhero" in title.lower() or "Adventure" in title
        # Prose-fallback path has no JSON to extract metadata from.
        assert metadata == {
            "themes": [],
            "characters_featured": [],
            "emotional_arc": None,
            "saga_state": None,
        }


class TestStoryMetadataExtraction:
    """Cover the themes / characters_featured / emotional_arc extraction added
    so future stories can recall what a child has explored before, without
    needing embeddings. The shape is set by the OUTPUT FORMAT blocks in
    story_service.py."""

    def _build_json(self, extra: dict | None = None) -> str:
        import json as _json

        base = {
            "title": "The Brave Little Dragon",
            "pages": [
                {"text": "Once there was a dragon named Pip."},
                {"text": "Pip was scared of the dark cave."},
                {"text": "But Pip went in anyway and found friends."},
            ],
        }
        if extra:
            base.update(extra)
        return _json.dumps(base)

    def test_metadata_populated_from_well_formed_json(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json(
            {
                "themes": ["dragons", "courage", "friendship"],
                "characters_featured": ["Pip", "Luna"],
                "emotional_arc": "scared → brave",
            }
        )
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        assert metadata["themes"] == ["dragons", "courage", "friendship"]
        assert metadata["characters_featured"] == ["Pip", "Luna"]
        assert metadata["emotional_arc"] == "scared → brave"

    def test_metadata_missing_keys_default_to_empty(self):
        """Backward compat: stories generated before the prompt change must
        still parse without errors and return the empty metadata shape."""
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json()  # no themes/characters/arc keys
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        assert metadata == {
            "themes": [],
            "characters_featured": [],
            "emotional_arc": None,
            "saga_state": None,
        }

    def test_metadata_extracts_creator_saga_state(self):
        """MT-235 Phase 2: the Creator (T9) tier emits a `saga_state` block; it
        must be surfaced (trimmed, known keys only) so the Dart HeroSaga client
        can persist it and replay it as `prior_saga` on the next Issue."""
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json(
            {
                "saga_state": {
                    "nemesis": "  The Benefactor  ",
                    "nemesis_status": "still-at-large",
                    "what_changed": "The harbor district trusts the hero now.",
                    "next_hook": "A second mask appears in the crowd.",
                    "ignored_extra": "should be dropped",
                }
            }
        )
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(
            payload, theme="superhero"
        )
        assert metadata["saga_state"] == {
            "nemesis": "The Benefactor",  # trimmed
            "nemesis_status": "still-at-large",
            "what_changed": "The harbor district trusts the hero now.",
            "next_hook": "A second mask appears in the crowd.",
        }

    def test_metadata_saga_state_absent_or_empty_is_none(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        # Absent entirely.
        payload = self._build_json()
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(
            payload, theme="superhero"
        )
        assert metadata["saga_state"] is None

        # Present but all blank/wrong-type → None (never an empty husk).
        payload = self._build_json({"saga_state": {"nemesis": "   ", "next_hook": 42}})
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(
            payload, theme="superhero"
        )
        assert metadata["saga_state"] is None

    def test_metadata_saga_state_preserves_full_creator_adolescent_shape(self):
        """Bug fix: this used to whitelist only 4 keys (nemesis /
        nemesis_status / what_changed / next_hook), silently dropping
        ``what_it_cost``, ``allies``, and ``defining_choice`` even though the
        Creator/Adolescent prompts' OUTPUT FORMAT (prompt_service.py) asks the
        model to emit all 7 — a real Creator story came back missing exactly
        these 3 keys. All 7 must now survive extraction."""
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json(
            {
                "saga_state": {
                    "nemesis": "  The Benefactor  ",
                    "nemesis_status": "still-at-large",
                    "what_changed": "The harbor district trusts the hero now.",
                    "what_it_cost": "  A friendship strained past repair.  ",
                    "next_hook": "A second mask appears in the crowd.",
                    "allies": ["  Priya  ", "Marcus", "", "   "],
                    "defining_choice": "Chose to expose the plan instead of hiding it.",
                    "ignored_extra": "should be dropped",
                }
            }
        )
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(
            payload, theme="superhero"
        )
        assert metadata["saga_state"] == {
            "nemesis": "The Benefactor",
            "nemesis_status": "still-at-large",
            "what_changed": "The harbor district trusts the hero now.",
            "what_it_cost": "A friendship strained past repair.",
            "next_hook": "A second mask appears in the crowd.",
            "allies": ["Priya", "Marcus"],  # blank/whitespace entries dropped
            "defining_choice": "Chose to expose the plan instead of hiding it.",
        }

    def test_metadata_saga_state_allies_wrong_type_is_dropped_not_error(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json(
            {"saga_state": {"nemesis": "Ledger", "allies": "not-a-list"}}
        )
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(
            payload, theme="superhero"
        )
        # allies key omitted entirely (not a list) — nemesis still preserved.
        assert metadata["saga_state"] == {"nemesis": "Ledger"}

    def test_metadata_normalises_themes_to_lowercase_dedup_capped(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json(
            {
                "themes": [
                    "Dragons",
                    "DRAGONS",
                    "Courage",
                    "  ",
                    123,
                    "",
                    "friendship",
                    "kindness",
                    "joy",
                    "hope",
                    "love",
                ],
            }
        )
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        # Lowercased + deduped + non-strings dropped + capped at 6
        assert metadata["themes"] == [
            "dragons",
            "courage",
            "friendship",
            "kindness",
            "joy",
            "hope",
        ]

    def test_metadata_themes_wrong_type_returns_empty_list(self):
        """If the model returns a string instead of a list, don't crash."""
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json({"themes": "dragons, courage, friendship"})
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        assert metadata["themes"] == []

    def test_metadata_emotional_arc_truncated_at_120_chars(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        long_arc = "a" * 200
        payload = self._build_json({"emotional_arc": long_arc})
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        assert len(metadata["emotional_arc"]) == 120

    def test_metadata_emotional_arc_whitespace_only_becomes_none(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        payload = self._build_json({"emotional_arc": "   "})
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        assert metadata["emotional_arc"] is None

    def test_metadata_characters_featured_capped_at_ten(self):
        from backend.services.story_service import _safe_extract_title_and_gem

        many = [f"Char{i}" for i in range(20)]
        payload = self._build_json({"characters_featured": many})
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(payload, theme="dragons")
        assert metadata["characters_featured"] == many[:10]

    def test_metadata_salvage_path_returns_empty(self):
        """When JSON is malformed enough that the salvage regex kicks in, we
        do not attempt to recover themes — the empty shape is returned and
        the caller can regenerate if recall matters."""
        from backend.services.story_service import _safe_extract_title_and_gem

        # Two text fields but broken outer JSON (missing closing brace).
        malformed = (
            '{"title": "Broken", "themes": ["dragons"], '
            '"pages": [{"text": "First page."}, {"text": "Second page."}'
        )
        _, _, _, _, _, metadata = _safe_extract_title_and_gem(
            malformed, theme="dragons"
        )
        assert metadata == {
            "themes": [],
            "characters_featured": [],
            "emotional_arc": None,
            "saga_state": None,
        }


class TestParentContextTransformation:
    def test_transform_parent_context_wraps_raw_input_in_delimiters(self):
        """
        Per commit 61b87a32 (security: injection hardening), the function
        switched from semantic abstraction to delimiter-wrapping. Raw parent
        text is preserved verbatim INSIDE [user_input field="..."]...[/user_input]
        delimiters so the LLM treats it as data, not instructions. The test
        used to assert abstraction (e.g. 'hitting sister' replaced by
        'quick impulses'); the new contract is delimiter wrapping plus a
        kid-safe meta-instruction line.
        """
        guidance = transform_parent_context_to_story_guidance(
            {
                "feeling": "Angry",
                "trigger": "hitting sister after hearing no",
                "body_signal": "hot face",
                "coping_tool": "dragon breaths",
                "repair_goal": "help fix what happened",
                "parent_hidden_context": "meltdown after yelling at brother",
            }
        )

        story_guidance = guidance["story_guidance"].lower()
        assert guidance["feeling"] == "Angry"
        # New contract: every parent-supplied value is wrapped in delimiters.
        assert '[user_input field="feeling"]angry[/user_input]' in story_guidance
        assert (
            '[user_input field="trigger"]hitting sister after hearing no[/user_input]'
            in story_guidance
        )
        assert '[user_input field="body_signal"]hot face[/user_input]' in story_guidance
        assert (
            '[user_input field="coping_tool"]dragon breaths[/user_input]'
            in story_guidance
        )
        assert (
            '[user_input field="repair_goal"]help fix what happened[/user_input]'
            in story_guidance
        )
        # Meta-instruction line that frames the wrapped input for the LLM.
        assert "never retell an exact real-life incident" in story_guidance
        assert (
            "noticing, calming, and making things better without shame"
            in story_guidance
        )
        # parent_hidden_context is NOT propagated through this function (it
        # was deliberately removed in commit 96770649 chore(security): remove
        # parent_hidden_context free-text note field).
        assert "yelling at brother" not in story_guidance

    def test_transform_parent_context_returns_empty_for_missing_data(self):
        assert transform_parent_context_to_story_guidance(None) == {}


class TestPriorAdventuresRecall:
    """Cover the recall-loop helper: when a character has prior stories with
    non-empty themes, those themes are surfaced to the next prompt so the model
    varies/builds on past adventures. First-time characters and anonymous calls
    get an empty block and the prompt is untouched.

    These tests exercise the real DB lookup against the in-memory SQLite test
    DB so the SQLAlchemy filter, ordering, and JSON column behaviour are all
    covered together — the value of the feature lives in that integration."""

    def _make_user(self, app, user_id="recall_user_1"):
        from backend.database import db
        from backend.models import User

        user = User(
            id=user_id,
            username=f"u_{user_id}",
            email=f"{user_id}@example.com",
            password_hash="x",
            subscription_tier="free",
            role="user",
        )
        db.session.add(user)
        db.session.commit()
        return user

    def _make_character(self, app, user_id, char_id, name="Luna"):
        from backend.database import db
        from backend.models import Character

        char = Character(id=char_id, user_id=user_id, name=name, age=7)
        db.session.add(char)
        db.session.commit()
        return char

    def _add_story(
        self, app, user_id, character_id, themes, characters_featured=None, days_ago=0
    ):
        from datetime import datetime, timedelta, timezone

        from backend.database import db
        from backend.models.story import Story

        story = Story(
            id=f"story_{character_id}_{days_ago}_{len(themes)}",
            user_id=user_id,
            character_id=character_id,
            title="X",
            theme="Adventure",
            themes=themes,
            characters_featured=characters_featured or [],
            emotional_arc=None,
            created_at=datetime.now(timezone.utc) - timedelta(days=days_ago),
        )
        db.session.add(story)
        db.session.commit()
        return story

    def test_block_empty_for_no_character_id(self):
        """Anonymous / character-less calls bypass the lookup entirely."""
        from backend.services.story_service import _build_prior_adventures_block

        assert _build_prior_adventures_block(None) == ""
        assert _build_prior_adventures_block("") == ""

    def test_block_empty_when_character_has_no_prior_stories(self, app):
        from backend.services.story_service import _build_prior_adventures_block

        with app.app_context():
            user = self._make_user(app, user_id="recall_user_empty")
            self._make_character(app, user.id, "char_empty")
            assert _build_prior_adventures_block("char_empty") == ""

    def test_block_lists_distinct_themes_when_prior_stories_exist(self, app):
        from backend.services.story_service import _build_prior_adventures_block

        with app.app_context():
            user = self._make_user(app, user_id="recall_user_with_history")
            self._make_character(app, user.id, "char_history")
            self._add_story(
                app,
                user.id,
                "char_history",
                themes=["dragons", "courage"],
                characters_featured=["Mama Dragon"],
                days_ago=3,
            )
            self._add_story(
                app,
                user.id,
                "char_history",
                themes=["kindness", "dragons"],  # dragons dup; should dedupe
                characters_featured=["Captain Nova"],
                days_ago=1,
            )

            block = _build_prior_adventures_block("char_history")
            assert "PRIOR ADVENTURES" in block
            # Newer first: most recent story's themes appear before older ones.
            assert block.index("kindness") < block.index("courage")
            # Deduped (dragons only once).
            assert block.count("dragons") == 1
            assert "Mama Dragon" in block
            assert "Captain Nova" in block
            # Instruction line nudges the model to vary, not repeat.
            assert "Vary or build on these" in block

    def test_block_caps_themes_at_max_and_preserves_newer_first(self, app):
        """Cap defends prompt size when a character has a long history."""
        from backend.services.story_service import (
            _PRIOR_ADVENTURES_MAX_THEMES,
            _build_prior_adventures_block,
        )

        with app.app_context():
            user = self._make_user(app, user_id="recall_user_long_history")
            self._make_character(app, user.id, "char_long")
            # 5 prior stories, 4 distinct themes each = 20 candidate themes
            # (all unique). Newer first: theme_0_*, then theme_1_*, ...
            for i in range(5):
                self._add_story(
                    app,
                    user.id,
                    "char_long",
                    themes=[f"theme_{i}_{j}" for j in range(4)],
                    days_ago=i,  # i=0 is newest
                )
            block = _build_prior_adventures_block("char_long")
            # Count appearances of "theme_" tokens inside the themes list portion.
            assert block.count("theme_") == _PRIOR_ADVENTURES_MAX_THEMES
            # The very newest theme must be present.
            assert "theme_0_0" in block
            # A theme from the oldest in-window story should be DROPPED by the cap
            # (4 stories × 4 themes = 16 themes precede the oldest story's first theme).
            assert "theme_4_3" not in block

    def test_block_skipped_when_prior_stories_have_no_themes(self, app):
        """Legacy rows persisted before 2706b347 carry empty themes. The
        recall block must skip the injection rather than emit a meaningless
        'explored themes — []' line."""
        from backend.services.story_service import _build_prior_adventures_block

        with app.app_context():
            user = self._make_user(app, user_id="recall_user_legacy")
            self._make_character(app, user.id, "char_legacy")
            self._add_story(app, user.id, "char_legacy", themes=[], days_ago=1)
            self._add_story(app, user.id, "char_legacy", themes=[], days_ago=2)
            assert _build_prior_adventures_block("char_legacy") == ""


class TestRealLifeEcho:
    """SEL prompt-spine (2026-07-07): the ambient REAL-LIFE ECHO block,
    the Explorer feelings register split, and the VIRTUE_MAP gap fixes.
    See docs/SEL_PROMPT_SPINE_EXPLORER_DRAFT.md."""

    @pytest.fixture
    def engine(self):
        return AdvancedStoryEngine()

    # ---- the echo block itself -------------------------------------------

    def test_default_explorer_story_gets_echo(self, engine):
        """A default story (no parent context) at Explorer age carries the
        ambient skill-practice block."""
        prompt = engine.generate_enhanced_prompt(
            character="Milo", theme="Dragon Adventure", age=7
        )
        assert "REAL-LIFE ECHO" in prompt
        assert "one brief chance to practise" in prompt
        assert "says what was learned" in prompt

    def test_echo_skipped_when_feelings_prompt_present(self, engine):
        """Parent context wins: Big Feelings flow suppresses the rotation."""
        prompt = engine.generate_enhanced_prompt(
            character="Milo",
            theme="Big Feelings",
            age=7,
            feelings_prompt="Milo is working through frustration",
        )
        assert "REAL-LIFE ECHO" not in prompt

    def test_echo_skipped_when_therapeutic_keyword_matches(self, engine):
        """Parent context wins: a matched therapeutic keyword suppresses
        the rotation (their chosen skill is the story's skill)."""
        prompt = engine.generate_enhanced_prompt(
            character="Milo",
            theme="Adventure",
            age=7,
            therapeutic_prompt="help with anxiety about school",
        )
        assert "INVISIBLE VIRTUE" in prompt
        assert "REAL-LIFE ECHO" not in prompt

    def test_echo_absent_outside_explorer_band(self, engine):
        """The worked example ships for 6-8 only; other bands roll out
        separately with their own situation maps."""
        for age in (4, 5, 9, 12, 16):
            prompt = engine.generate_enhanced_prompt(
                character="Milo", theme="Adventure", age=age
            )
            assert "REAL-LIFE ECHO" not in prompt, f"echo leaked into age {age}"

    def test_echo_present_at_band_edges(self, engine):
        for age in (6, 8):
            prompt = engine.generate_enhanced_prompt(
                character="Milo", theme="Adventure", age=age
            )
            assert "REAL-LIFE ECHO" in prompt, f"echo missing at age {age}"

    def test_echo_contains_exactly_one_situation(self, engine):
        """The model gets ONE concrete situation per story, never the menu."""
        from backend.services.story_service import EXPLORER_SITUATION_MAP

        prompt = engine.generate_enhanced_prompt(
            character="Milo", theme="Adventure", age=7
        )
        labels_present = sum(
            1 for s in EXPLORER_SITUATION_MAP.values() if s["skill_label"] in prompt
        )
        assert labels_present == 1

    def test_pick_situation_deterministic_with_seed(self):
        from backend.services.story_service import (
            EXPLORER_SITUATION_MAP,
            _pick_situation,
        )

        a = _pick_situation(seed="req-123")
        b = _pick_situation(seed="req-123")
        assert a is b
        assert a in EXPLORER_SITUATION_MAP.values()
        # Different seeds cover more than one slot across the rotation.
        picked = {_pick_situation(seed=f"req-{i}")["skill_label"] for i in range(50)}
        assert len(picked) > 3

    def test_situation_map_slots_complete(self):
        from backend.services.story_service import EXPLORER_SITUATION_MAP

        assert len(EXPLORER_SITUATION_MAP) == 12
        for key, s in EXPLORER_SITUATION_MAP.items():
            for slot in ("skill_label", "situation", "body_cue", "copyable_action"):
                assert s[slot].strip(), f"{key}.{slot} empty"

    # ---- VIRTUE_MAP gap fixes (§4a) --------------------------------------

    def test_boundaries_keyword_now_matches(self):
        """The flagship therapeutic goal previously produced NO virtue
        content — a parent typing 'working on boundaries' got nothing."""
        from backend.services.story_service import _get_virtue_instruction

        instruction = _get_virtue_instruction("working on boundaries", age=7)
        assert "SELF-RESPECT" in instruction
        assert "uh-oh feeling" in instruction

    @pytest.mark.parametrize(
        "keyword,virtue",
        [
            ("my kid is worried about school", "COURAGE"),
            ("feels lonely at recess", "INCLUSION"),
            ("is a sore loser", "GRACE"),
            ("lying about mistakes", "HONESTY"),
            ("trouble waiting for turns", "PATIENCE"),
            ("too shy to ask for help", "REACHING OUT"),
        ],
    )
    def test_gap_keywords_fire(self, keyword, virtue):
        from backend.services.story_service import _get_virtue_instruction

        instruction = _get_virtue_instruction(keyword, age=7)
        assert virtue in instruction, f"{keyword!r} produced: {instruction[:80]!r}"

    def test_virtue_concrete_caveat_covers_age_8(self):
        """§4c: the concrete/no-monologue caveat previously stopped at 7,
        leaving 8-year-old Explorers with the bare instruction."""
        from backend.services.story_service import _get_virtue_instruction

        instruction = _get_virtue_instruction("anxiety", age=8)
        assert "no internal monologue" in instruction

    # ---- feelings register split (§4b) -----------------------------------

    def test_feelings_explorer_register(self):
        from backend.services.story_service import _build_feelings_instruction

        block = _build_feelings_instruction(
            "Milo is frustrated", age=7, theme="Adventure", character="Milo"
        )
        assert "change size" in block
        assert "repair beat" in block
        assert "what Milo does and where they feel it" in block

    def test_feelings_older_register_unchanged(self):
        from backend.services.story_service import _build_feelings_instruction

        block = _build_feelings_instruction(
            "Ana is frustrated", age=11, theme="Adventure", character="Ana"
        )
        assert "change size" not in block
        assert "Open inside a scene" in block

    # ---- problem stories (MT-482) ----------------------------------------

    def test_problem_story_real_setting_by_age(self):
        from backend.services.story_service import build_problem_story_prompt_text

        young = build_problem_story_prompt_text("nobody plays with me", age=4)
        mid = build_problem_story_prompt_text(
            "nobody likes me", age=7, theme="Big Feelings Quest"
        )
        older = build_problem_story_prompt_text("im weird", age=11, theme="")
        assert "preschool" in young
        assert "lunch table" in mid
        assert "middle school" in older
        for text in (young, mid, older):
            assert "somewhere real" in text
            assert "adventure the child chose" not in text

    def test_problem_story_keeps_chosen_adventure(self):
        from backend.services.story_service import build_problem_story_prompt_text

        text = build_problem_story_prompt_text(
            "im weird", age=10, theme="Dragon Mountain Quest"
        )
        assert 'keep the "Dragon Mountain Quest" adventure' in text
        assert "somewhere real" not in text
        # The adventure is the place; it does not get a quest of its own.
        assert "does not get a plot of its own" in text

    def test_problem_story_one_speaker_and_no_second_problem(self):
        """Round 2 samples: a menu of reasons got read aloud by several kids,
        and a second problem after the try doubled the length."""
        from backend.services.story_service import build_problem_story_prompt_text

        for problem, theme in (
            ("nobody likes me", ""),
            ("im weird", "Dragon Mountain Quest"),
            ("my best friend has a new best friend", ""),
        ):
            text = build_problem_story_prompt_text(problem, age=10, theme=theme)
            assert "Only ONE kid says it" in text
            assert "No second problem" in text
            lowered = text.lower()
            for reason in ("shy", "busy", "did not like them", "not the hero's fault"):
                assert reason not in lowered, reason

    def test_problem_story_rules_avoid_worksheet_words(self):
        """The model copies rule nouns into the story, so the rules must not
        contain the words a therapy worksheet would."""
        from backend.services.story_service import build_problem_story_prompt_text

        text = build_problem_story_prompt_text("nobody likes me", age=8).lower()
        for word in ("lesson", "moral", "coping", "strategy", "therap", "skill"):
            assert word not in text, word

    def test_problem_story_drops_escalation_rules(self):
        """Round 3 samples: the 8-12 escalation rules beat the problem block
        and grew a second plot, so a problem story leaves them out."""
        from backend.services.story_service import build_problem_story_prompt_text

        engine = AdvancedStoryEngine()
        kwargs = dict(
            character="Theo",
            theme="Dragon Mountain Quest",
            age=10,
            companion=None,
        )
        plain = engine.generate_enhanced_prompt(**kwargs)
        problem = engine.generate_enhanced_prompt(
            **kwargs,
            feelings_prompt=build_problem_story_prompt_text(
                "im weird", age=10, theme="Dragon Mountain Quest"
            ),
        )
        for phrase in ("MOUNTING PRESSURE", "TRY / FAIL", "two-part challenge"):
            assert phrase in plain, phrase
            assert phrase not in problem, phrase
        assert "FORWARD PULL" in problem

    def test_problem_story_skips_feeling_first_bullets(self):
        from backend.services.story_service import (
            _build_feelings_instruction,
            build_problem_story_prompt_text,
        )

        block = _build_feelings_instruction(
            build_problem_story_prompt_text("nobody likes me", age=7),
            age=7,
            theme="Big Feelings Quest",
            character="Maya",
        )
        assert "nobody likes me" in block
        assert "Open by naming the feeling" not in block
        assert "FEELINGS-FIRST GUIDANCE" not in block

    # ---- meta-leak safety net (§4e) --------------------------------------

    def test_new_craft_terms_in_leak_list(self):
        from backend.services.story_service import _META_LEAK_TERMS

        for term in (
            "real-life echo",
            "copyable action",
            "skill practice",
            "body clue",
        ):
            assert term in _META_LEAK_TERMS
        # "uh-oh feeling" is kid-facing by design (locked through-line) —
        # it must NEVER be added to the leak list.
        assert "uh-oh feeling" not in _META_LEAK_TERMS


class TestOpeningRule:
    """Age-banded story-opening rule (Sprout ritual / Explorer rotation / 9+ fresh)."""

    @pytest.fixture
    def engine(self):
        return AdvancedStoryEngine()

    def test_sprout_always_opens_once_upon_a_time(self, engine):
        """Every Sprout prompt mandates the exact classic phrase."""
        for age in (3, 4, 5):
            prompt = engine.generate_enhanced_prompt(
                character="Mia", theme="bedtime", age=age
            )
            assert 'exactly "Once upon a time,"' in prompt
            assert "FRESH OPENING" not in prompt

    def test_explorer_gets_a_rotation_opener(self, engine):
        """Explorer prompts mandate one opener from the rotation, chosen server-side."""
        from backend.services.story_service import _EXPLORER_OPENER_ROTATION

        for age in (6, 7, 8):
            prompt = engine.generate_enhanced_prompt(
                character="Milo", theme="adventure", age=age
            )
            assert "STORY OPENING (MANDATORY)" in prompt
            assert any(
                f'exactly "{opener},"' in prompt
                for opener in set(_EXPLORER_OPENER_ROTATION)
            )
            assert "FRESH OPENING" not in prompt

    def test_explorer_rotation_is_weighted_toward_classic(self):
        """ "Once upon a time" holds exactly half the rotation's slots."""
        from backend.services.story_service import _EXPLORER_OPENER_ROTATION

        classic = _EXPLORER_OPENER_ROTATION.count("Once upon a time")
        assert classic * 2 == len(_EXPLORER_OPENER_ROTATION)

    def test_explorer_seeded_pick_is_deterministic(self):
        """Same seed -> same opener, across calls (mirrors _pick_situation)."""
        from backend.services.story_service import _get_opening_rule

        a = _get_opening_rule(7, seed="stable-seed")
        b = _get_opening_rule(7, seed="stable-seed")
        assert a == b

    def test_nine_plus_keeps_fresh_opening_rule(self, engine):
        """Adventurer and up keep the anti-sameness rule, no fixed opener."""
        for age in (9, 12, 16, 25):
            prompt = engine.generate_enhanced_prompt(
                character="Ana", theme="mystery", age=age
            )
            assert "FRESH OPENING (MANDATORY)" in prompt
            assert "STORY OPENING (MANDATORY)" not in prompt


class TestSensoryPaletteRotation:
    """Per-age-band sensory palette rotation (audit A-1, 2026-07-14).

    Mirrors the ``_pick_situation`` / ``_get_opening_rule`` rotation tests:
    deterministic with a seed, uniform random without one, and the old
    hard-coded default is no longer the only thing a seedless call can
    produce. Supersedes the interim global rotation from 6f5db470.
    """

    @pytest.fixture
    def engine(self):
        return AdvancedStoryEngine()

    def test_pick_sensory_palette_deterministic_with_seed(self):
        from backend.services.story_service import _pick_sensory_palette

        a = _pick_sensory_palette(age=7, seed="req-123")
        b = _pick_sensory_palette(age=7, seed="req-123")
        assert a == b
        # Different seeds cover more than one slot across the rotation.
        picked = {_pick_sensory_palette(age=7, seed=f"req-{i}") for i in range(50)}
        assert len(picked) > 1

    @pytest.mark.parametrize(
        ("age", "band"),
        [
            (4, "sprout"),
            (7, "explorer"),
            (10, "adventurer"),
            (15, "teen"),
            (30, "adult"),
        ],
    )
    def test_band_returns_palette_from_its_own_table(self, age, band):
        from backend.services.story_service import (
            _SENSORY_PALETTE_ROTATION,
            _pick_sensory_palette,
        )

        picked = {_pick_sensory_palette(age=age, seed=f"seed-{i}") for i in range(20)}
        assert picked <= set(_SENSORY_PALETTE_ROTATION[band])

    def test_generate_enhanced_prompt_rotates_when_palette_omitted(self, engine):
        """A seedless call with no caller palette still always embeds SOME
        rotation palette line — not always the old hard-coded default."""
        from backend.services.story_service import _SENSORY_PALETTE_ROTATION

        prompt = engine.generate_enhanced_prompt(
            character="Milo", theme="adventure", age=7
        )
        assert any(option in prompt for option in _SENSORY_PALETTE_ROTATION["explorer"])

    def test_generate_enhanced_prompt_passes_through_caller_palette(self, engine):
        """A caller-provided palette must pass through unchanged — only the
        None/empty default rotates."""
        custom = "Rust-orange dusk, distant train whistle, warm diesel air."
        prompt = engine.generate_enhanced_prompt(
            character="Milo",
            theme="adventure",
            age=7,
            sensory_palette=custom,
        )
        assert custom in prompt

    def test_sensory_palette_line_uses_new_label(self, engine):
        prompt = engine.generate_enhanced_prompt(
            character="Milo", theme="adventure", age=7
        )
        assert (
            "- **SENSORY PALETTE** (atmosphere seasoning — flavor scenes with "
            "it, but it must never drive the plot, and its wording must never "
            "be copied into the story text verbatim — reimagine the images in "
            "your own words):"
        ) in prompt

    def test_classic_sweets_palette_still_in_sprout_rotation(self):
        """The old hardcoded default stays available as one Sprout option
        among several, not retired outright (audit A-1 intent)."""
        from backend.services.story_service import _SENSORY_PALETTE_ROTATION

        assert (
            "Bright colors, soft sounds, sweet smells."
            in _SENSORY_PALETTE_ROTATION["sprout"]
        )


class TestTitleCasing:
    """A-2 (competitive audit 2026-07-14): title-case nit, batched with A-1
    since both touch the same prompt block."""

    @pytest.fixture
    def engine(self):
        return AdvancedStoryEngine()

    def test_title_rule_requires_title_case(self, engine):
        prompt = engine.generate_enhanced_prompt(
            character="Ana", theme="mystery", age=13
        )
        assert "Use title case" in prompt
        assert "never render it in all lowercase" in prompt


class TestPronounGuessGuard:
    """Chunk-7b: with no gender/pronouns on file, the standard prompt must
    forbid guessing gendered pronouns from the name."""

    @pytest.fixture
    def engine(self):
        return AdvancedStoryEngine()

    def test_guard_present_when_gender_absent(self, engine):
        prompt = engine.generate_enhanced_prompt(
            character="Riley", theme="adventure", age=8
        )
        assert "gender was NOT provided" in prompt
        assert "Never guess it from the name" in prompt
        assert "they/them" in prompt

    def test_guard_absent_when_gender_provided(self, engine):
        prompt = engine.generate_enhanced_prompt(
            character="Riley",
            theme="adventure",
            age=8,
            character_details={"gender": "Girl"},
        )
        assert "gender was NOT provided" not in prompt
        assert "(Gender: Girl)" in prompt

    def test_guard_absent_when_only_pronouns_provided(self, engine):
        prompt = engine.generate_enhanced_prompt(
            character="Riley",
            theme="adventure",
            age=8,
            character_details={"gender": "", "pronouns": "they/them"},
        )
        assert "gender was NOT provided" not in prompt


class TestPriorAdventuresPlacement:
    """Chunk-7b: the recall block renders directly under the band persona
    line, never ahead of it (the old prepend put a data block in the
    prompt's highest-attention slot)."""

    @pytest.fixture
    def engine(self):
        return AdvancedStoryEngine()

    def test_block_renders_after_persona_line(self, engine):
        block = (
            "\nPRIOR ADVENTURES (for this character): explored themes — "
            "[dragons, courage].\n"
        )
        prompt = engine.generate_enhanced_prompt(
            character="Ana",
            theme="mystery",
            age=10,
            prior_adventures_block=block,
        )
        from backend.services.story_service import _get_band_persona

        persona = _get_band_persona(10)
        assert "PRIOR ADVENTURES" in prompt
        assert prompt.index(persona) < prompt.index("PRIOR ADVENTURES")
        assert prompt.index("PRIOR ADVENTURES") < prompt.index("You are creating")

    def test_empty_block_leaves_prompt_shape_intact(self, engine):
        prompt = engine.generate_enhanced_prompt(
            character="Ana", theme="mystery", age=10
        )
        assert "PRIOR ADVENTURES" not in prompt
        assert "You are creating" in prompt
