import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:io';
import 'package:story_weaver_app/services/feelings_ambient_service.dart';
import 'package:story_weaver_app/services/parent_recap_service.dart';
import 'package:story_weaver_app/services/api_service_manager.dart';
import 'package:story_weaver_app/services/achievement_service.dart';
import 'package:story_weaver_app/services/app_tts_service.dart';
import 'package:story_weaver_app/story_result_screen.dart';
import 'package:story_weaver_app/story_illustration_service.dart';
import 'package:story_weaver_app/pick_a_path_adventure_screen.dart';
import 'package:story_weaver_app/models.dart';
import 'package:story_weaver_app/config/feature_flags.dart';
import 'package:story_weaver_app/models/api_error.dart';
import 'package:story_weaver_app/utils/character_limit_handler.dart';
import 'package:story_weaver_app/models/story_generation_result.dart'
    show StoryGenerationCancelled;
import 'package:story_weaver_app/screens/wizard_story_screen.dart';
import 'package:story_weaver_app/services/child_profile_service.dart';
import 'package:story_weaver_app/services/chronicle_service.dart';
import 'package:story_weaver_app/services/illustration_preference_service.dart';
import 'package:story_weaver_app/data/band_story_defaults.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';
import 'package:story_weaver_app/theme/app_theme.dart';
import 'package:story_weaver_app/widgets/archetype_card.dart' show ArchetypeData;
import 'package:story_weaver_app/widgets/breathing_avatar.dart';
import 'package:story_weaver_app/widgets/magic_orb.dart';
import 'package:story_weaver_app/widgets/magical_float.dart';
import 'package:story_weaver_app/widgets/magical_loading_view.dart';
import 'package:story_weaver_app/widgets/image_make_magic_button.dart';
import 'package:story_weaver_app/data/scenario_data.dart';
import 'package:story_weaver_app/providers/subscription_provider.dart';
import 'package:story_weaver_app/providers/hero_profile_provider.dart';
import 'package:story_weaver_app/providers/hero_saga_provider.dart';
import 'package:story_weaver_app/subscription_models.dart';
import 'superhero_entry_screen.dart';
import 'wizard_data_mapper.dart';
import '../../widgets/magic_ear_button.dart';
import '../../widgets/adventurer_character_sheet.dart';
import '../../widgets/mission_ready_button.dart';
import '../../utils/motion_utils.dart';
import '../../services/onboarding_service.dart';
import '../../widgets/bedtime_launch_sheet.dart';
import '../../widgets/safe_asset_image.dart';
import '../../utils/distress_detector.dart';
import '../../widgets/crisis_resources_panel.dart';

/// Step 4: Magic Review & Launch
/// Updated with audio prompts and consistent magical typography.
class MagicReviewStep extends ConsumerStatefulWidget {
  final WizardData wizardData;
  final VoidCallback? onGoBack;

  /// Navigate back AND jump to a specific HeroCreatorStep sub-step.
  /// 0=Hero, 1=Team, 2=Place, 3=Story type (Make Magic)
  final void Function(int subStep)? onGoToSubStep;
  const MagicReviewStep({
    super.key,
    required this.wizardData,
    this.onGoBack,
    this.onGoToSubStep,
  });
  @override
  ConsumerState<MagicReviewStep> createState() => _MagicReviewStepState();
}

class _MagicReviewStepState extends ConsumerState<MagicReviewStep> {
  bool _isGenerating = false;
  // Double-submit guard: set synchronously at the very top of
  // _launchStoryCreation, BEFORE the first await. _isGenerating only flips true
  // after several awaits (getCountdownCount → getRecentFeeling →
  // subscription reads), so a 2nd tap during that window used to slip past the
  // guard and start a 2nd Celery task + 2nd screen. This bridges the gap until
  // _isGenerating takes over. Reset on every abort/error/finally path so a
  // failed attempt never permanently locks the Create-Story button.
  bool _launchInProgress = false;
  String? _generationError;
  late String _loadingStatus;

  // PERF-01 "honest progress": the largest accumulated streamed partial-story
  // length seen so far (characters), and the story-length tier used to scale it
  // into a 0..1 progress fraction.
  int _partialChars = 0;
  String _storyLengthTier = 'standard';

  // PERF-01 streaming preview: the latest readable-prose snapshot of the
  // in-flight story (the backend emits a cleaned title+pages prose view, not
  // raw JSON). Rendered inside MagicalLoadingView so the child starts reading
  // their story's opening within seconds. NOTE: this is pre-moderation model
  // output — kill-switch: FeatureFlags.partialStoryPreviewEnabled.
  String _partialProse = '';

  // PERF-04: the backend Celery task id for the in-flight generation, captured
  // via generateStory(onTaskId:). Lets the Cancel button abandon the task so
  // the worker stops before the next (re)generation / moderation phase.
  String? _activeTaskId;
  final StoryIllustrationService _illustrationService =
      StoryIllustrationService();
  IllustrationPreference _illustrationPreference = IllustrationPreference.full;

  // 3-2-1 countdown state
  bool _showCountdown = false;
  int _countdownNumber = 3;
  Timer? _countdownTimer;

  // Tracks the most recent text we asked TTS to speak on the launch screen,
  // so rebuilds don't re-fire the same prompt. Speaks again only if the
  // recap content actually changed (e.g. user edited a field and returned).
  String? _lastSpokenLaunchPrompt;

  /// PERF-01: maps the accumulated streamed-text length into a 0..1 progress
  /// fraction for [MagicalLoadingView]. Returns null until the first partial
  /// arrives, so the loading view stays on its blind-timer fallback during the
  /// initial pre-stream wait (queueing, prompt assembly) instead of sitting at
  /// a stuck 0%.
  ///
  /// Heuristic: each length tier has an expected final character count (a rough
  /// average of generated story bodies). progress = receivedChars / expected,
  /// clamped to [0, 0.95] so the indicator never claims "Almost ready!" before
  /// generation actually completes. Monotonicity is guaranteed because
  /// [_partialChars] only ever increases (see the onPartial handler).
  double? get _honestProgress {
    if (_partialChars <= 0) return null;
    // Approximate finished-story body lengths per tier (characters). These are
    // deliberately generous so a long story doesn't peg the bar early; a short
    // one simply reaches the 0.95 cap sooner.
    const expectedChars = <String, int>{
      'quick': 1400,
      'short': 1400,
      'standard': 2600,
      'long': 4200,
      'epic': 4200,
    };
    final expected = expectedChars[_storyLengthTier] ?? 2600;
    return (_partialChars / expected).clamp(0.0, 0.95);
  }

  /// PERF-01 streaming preview: the prose snapshot for [MagicalLoadingView],
  /// or null (hides the panel) before the first partial arrives / when the
  /// preview flag is off (in which case [_partialProse] stays empty).
  String? get _partialTextForLoadingView =>
      _partialProse.isEmpty ? null : _partialProse;

  /// PERF-04: the user tapped Cancel during generation. Tell the backend to
  /// abandon the in-flight task (best-effort, fire-and-forget) and drop the
  /// loading view. Safe before a task id has arrived — cancelTask no-ops then.
  void _cancelGeneration() {
    final taskId = _activeTaskId;
    if (taskId != null && taskId.isNotEmpty) {
      unawaited(ApiServiceManager.cancelTask(taskId));
    }
    if (mounted) setState(() => _isGenerating = false);
  }

  void _jumpToHero() => widget.onGoToSubStep?.call(0);
  void _jumpToCompanions() => widget.onGoToSubStep?.call(1);
  void _jumpToScene() => widget.onGoToSubStep?.call(2);
  void _jumpToStoryType() => widget.onGoToSubStep?.call(3);

  Widget _buildPickSomethingNewButton({Color color = Colors.white70}) {
    return TextButton.icon(
      onPressed: _jumpToCompanions,
      icon: Icon(Icons.refresh_rounded, size: 16, color: color),
      // Audit F-03: label now matches destination — the button only routes
      // to the Companions step. The generic "Pick something new" implied
      // any aspect could be changed, but a child wanting to edit a name
      // or mission landed on the wrong step.
      label: Text(
        'Change companions',
        style: GoogleFonts.nunito(
          color: color,
          fontSize: 14,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.none,
        ),
      ),
      style: TextButton.styleFrom(
        foregroundColor: color,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Future<String?> _resolveInteractiveUserId() async {
    final api = ApiServiceManager();
    var userId = await api.getUserId();
    if (userId != null && userId.isNotEmpty) {
      return userId;
    }

    await ApiServiceManager.resetAndReauthenticate();
    userId = await api.getUserId();
    return userId != null && userId.isNotEmpty ? userId : null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.wizardData.characterAge >= 10) {
      _loadingStatus = 'Your adventure is being written...';
    } else if (widget.wizardData.characterAge >= 7) {
      _loadingStatus = 'Your story is coming to life!';
    } else {
      _loadingStatus = 'Making your story! 🌟';
    }
    IllustrationPreferenceService.load().then((pref) {
      if (mounted) setState(() => _illustrationPreference = pref);
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    AppTtsService.instance.stop();
    // PERF-04: if the user navigates away mid-generation (back button / route
    // pop) instead of tapping Cancel, still abandon the in-flight task so the
    // worker stops rather than finishing a story nobody will see. Mirrors the
    // quick-story / bedtime cancel-on-dispose parity. No-ops once _activeTaskId
    // has been cleared on completion.
    final taskId = _activeTaskId;
    if (taskId != null) {
      unawaited(ApiServiceManager.cancelTask(taskId));
    }
    super.dispose();
  }

  String get _scenarioImage {
    if (widget.wizardData.selectedScenario != null) {
      final scenario =
          ScenarioData.getById(widget.wizardData.selectedScenario!);
      if (scenario != null) {
        // MT-262: serve the age-appropriate illustration, not the shared-root
        // (babyish) art. illustrationForAge returns an already-prefixed
        // scenes/<band>/ path for Explorer+/Adventurer+, or the bare
        // illustration/sproutIllustration which still needs the assets/ prefix.
        final path =
            scenario.illustrationForAge(widget.wizardData.characterAge);
        return path.startsWith('assets/') ? path : 'assets/$path';
      }
    }
    return 'assets/images/scenarios/magic_door.webp';
  }

  String? get _companionImage {
    if (widget.wizardData.selectedCompanions.isNotEmpty) {
      final firstComp = widget.wizardData.selectedCompanions.first;
      // Legacy global companion IDs that use the _normal.jpg naming scheme.
      // Note: 'robin' is intentionally excluded — it is a real band companion
      // (Sprout/Explorer/Adventurer) and resolves via the band-specific branch
      // below to assets/images/companions/<band>/robin.png.
      const legacyIds = {
        'dragon',
        'owl',
        'cat',
        'dog',
        'unicorn',
        'fox',
      };
      if (legacyIds.contains(firstComp)) {
        return 'assets/images/companions/${firstComp}_normal.jpg';
      }
      // IDs like 'sprout/fluffy_dragon' already embed their band subfolder.
      if (firstComp.contains('/')) {
        return 'assets/images/companions/$firstComp.webp';
      }
      // Band-specific bare IDs (e.g. 'ember_dragon', 'moon_owl') — derive band
      // from the character's age.
      if (!firstComp.startsWith('character_') &&
          !widget.wizardData.petPhotos.containsKey(firstComp)) {
        final band = ageBandFromAge(widget.wizardData.characterAge);
        return 'assets/images/companions/${band.name}/$firstComp.webp';
      }
    }
    if (widget.wizardData.companionNames.isNotEmpty &&
        widget.wizardData.petPhotos.isNotEmpty) {
      final petName = widget.wizardData.companionNames.firstWhere(
        (name) => widget.wizardData.petPhotos.containsKey(name),
        orElse: () => '',
      );
      if (petName.isNotEmpty) {
        return widget.wizardData.petPhotos[petName];
      }
    }
    return null;
  }

  String get _scenarioLabel {
    if (widget.wizardData.selectedScenario == null) return 'Magical Adventure';
    final scenario = ScenarioData.getById(widget.wizardData.selectedScenario!);
    if (scenario == null) return 'Magical Adventure';
    return scenario.titleForAge(widget.wizardData.characterAge);
  }

  /// Shows a 3-2-1 countdown (first 3 launches) then delegates to [_doLaunchStoryCreation].
  void _launchStoryCreation() async {
    if (_showCountdown || _isGenerating || _launchInProgress) return;
    if (!widget.wizardData.isComplete) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please complete all steps first!'),
          backgroundColor: AppColors.warning));
      return;
    }
    // Safety net: this is the single choke point every story-generation submit
    // funnels through, so it's where the child's committed custom premise
    // (customElements — set via the mic, Imagine It, or the band-adaptive input)
    // is scanned for clear distress before generating. Non-blocking — offering
    // crisis resources never prevents the story (see distress_detector). The
    // crisis sheet is a modal bottom sheet, so it blocks the Create-Story button
    // beneath it and can't open a double-launch window.
    if (containsDistressSignal(widget.wizardData.customElements)) {
      await showCrisisResourcesSheet(context);
      if (!mounted) return;
    }
    // Synchronously claim the launch BEFORE any await so a rapid 2nd tap is
    // rejected by the guard above. Plain assignment (no setState) — this flag
    // only gates re-entry; the loader UI stays driven by _isGenerating so the
    // 3-2-1 countdown screen is not pre-empted by the loading view.
    _launchInProgress = true;
    // Clear the wizard draft — the user has committed to launching a story.
    unawaited(clearWizardDraft());
    // Stop any in-flight TTS (e.g. the Sprout recap narration) before the
    // countdown or navigation — prevents the recap and countdown speaking at once.
    unawaited(AppTtsService.instance.stop());
    // Skip countdown for reduced-motion or Sprout (Sprout has its own GO! screen).
    final band =
        Theme.of(context).extension<AgeBandThemeData>() ?? explorerTheme;
    final reduceMotion = MotionPrefs.reduceMotion(context);
    final onboarding = OnboardingService();
    final count = await onboarding.getCountdownCount();
    if (!mounted) return;
    if (!reduceMotion &&
        !band.band.isMature &&
        band.band != AgeBand.sprout &&
        count < 3) {
      await onboarding.incrementCountdownCount();
      // Speak phrase asynchronously — don't await so countdown runs concurrently.
      AppTtsService.instance.speak('3... 2... 1... Let the magic begin!');
      setState(() {
        _showCountdown = true;
        _countdownNumber = 3;
      });
      // Drive numbers 3 → 2 → 1 at 550ms intervals, then dismiss and launch.
      int num = 3;
      _countdownTimer = Timer.periodic(const Duration(milliseconds: 550), (t) {
        num--;
        if (num <= 0) {
          t.cancel();
          if (!mounted) return;
          setState(() => _showCountdown = false);
          _doLaunchStoryCreation();
        } else {
          if (!mounted) {
            t.cancel();
            return;
          }
          HapticFeedback.mediumImpact();
          setState(() => _countdownNumber = num);
        }
      });
      HapticFeedback.mediumImpact();
      return;
    }
    _doLaunchStoryCreation();
  }

  void _doLaunchStoryCreation() async {
    if (_generationError != null) {
      setState(() => _generationError = null);
    }
    if (!mounted) return;
    // Silently check for a recent feelings journal entry (last 24 h) BEFORE showing the loader
    final currentFeeling = await FeelingsAmbientService.getRecentFeeling();

    // Get subscription status
    final subState = ref.read(subscriptionProvider);
    final isPremium = subState.tier == 'premium' || subState.tier == 'family';
    final subscription = UserSubscription(
      tier: subState.tier == 'premium'
          ? SubscriptionTier.premium
          : (subState.tier == 'family'
              ? SubscriptionTier.family
              : SubscriptionTier.free),
      isActive: subState.status == 'active',
    );
    final canGetIllustrations =
        isPremium || widget.wizardData.learningToReadMode;

    setState(() {
      _isGenerating = true;
      // Hand the double-submit guard over to _isGenerating now that it's set —
      // re-entry stays blocked continuously across the await window.
      _launchInProgress = false;
      // PERF-01: reset the honest-progress signal at the start of each run.
      _partialChars = 0;
      _partialProse = '';
      // PERF-04: clear any stale task id from a previous run.
      _activeTaskId = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted) return;
    try {
      if (!await _saveCharacterIfNeeded()) {
        // Tier character cap hit: dialog shown, stay on this step.
        if (mounted) setState(() => _isGenerating = false);
        return;
      }
      final requestData = WizardDataMapper.mapToStoryRequest(widget.wizardData);
      // PERF-01: remember the length tier so streamed-char progress can be
      // scaled correctly for short vs. epic stories.
      _storyLengthTier = (requestData['storyLength'] as String?) ?? 'standard';
      final activeChildProfileId =
          await ChildProfileService().getActiveProfileId();
      if (activeChildProfileId != null && activeChildProfileId.isNotEmpty) {
        requestData['childProfileId'] = activeChildProfileId;
      }
      final wizardFeeling = requestData['currentFeeling'];
      if (wizardFeeling is Map<String, dynamic>) {
        // The child explicitly picked this feeling in the wizard — journal it
        // so the parent Weekly Recap and FeelingsAmbientService can see it.
        // Fire-and-forget: persistence must never block story generation.
        unawaited(ParentRecapService.logFeelingCheckIn(
          coreName: wizardFeeling['emotion_name'] as String? ?? '',
          coreEmoji: wizardFeeling['emotion_emoji'] as String? ?? '',
          intensity: (wizardFeeling['intensity'] as num?)?.toInt() ?? 3,
        ));
      } else if (currentFeeling != null) {
        // Ambient journal feeling (<24 h) is a fallback only — it must not
        // overwrite an explicit in-wizard pick, or yesterday's journal entry
        // would echo over what the child just chose.
        requestData['currentFeeling'] = currentFeeling.toJson();
      }
      if (widget.wizardData.interactiveMode) {
        final userId = await _resolveInteractiveUserId();
        if (!mounted) return;
        if (userId == null) {
          throw Exception(
            'Unable to sign in anonymously for interactive stories.',
          );
        }

        if (mounted) {
          final wd = widget.wizardData;
          final character = Character(
              id: wd.characterId ??
                  'temp-${DateTime.now().millisecondsSinceEpoch}',
              name: wd.characterName,
              age: wd.characterAge,
              role: wd.selectedArchetypeId ?? 'Adventurer',
              gender: wd.characterGender,
              personalitySliders: wd.personalitySliders);

          // Build companions list from wizard selections so the backend can
          // weave them into the story even for temp (non-DB) characters.
          // R5 (Audit 14): reuse the rich payload WizardDataMapper already built
          // (requestData), so Pick-a-Path companions carry their description /
          // behaviorPattern / power exactly like the Standard engine. Previously
          // this rebuilt bare {name, role} dicts, so interactive companions
          // reached the model as flat names and read as set dressing.
          final companions = <Map<String, dynamic>>[
            ...((requestData['companion_characters'] as List?) ?? const [])
                .whereType<Map<String, dynamic>>()
                .map((c) => {...c, 'role': 'companion'}),
            ...((requestData['companion_pets'] as List?) ?? const [])
                .whereType<Map<String, dynamic>>()
                .map((p) => {...p, 'role': 'pet'}),
          ];

          // Tone calibrated by age band. The map moved to
          // data/band_story_defaults.dart so other entry points into story
          // generation share it instead of guessing — ChronicleScreen was
          // guessing 'whimsical' for every chapter at every age.
          final band = ageBandFromAge(wd.characterAge);
          final tone = storyToneForBand(band);

          // Living Story Chronicle auto-attach: for saved (non-anonymous)
          // characters starting a Pick-a-Path story, resolve a chronicle so
          // chapter completion is reachable. Anonymous / temp characters
          // continue down the un-chronicled path with chronicleId: null.
          String? chronicleId;
          final savedCharacterId = wd.characterId;
          final isSavedCharacter = savedCharacterId != null &&
              savedCharacterId.isNotEmpty &&
              !savedCharacterId.startsWith('anon_') &&
              !savedCharacterId.startsWith('temp-');
          if (isSavedCharacter) {
            try {
              final existing = await ChronicleService.getChroniclesForCharacter(
                  savedCharacterId);
              if (!mounted) return;
              if (existing.isNotEmpty) {
                // ChronicleService.getChroniclesForCharacter sorts by
                // lastPlayedAt desc — first entry is the most recent.
                chronicleId = existing.first.chronicleId;
              } else {
                final genre = (requestData['theme'] is String &&
                        (requestData['theme'] as String).isNotEmpty)
                    ? requestData['theme'] as String
                    : 'adventure';
                final created = await ChronicleService.createChronicle(
                  characterId: savedCharacterId,
                  characterName: wd.characterName,
                  characterAge: wd.characterAge,
                  title: "${wd.characterName}'s Saga",
                  genre: genre,
                );
                if (!mounted) return;
                chronicleId = created.chronicleId;
              }
            } catch (_) {
              // Chronicle resolution must never block story launch — fall
              // back to un-chronicled mode if Isar is unavailable (e.g. web).
              chronicleId = null;
            }
          }

          await Navigator.of(context).push(MaterialPageRoute(
              builder: (context) => PickAPathAdventureScreen(
                      userId: userId,
                      character: character,
                      theme: requestData['theme'] ?? 'Adventure',
                      tone: tone,
                      length: _mapStoryLength(wd.storyLength),
                      chronicleId: chronicleId,
                      companions: companions.isEmpty ? null : companions,
                      scenarioId: requestData['scenario_id']?.toString(),
                      sceneResidents:
                          (requestData['scene_residents'] as List?)
                              ?.whereType<Map<String, String>>()
                              .toList(),
                      worldBible: requestData['worldBible']?.toString(),
                      conflictHook: requestData['conflictHook']?.toString(),
                      sensoryPalette: requestData['sensoryPalette']?.toString(),
                      interests: wd.selectedEmotionChips.isNotEmpty
                          ? wd.selectedEmotionChips
                          : null,
                      mustInclude: wd.customElements.isNotEmpty
                          ? [wd.customElements]
                          : null,
                      avoid: wd.fears.isNotEmpty ? wd.fears : null,
                      lifeChallenge: wd.lifeChallenge,
                      personalitySliders: wd.personalitySliders,
                      bigFeelingsContext: {
                        if (requestData['childProfileId'] != null)
                          'child_profile_id': requestData['childProfileId'],
                        if (requestData['currentFeeling'] != null)
                          'current_feeling': requestData['currentFeeling'],
                        if (requestData['feelingTrigger'] != null)
                          'trigger': requestData['feelingTrigger'],
                        if (requestData['bodySignal'] != null)
                          'body_signal': requestData['bodySignal'],
                        if (requestData['copingTool'] != null)
                          'coping_tool': requestData['copingTool'],
                        if (requestData['repairGoal'] != null)
                          'repair_goal': requestData['repairGoal'],
                      })));
        }
      } else {
        // Only request illustrations from backend if user is premium
        final shouldRequestIllustrations =
            widget.wizardData.includeIllustrations && canGetIllustrations;

        // Superhero Mode (ages 3-5): pull the rolling no-repeat villain/
        // problem lists from the hero profile so the backend can avoid
        // repeating itself across stories.
        List<String>? recentVillains;
        List<String>? recentProblems;
        // MT-235 Phase 2 (the returnable saga): a returning Creator OR
        // Adolescent antihero's persisted continuity, sent as `prior_saga` so
        // the superhero prompt opens on a "Previously…" beat. Null for Issue #1
        // and every band outside the saga set, where the backend treats a
        // missing block as a clean origin.
        Map<String, dynamic>? priorSaga;
        final sagaAgeBand = ageBandFromAge(widget.wizardData.characterAge);
        final isAdolescentBand = sagaAgeBand == AgeBand.adolescent;
        final isAdventurerBand = sagaAgeBand == AgeBand.adventurer;
        final isExplorerBand = sagaAgeBand == AgeBand.explorer;
        // MT-235 / antihero saga: the returnable saga now serves the
        // Explorer (6-8), Adventurer (9-12), Creator (13-14), Adolescent
        // antihero (15-17), and Adult (18+ — Creator tier) bands. Each has the
        // welcome-back recap card + backend continuity/consequence-callback
        // wired (Explorer/Adventurer omit what_it_cost by design); this gate
        // is what feeds them the persisted saga data.
        // MT-286: gate the saga WRITE path on the shared `usesHeroSaga`
        // predicate (single source of truth, mirrored by the welcome-back READ
        // path) so Explorer can never silently regress to a Creator-only write.
        final isSagaBand = sagaAgeBand.usesHeroSaga;
        if (widget.wizardData.selectedScenario == 'superhero') {
          try {
            final heroCharacterId =
                SuperheroEntryScreen.resolveCharacterId(widget.wizardData);
            final profile =
                await ref.read(heroProfileProvider(heroCharacterId).future);
            recentVillains = profile?.recentVillains;
            recentProblems = profile?.recentProblems;
            if (isSagaBand) {
              final saga =
                  await ref.read(heroSagaProvider(heroCharacterId).future);
              // toPriorSaga() returns null until there is continuity (Issue #1
              // is a clean origin), so this stays absent on the first play.
              priorSaga = saga?.toPriorSaga();
            }
          } catch (_) {
            // Profile / saga load failure is non-fatal — backend will pick any
            // villain/problem and start a clean origin when these are absent.
          }
        }

        // MT-258 — the Adolescent (15-17) interactive Crux Choice flow. When
        // the flag is on and this is an adolescent antihero superhero story,
        // split generation into the two-call crux path: part 1 (setup + the
        // two-sided choice) here, part 2 (resolution) from inside the reader
        // after the teen picks. Gated OFF by default → the single-shot
        // generateStory path below is byte-for-byte unchanged for everyone else.
        final heroModeVal = requestData['heroMode']?.toString();
        final isAntiheroMode = heroModeVal == null ||
            heroModeVal.isEmpty ||
            heroModeVal != 'classic';
        if (FeatureFlags.cruxChoiceEnabled &&
            isAdolescentBand &&
            widget.wizardData.selectedScenario == 'superhero' &&
            isAntiheroMode) {
          await _launchAntiheroCrux(
            requestData: requestData,
            subscription: subscription,
            priorSaga: priorSaga,
          );
          return; // crux path owns its own navigation + deferred saga record
        }

        final result = await ApiServiceManager.generateStory(
            characterName: requestData['character'] ?? 'Hero',
            age: requestData['age'] ?? 5,
            theme: requestData['theme'] ?? 'Magical Adventure',
            characterId: requestData['character_id']?.toString(),
            childProfileId: requestData['childProfileId']?.toString(),
            companion: requestData['companion']?.toString() ?? '',
            characterDetails: requestData['characterDetails'],
            currentFeeling: requestData['currentFeeling'],
            feelingTrigger: requestData['feelingTrigger'],
            bodySignal: requestData['bodySignal'],
            copingTool: requestData['copingTool'],
            repairGoal: requestData['repairGoal'],
            parentHiddenContext: requestData['parentHiddenContext'],
            additionalCharacters: requestData['additionalCharacters'],
            includeIllustrations: shouldRequestIllustrations,
            rhymeTimeMode: widget.wizardData.rhymeTimeMode,
            learningToReadMode: widget.wizardData.learningToReadMode,
            limerickMode: widget.wizardData.limerickMode,
            companionPets: requestData['companion_pets'],
            companionCharacters: requestData['companion_characters'],
            storyLength: requestData['storyLength'] ?? 'standard',
            customElements: requestData['customElements'] ?? '',
            subscriptionTier: subscription.tier.name,
            therapeuticPrompt: requestData['therapeutic_prompt']?.toString(),
            conflictHook: requestData['conflictHook']?.toString(),
            sensoryPalette: requestData['sensoryPalette']?.toString(),
            worldBible: requestData['worldBible']?.toString(),
            scenarioId: requestData['scenario_id']?.toString(),
            previousStoryId: requestData['previousStoryId']?.toString(),
            sceneResidents: (requestData['scene_residents'] as List?)
                ?.whereType<Map<String, String>>()
                .toList(),
            moodPhysics: requestData['moodPhysics'] is Map<String, dynamic>
                ? requestData['moodPhysics'] as Map<String, dynamic>
                : null,
            lifeChallenge: requestData['lifeChallenge']?.toString(),
            heroCostumeColor: requestData['heroCostumeColor']?.toString(),
            heroCapeStyle: requestData['heroCapeStyle']?.toString(),
            heroEmblem: requestData['heroEmblem']?.toString(),
            heroPower: requestData['heroPower']?.toString(),
            heroMode: requestData['heroMode']?.toString(),
            heroCatchphrase: requestData['heroCatchphrase']?.toString(),
            heroAlias: requestData['heroAlias']?.toString(),
            heroSecret: requestData['heroSecret']?.toString(),
            heroTell: requestData['heroTell']?.toString(),
            heroLine: requestData['heroLine']?.toString(),
            heroSeenBy: requestData['heroSeenBy']?.toString(),
            heroNemesisId: requestData['heroNemesisId']?.toString(),
            recentVillains: recentVillains,
            recentProblems: recentProblems,
            priorSaga: priorSaga,
            onProgress: (status) {
              if (mounted) {
                setState(() => _loadingStatus = status);
              }
            },
            // PERF-01: each call delivers the FULL accumulated story prose so
            // far (a fresh snapshot, not a delta — the backend emits a cleaned
            // readable-prose view). Its LENGTH drives the honest progress
            // fraction (max() keeps the dot indicator monotonic even if a
            // snapshot arrives shorter, e.g. after a backend regeneration),
            // and the text itself feeds the streaming story preview when the
            // flag is on.
            onPartial: (partialText) {
              if (!mounted) return;
              final chars = partialText.length;
              final showProse = FeatureFlags.partialStoryPreviewEnabled &&
                  partialText != _partialProse;
              if (chars > _partialChars || showProse) {
                setState(() {
                  if (chars > _partialChars) _partialChars = chars;
                  if (showProse) _partialProse = partialText;
                });
              }
            },
            // PERF-04: remember the task id so Cancel can abandon it.
            onTaskId: (id) => _activeTaskId = id,
            progressPhases: ageBandFromAge(requestData['age'] as int? ?? 5)
                    .isMature
                ? const [
                    'Setting the scene...',
                    'Developing your character...',
                    'Writing your story...',
                    'Adding depth and detail...',
                    'Almost ready...',
                  ]
                // FR-04 (Audit 14): give the younger bands staged progress
                // too, so a 15-30s wait shows movement instead of one frozen
                // line that reads as "stuck" to a 9-11 year old.
                : const [
                    'Waking up your hero...',
                    'Gathering your companions...',
                    'Building your world...',
                    'Writing your adventure...',
                    'Almost ready...',
                  ]);

        // MT-235 Phase 2: the cliffhanger thread this saga Issue left dangling,
        // captured from the just-recorded saga so the story-result screen can
        // surface a "Next time…" teaser. Null for non-saga bands (anything
        // younger than Creator / outside the Adolescent antihero band).
        String? sagaNextHook;

        // Superhero Mode: persist the villain/problem the backend chose
        // so the next story avoids them.
        if (widget.wizardData.selectedScenario == 'superhero' &&
            result.superheroMeta != null) {
          final meta = result.superheroMeta!;
          final villainId = meta['villain_id']?.toString();
          final problemId = meta['problem_id']?.toString();
          final heroCharacterId =
              SuperheroEntryScreen.resolveCharacterId(widget.wizardData);
          final controller = ref.read(heroProfileControllerProvider.notifier);
          try {
            if (villainId != null && villainId.isNotEmpty) {
              await controller.pushRecentVillain(heroCharacterId, villainId);
            }
            if (problemId != null && problemId.isNotEmpty) {
              await controller.pushRecentProblem(heroCharacterId, problemId);
            }
          } catch (_) {
            // Persistence failure is non-fatal.
          }

          // MT-235 Phase 2 (the returnable saga): for any saga band, fold
          // this Issue's emitted `saga_state` (nemesis / status /
          // what_changed / next_hook — plus allies / defining_choice — surfaced
          // by the backend on superhero_meta) forward into the persisted
          // HeroSaga so the NEXT Issue opens on continuity. The hero's personal
          // code (the moral throughline) is sourced band-aware below. Best-
          // effort: a missing or partial saga_state is a no-op that never erases
          // prior continuity.
          if (isSagaBand) {
            final rawSaga = meta['saga_state'];
            if (rawSaga is Map) {
              final sagaState = Map<String, dynamic>.from(rawSaga);
              // hero_code source is band-aware: the Creator brief surfaces
              // characterDesire, but the Adolescent antihero brief HIDES that
              // field — for adolescents the moral throughline is the line they
              // won't cross (heroLine), falling back to what they hide
              // (heroSecret). The Explorer (6-8) and Adventurer (9-12) briefs
              // reliably surface none of these, so hero_code stays null — the
              // saga works fine without it. Null-safe: trim, empty -> null.
              String? sourceCode;
              if (isAdventurerBand || isExplorerBand) {
                sourceCode = null;
              } else if (isAdolescentBand) {
                final line = widget.wizardData.heroLine?.trim();
                final secret = widget.wizardData.heroSecret?.trim();
                if (line != null && line.isNotEmpty) {
                  sourceCode = line;
                } else if (secret != null && secret.isNotEmpty) {
                  sourceCode = secret;
                }
              } else {
                final desire = widget.wizardData.characterDesire?.trim();
                if (desire != null && desire.isNotEmpty) sourceCode = desire;
              }
              try {
                final updated = await ref
                    .read(heroSagaControllerProvider.notifier)
                    .recordIssue(
                      heroCharacterId,
                      sagaState,
                      // sourceCode is already trimmed-or-null per the
                      // band-aware resolution above; recordIssue re-guards too.
                      heroCode: sourceCode,
                      // The just-generated Issue's title, for the Saga Record
                      // history. recordIssue trims and null-empties it.
                      title: result.title,
                    );
                sagaNextHook = updated.nextHook;
              } catch (_) {
                // Saga persistence failure is non-fatal — the story still shows.
              }
            }
          }
        }

        if (widget.wizardData.customAvatarPath != null && !kIsWeb) {
          try {
            final avatarFile = File(widget.wizardData.customAvatarPath!);
            if (await avatarFile.exists()) {
              final avatarBytes = await avatarFile.readAsBytes();
              final avatarBase64 = base64Encode(avatarBytes);
              final charDetails = requestData['characterDetails'];
              if (charDetails is Map<String, dynamic>) {
                charDetails['custom_avatar_base64'] = avatarBase64;
              }
            }
          } catch (e) {
            debugPrint('⚠️ Could not load custom avatar for illustration: $e');
          }
        }

        // Fallback: if no custom avatar was set, send the preset character PNG
        // the user picked from the carousel so Nano Banana uses it as a reference.
        final charDetails = requestData['characterDetails'];
        if (charDetails is Map<String, dynamic> &&
            charDetails['custom_avatar_base64'] == null &&
            widget.wizardData.selectedCharacterAssetPath != null) {
          try {
            final byteData = await rootBundle
                .load(widget.wizardData.selectedCharacterAssetPath!);
            final assetBase64 = base64Encode(byteData.buffer.asUint8List());
            charDetails['custom_avatar_base64'] = assetBase64;
          } catch (e) {
            debugPrint(
                '⚠️ Could not load preset character asset for illustration: $e');
          }
        }

        // MT-070: `wizard_data_mapper.dart` may already have set
        // `custom_avatar_base64` from `generatedAvatar.imageBase64`, but that
        // field is overloaded — it can be a real base64 blob, an asset path
        // (`assets/avatars/midjourney/avatar_NNN.webp`), or an http(s) URL
        // depending on which avatar pipeline produced it (see commit 3d616101).
        // The backend `gemini_image_generator._read_avatar_details` only knows
        // how to base64-decode the value, so an asset path or URL would silently
        // get dropped and the illustration model would fall back to a generic
        // child that doesn't resemble the saved character. Resolve those forms
        // here so the reference photo actually reaches the multimodal prompt.
        if (charDetails is Map<String, dynamic>) {
          final raw = charDetails['custom_avatar_base64'];
          if (raw is String && raw.isNotEmpty) {
            final trimmed = raw.trim();
            if (trimmed.startsWith('assets/')) {
              try {
                final byteData = await rootBundle.load(trimmed);
                charDetails['custom_avatar_base64'] =
                    base64Encode(byteData.buffer.asUint8List());
              } catch (e) {
                debugPrint(
                    '⚠️ Could not load asset avatar reference for illustration: $e');
                charDetails.remove('custom_avatar_base64');
              }
            } else if (trimmed.startsWith('http://') ||
                trimmed.startsWith('https://')) {
              try {
                final response = await http
                    .get(Uri.parse(trimmed))
                    .timeout(const Duration(seconds: 15));
                if (response.statusCode == 200 &&
                    response.bodyBytes.isNotEmpty) {
                  charDetails['custom_avatar_base64'] =
                      base64Encode(response.bodyBytes);
                } else {
                  debugPrint(
                      '⚠️ Avatar reference fetch failed (${response.statusCode}) for $trimmed');
                  charDetails.remove('custom_avatar_base64');
                }
              } catch (e) {
                debugPrint(
                    '⚠️ Could not fetch URL avatar reference for illustration: $e');
                charDetails.remove('custom_avatar_base64');
              }
            }
            // else: already base64 (optionally with `data:image/...;base64,`
            // prefix that the backend strips). Leave as-is.
          }
        }

        List<Map<String, dynamic>> inlineIllustrations = result.illustrations;
        // Only try to generate inline illustrations if user is premium
        if (widget.wizardData.includeIllustrations &&
            canGetIllustrations &&
            _illustrationPreference != IllustrationPreference.none &&
            inlineIllustrations.isEmpty) {
          if (mounted) {
            setState(() {
              final age = widget.wizardData.characterAge;
              _loadingStatus = ageBandFromAge(age).isMature
                  ? 'Generating illustrations...'
                  : age >= 10
                      ? 'Creating illustrations...'
                      : 'Painting magical illustrations...';
            });
          }
          inlineIllustrations = await _generateInlineIllustrations(
              storyText: result.storyText,
              storyTitle: result.title ?? 'My Magical Story',
              requestData: requestData,
              subscription: subscription);
        }

        if (mounted) {
          await Navigator.of(context).push(MaterialPageRoute(
              builder: (context) => StoryResultScreen(
                  title: result.title ?? 'My Magical Story',
                  storyText: result.storyText,
                  characterName: widget.wizardData.characterName,
                  theme: widget.wizardData.selectedScenario != null
                      ? ScenarioData.getById(widget.wizardData.selectedScenario!)
                          ?.title
                      : 'Adventure',
                  characterAge:
                      requestData['age'] ?? widget.wizardData.characterAge,
                  characterId: widget.wizardData.characterId,
                  isInteractive: false,
                  isRhyming: widget.wizardData.rhymeTimeMode,
                  isLearningToReadMode: widget.wizardData.learningToReadMode,
                  achievementsService: AchievementService(),
                  storyCreatedAt: DateTime.now(),
                  trackStoryCreation: true,
                  backendIllustrations: inlineIllustrations,
                  subscription: subscription,
                  asyncIllustrations: result.asyncIllustrations,
                  pages: result.pages,
                  adventureSteps: result.adventureSteps,
                  storyLengthHint: requestData['storyLength']?.toString() ??
                      widget.wizardData.storyLength,
                  companionAvatars: widget.wizardData.petAvatars,
                  companionNames:
                      widget.wizardData.companionNames.toList(growable: false),
                  companionPets: List<Map<String, dynamic>>.from(
                      (requestData['companion_pets'] as List?) ?? const []),
                  companionCharacters: List<dynamic>.from(
                      (requestData['companion_characters'] as List?) ??
                          const []),
                  customElements:
                      requestData['customElements']?.toString() ?? '',
                  wizardData: widget.wizardData,
                  backendStoryId: result.backendStoryId,
                  sagaNextHook: sagaNextHook,
                  practicedFocus: result.practiced)));
          if (mounted) {
            setState(() {
              _isGenerating = false;
              // PERF-04: the task completed and we've navigated to the story —
              // drop the id so a later dispose() doesn't fire a stray
              // cancelTask for an already-finished task.
              _activeTaskId = null;
            });
          }
        }
      }
    } on StoryGenerationCancelled {
      // PERF-01 cancellation polish: the user cancelled (Cancel button or
      // navigated away mid-generation). This is NOT an error — do not show an
      // error card or navigate to a story. _cancelGeneration()/dispose() already
      // dropped the loading view; just make sure generation state is cleared.
      debugPrint('Story generation cancelled by user — no error shown.');
      if (mounted) {
        setState(() => _isGenerating = false);
      }
    } catch (e) {
      debugPrint('❌ Error generating story: $e');
      if (mounted) {
        String errorMsg = 'Uh oh! Something went wiggly.';
        final errText = e.toString().toLowerCase();
        if (e is ApiError && e.isParentalConsentError) {
          errorMsg = 'A grown-up needs to give permission first. '
              'Ask a parent to open Settings and complete the parental consent step.';
        } else if (errText.contains('429') ||
            errText.contains('quota') ||
            errText.contains('rate limit') ||
            errText.contains('rate-limit') ||
            errText.contains('too many requests')) {
          // Provider quota exhaustion or server-side rate limit.
          errorMsg =
              'Stories are taking a quick break — try again in a minute! ✨\n'
              'Stories temporarily limited by API quota.';
        }
        setState(() {
          _isGenerating = false;
          _generationError = errorMsg;
        });
      }
    } finally {
      if (mounted && _isGenerating) {
        setState(() => _isGenerating = false);
      }
    }
  }

  /// MT-258 — part 1 of the Adolescent crux flow: fetch the setup beats + the
  /// two-sided choice, then hand off to [StoryResultScreen] in crux mode. The
  /// resolution (part 2) runs from inside the reader when the teen picks; the
  /// saga is recorded via [onCruxResolved] only after that lands (deferred).
  Future<void> _launchAntiheroCrux({
    required Map<String, dynamic> requestData,
    required UserSubscription subscription,
    Map<String, dynamic>? priorSaga,
  }) async {
    final cruxResult = await ApiServiceManager.generateAntiheroCrux(
      characterName: requestData['character']?.toString() ??
          widget.wizardData.characterName,
      age: (requestData['age'] as int?) ?? widget.wizardData.characterAge,
      characterId: requestData['character_id']?.toString(),
      subscriptionTier: subscription.tier.name,
      heroPower: requestData['heroPower']?.toString(),
      heroCostumeColor: requestData['heroCostumeColor']?.toString(),
      heroEmblem: requestData['heroEmblem']?.toString(),
      heroCatchphrase: requestData['heroCatchphrase']?.toString(),
      heroSecret: requestData['heroSecret']?.toString(),
      heroTell: requestData['heroTell']?.toString(),
      heroLine: requestData['heroLine']?.toString(),
      heroSeenBy: requestData['heroSeenBy']?.toString(),
      customElements: requestData['customElements']?.toString() ?? '',
      priorSaga: priorSaga,
    );
    if (!mounted) return;

    final heroCharacterId =
        SuperheroEntryScreen.resolveCharacterId(widget.wizardData);
    final cruxTitle =
        cruxResult.title ?? "${widget.wizardData.characterName}'s Saga";

    await Navigator.of(context).push(MaterialPageRoute(
        builder: (context) => StoryResultScreen(
              title: cruxTitle,
              storyText: cruxResult.pages.join('\n\n'),
              characterName: widget.wizardData.characterName,
              theme: 'Superhero',
              characterAge: (requestData['age'] as int?) ??
                  widget.wizardData.characterAge,
              characterId: widget.wizardData.characterId,
              isInteractive: false,
              achievementsService: AchievementService(),
              storyCreatedAt: DateTime.now(),
              trackStoryCreation: true,
              subscription: subscription,
              pages: cruxResult.pages,
              wizardData: widget.wizardData,
              cruxContinuationToken: cruxResult.continuationToken,
              cruxChoices: cruxResult.choices,
              cruxText: cruxResult.crux,
              onCruxResolved: (superheroMeta) => _recordAntiheroSaga(
                  heroCharacterId, superheroMeta, cruxTitle),
            )));
    if (mounted) {
      setState(() {
        _isGenerating = false;
        _activeTaskId = null;
      });
    }
  }

  /// Deferred saga bookkeeping for the crux flow — fired by
  /// [StoryResultScreen.onCruxResolved] only after the teen resolves the
  /// choice, so a saga Issue is never recorded for an abandoned crux. Mirrors
  /// the inline superhero saga block on the single-shot path. Best-effort.
  void _recordAntiheroSaga(
    String heroCharacterId,
    Map<String, dynamic>? superheroMeta,
    String? title,
  ) async {
    if (superheroMeta == null) return;
    final controller = ref.read(heroProfileControllerProvider.notifier);
    final villainId = superheroMeta['villain_id']?.toString();
    final problemId = superheroMeta['problem_id']?.toString();
    try {
      if (villainId != null && villainId.isNotEmpty) {
        await controller.pushRecentVillain(heroCharacterId, villainId);
      }
      if (problemId != null && problemId.isNotEmpty) {
        await controller.pushRecentProblem(heroCharacterId, problemId);
      }
    } catch (_) {
      // Recent-list persistence failure is non-fatal.
    }

    final rawSaga = superheroMeta['saga_state'];
    if (rawSaga is! Map) return;
    final sagaState = Map<String, dynamic>.from(rawSaga);
    // Adolescent moral throughline: the line they won't cross, else the thing
    // they hide (mirrors the single-shot path's band-aware hero_code source).
    String? sourceCode;
    final line = widget.wizardData.heroLine?.trim();
    final secret = widget.wizardData.heroSecret?.trim();
    if (line != null && line.isNotEmpty) {
      sourceCode = line;
    } else if (secret != null && secret.isNotEmpty) {
      sourceCode = secret;
    }
    try {
      await ref.read(heroSagaControllerProvider.notifier).recordIssue(
            heroCharacterId,
            sagaState,
            heroCode: sourceCode,
            title: title,
          );
    } catch (_) {
      // Saga persistence failure is non-fatal — the story still shows.
    }
  }

  void _launchAudioOnlyAdventure() {
    if (!widget.wizardData.isComplete) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please complete all steps first!'),
          backgroundColor: AppColors.warning));
      return;
    }

    // MT-361(e): hand over everything the user just entered so bedtime mode
    // skips those questions instead of re-asking them by voice (the old
    // behaviour discarded the whole wizard and started the Q&A from scratch).
    // Routing through the shared launch sheet rather than pushing the screen
    // directly also gives this entry the sleep timer + interactive toggle it
    // previously lacked — isInteractive is no longer hardcoded here.
    final data = widget.wizardData;
    showBedtimeLaunchSheet(
      context,
      childName: data.characterName,
      childAge: data.characterAge,
      seedHeroName: data.characterName,
      seedCompanion:
          data.selectedCompanions.isNotEmpty ? data.selectedCompanions.first : null,
      seedSetting: data.selectedScenario,
      seedFeeling: data.selectedFeeling,
      seedDurationMinutes: _bedtimeMinutesForLength(data.storyLength),
    );
  }

  /// Maps the wizard's story-length choice onto the bedtime wizard's spoken
  /// duration options (10/15/20). Returns null for anything unrecognised so
  /// bedtime still asks rather than guessing.
  int? _bedtimeMinutesForLength(String storyLength) {
    switch (storyLength) {
      case 'quick':
        return 10;
      case 'standard':
        return 15;
      case 'epic':
        return 20;
      default:
        return null;
    }
  }

  Future<List<Map<String, dynamic>>> _generateInlineIllustrations(
      {required String storyText,
      required String storyTitle,
      required Map<String, dynamic> requestData,
      required UserSubscription subscription}) async {
    try {
      final companionPrompts = _buildIllustrationCompanions(requestData);
      final generated = await _illustrationService.generateIllustrations(
          storyText: storyText,
          storyTitle: storyTitle,
          characterName: requestData['character']?.toString() ??
              widget.wizardData.characterName,
          theme: requestData['theme']?.toString(),
          numberOfImages: _illustrationCountForSubscription(subscription),
          age: requestData['age'] as int? ?? widget.wizardData.characterAge,
          characterAppearance:
              requestData['characterDetails'] as Map<String, dynamic>?,
          companions: companionPrompts,
          sceneRequirements: requestData['customElements']?.toString(),
          heroPower: widget.wizardData.heroPower);
      return generated
          .map((illustration) {
            final url = illustration.imageUrl;
            if (url.startsWith('data:image/') && url.contains(',')) {
              final commaIndex = url.indexOf(',');
              if (commaIndex < 0 || commaIndex + 1 >= url.length) return null;
              return {
                'id': illustration.id,
                'prompt': illustration.prompt,
                'image_data': url.substring(commaIndex + 1)
              };
            }
            return null;
          })
          .whereType<Map<String, dynamic>>()
          .toList();
    } catch (e) {
      debugPrint('⚠️ Illustration generation failed: $e');
      return const [];
    }
  }

  int _illustrationCountForSubscription(UserSubscription subscription) {
    // User opted out of illustrations entirely
    if (_illustrationPreference == IllustrationPreference.none) return 0;

    // Learning-to-read mode always gets at least 1 illustration
    if (widget.wizardData.learningToReadMode) return 1;

    // Cover-only preference caps at 1 regardless of subscription
    if (_illustrationPreference == IllustrationPreference.coverOnly) return 1;

    // Full preference — honour subscription tier
    switch (subscription.tier) {
      case SubscriptionTier.family:
        return 3;
      case SubscriptionTier.free:
      case SubscriptionTier.premium:
        return 1;
    }
  }

  List<Map<String, String>> _buildIllustrationCompanions(
      Map<String, dynamic> requestData) {
    final companions = <Map<String, String>>[];

    final companionPets = (requestData['companion_pets'] as List?) ?? const [];
    for (final pet in companionPets) {
      if (pet is! Map) continue;
      final name = pet['name']?.toString().trim();
      if (name == null || name.isEmpty) continue;
      final species = pet['species']?.toString().trim();
      companions.add({
        'name': name,
        if (species != null && species.isNotEmpty) 'type': species,
      });
    }

    final companionCharacters =
        (requestData['companion_characters'] as List?) ?? const [];
    for (final character in companionCharacters) {
      if (character is Map) {
        final name = character['name']?.toString().trim();
        if (name == null || name.isEmpty) continue;
        companions.add({'name': name});
      } else {
        final name = character.toString().trim();
        if (name.isEmpty) continue;
        companions.add({'name': name});
      }
    }

    return companions;
  }

  /// Returns false only when the backend refused the character because the
  /// user is at their tier cap (dialog already shown); true otherwise.
  Future<bool> _saveCharacterIfNeeded() async {
    try {
      final characterDetails = WizardDataMapper.mapToStoryRequest(
          widget.wizardData)['characterDetails'] as Map<String, dynamic>;
      final body = {
        'name': widget.wizardData.characterName,
        'age': widget.wizardData.characterAge,
        'gender': widget.wizardData.characterGender,
        'role': widget.wizardData.selectedArchetypeId,
        'character_type': 'Everyday Kid',
        'character_style': 'Regular Kid',
        'likes': characterDetails['interests'] ?? [],
        'strengths': characterDetails['strengths'] ?? [],
        'pets': widget.wizardData.pets,
        'friends': widget.wizardData.additionalCharacters,
        'avatar': {'hairColor': 'Brown', 'skinTone': 'Light'},
        if (widget.wizardData.generatedAvatar != null)
          'avatar_data': widget.wizardData.generatedAvatar!.toJson()
      };
      final api = ApiServiceManager();
      if (widget.wizardData.characterId != null) {
        await api.patch('/characters/${widget.wizardData.characterId}', body);
      } else {
        final response = await api.post('/create-character', body);
        if (response.containsKey('character_id')) {
          widget.wizardData.characterId = response['character_id']?.toString();
        } else if (response.containsKey('id')) {
          widget.wizardData.characterId = response['id']?.toString();
        }
      }
    } catch (e) {
      debugPrint('⚠️ Character save failed: $e');
      if (mounted && await showCharacterLimitIfReached(context, e)) {
        return false;
      }
    }
    return true;
  }

  String _mapStoryLength(String wizardLength) => wizardLength == 'quick'
      ? 'short'
      : (wizardLength == 'epic' ? 'long' : 'medium');

  String _storyTypeLabel(WizardData data, AgeBandThemeData band) {
    String base = _baseStoryTypeLabel(data, band);
    // Append genre twist if selected — lets the child confirm it before launching.
    const genreEmoji = {
      'mystery': '🔍',
      'comedy': '😂',
      'sci-fi': '🚀',
      'action': '⚔️',
      'spooky': '👻',
    };
    final genre = data.selectedGenre;
    if (genre != null && genre.isNotEmpty) {
      final emoji = genreEmoji[genre] ?? '';
      final label = genre[0].toUpperCase() + genre.substring(1);
      return '$base · $emoji $label';
    }
    return base;
  }

  String _baseStoryTypeLabel(WizardData data, AgeBandThemeData band) {
    if (data.interactiveMode) {
      return band.band == AgeBand.sprout
          ? 'Pick a Path'
          : 'Pick a Path adventure';
    }
    if (data.rhymeTimeMode) {
      if (data.characterAge >= 11) {
        return 'Poetry';
      }
      return band.band == AgeBand.sprout ? 'Rhyme story' : 'Rhyme Time story';
    }
    if (data.limerickMode) {
      // Match the orb the child tapped — this is the named Limerick Mode, not
      // the Easy Reader path it shares plumbing with.
      return 'Limerick Mode';
    }
    if (data.learningToReadMode) {
      switch (band.band) {
        case AgeBand.sprout:
          return 'Easy reader';
        case AgeBand.explorer:
        case AgeBand.adventurer:
          // MT-278: this is the "Easy Reader" mode — match the button the user
          // tapped, not "Rhyme Time story" (which is the separate rhyme mode).
          return 'Easy Reader';
        case AgeBand.creator:
        case AgeBand.adolescent:
        case AgeBand.adult:
          return 'First Chapter';
      }
    }
    if (data.includeIllustrations) {
      return band.band.isMature ? 'Illustrated story' : 'Picture tale';
    }
    return band.band.isMature ? 'Story draft' : 'Magical story';
  }

  String _lengthLabelForBand(String length, AgeBandThemeData band) {
    if (band.band.isMature) {
      switch (length) {
        case 'quick':
          return 'Short';
        case 'epic':
          return 'Long';
        default:
          return 'Medium';
      }
    }
    switch (length) {
      case 'quick':
        return 'Short tale';
      case 'epic':
        return 'Big adventure';
      default:
        return 'Story time';
    }
  }

  // ── Sprout Launch Screen ─────────────────────────────────────────────────

  /// For Sprout (ages 2-5): replaces the full review with a single celebration
  /// screen. Character bounces, companion floats alongside, one giant GO! button.
  Widget _buildSproutLaunchScreen(BuildContext context, AgeBandThemeData band) {
    final wd = widget.wizardData;
    final heroName = wd.characterName.isEmpty ? 'your hero' : wd.characterName;
    final companionImg = _companionImage;

    // Read the recap aloud — same content the screen shows. Only speaks once
    // per unique recap; rebuilds with the same text are no-ops, which avoids
    // the duplicate-speak (and the resulting fallback-to-robotic-voice race
    // when two ElevenLabs requests overlap on web).
    final spokenRecap = _composeSproutSpokenRecap(wd, heroName);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isGenerating) return;
      if (_lastSpokenLaunchPrompt == spokenRecap) return;
      _lastSpokenLaunchPrompt = spokenRecap;
      AppTtsService.instance.speak(spokenRecap, rateScale: 0.8);
    });

    // Show loading/error states via the same conditional as the full review.
    if (_generationError != null) {
      return Center(
        child: _GenerationErrorWidget(
          isSprout: true,
          onRetry: () {
            setState(() => _generationError = null);
            _launchStoryCreation();
          },
        ),
      );
    }
    if (_isGenerating) {
      return MagicalLoadingView(
        status: _loadingStatus,
        onCancel: _cancelGeneration,
        isSproutBand: true,
        companionImagePath: companionImg,
        progress: _honestProgress,
        partialText: _partialTextForLoadingView,
      );
    }

    return Container(
      decoration: BoxDecoration(gradient: band.backgroundGradient),
      child: SafeArea(
        child: Column(
          children: [
            // ── Scrollable content above the button ──
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                child: Column(
                  children: [
                    // ── "Ready to go?" prompt ──
                    MagicalFloat(
                      distance: 6,
                      child: Text(
                        'Ready to go?',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.nunito(
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          color: band.accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // ── Character + optional companion ──
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // Hero avatar
                        BreathingAvatar(
                          minScale: 0.95,
                          maxScale: 1.08,
                          period: const Duration(milliseconds: 2600),
                          glowColor: band.accent,
                          child: SizedBox(
                            width: 160,
                            height: 160,
                            child: ClipOval(
                              child: _HeroAvatar(
                                generatedAvatar: wd.generatedAvatar,
                                characterName: wd.characterName,
                                role: wd.selectedArchetypeId,
                              ),
                            ),
                          ),
                        ),
                        // Companion (if selected)
                        if (companionImg != null) ...[
                          const SizedBox(width: 16),
                          BreathingAvatar(
                            minScale: 0.96,
                            maxScale: 1.04,
                            period: const Duration(milliseconds: 3200),
                            glowColor: band.primaryLight,
                            child: SafeAssetImage(
                              companionImg,
                              width: 80,
                              height: 80,
                              fit: BoxFit.contain,
                              placeholder: const SizedBox.shrink(),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 20),

                    // ── Visual recap: who + where (and optionally buddy) ──
                    _buildSproutRecap(band, heroName),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),

            // ── GO! button pinned at the bottom ──
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PulsingCastSpellFrame(
                    isReady: !_isGenerating && wd.isComplete,
                    child: SizedBox(
                      width: double.infinity,
                      height: 120,
                      child: ElevatedButton(
                        onPressed: (!_isGenerating && wd.isComplete)
                            ? _launchStoryCreation
                            : null,
                        style: ElevatedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                        ),
                        child: Ink(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [band.primary, band.primaryLight],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: band.primary.withValues(alpha: 0.55),
                                blurRadius: 24,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                          child: Center(
                            child: Text(
                              'GO!',
                              style: GoogleFonts.nunito(
                                fontSize: 52,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                letterSpacing: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildPickSomethingNewButton(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds the spoken version of the Sprout recap card so the TTS narration
  /// matches what's on screen ("I am Darcy. Going to Stomp the Dinosaurs.
  /// With Mochi.") instead of a generic "Ready to go" prompt.
  String _composeSproutSpokenRecap(WizardData wd, String heroName) {
    final scenarioName = wd.selectedScenario == null ? null : _scenarioLabel;
    final buddyName =
        wd.companionNames.isEmpty ? null : wd.companionNames.first;
    final parts = <String>['I am $heroName.'];
    if (scenarioName != null) parts.add('Going to $scenarioName.');
    if (buddyName != null) parts.add('With $buddyName.');
    return parts.join(' ');
  }

  /// Small warm recap card for Sprout launch screen — shows name + scenario
  /// in plain words so a pre-reader's parent can double-check before GO!
  Widget _buildSproutRecap(AgeBandThemeData band, String heroName) {
    final wd = widget.wizardData;
    final scenarioName = wd.selectedScenario == null ? null : _scenarioLabel;
    final buddyName =
        wd.companionNames.isEmpty ? null : wd.companionNames.first;

    Widget row(String emoji, String label, String value) {
      final onTap = switch (label) {
        'I am' => _jumpToHero,
        'Going to' => _jumpToScene,
        'With' => _jumpToCompanions,
        _ => _jumpToCompanions,
      };
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(emoji, style: const TextStyle(fontSize: 22)),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: GoogleFonts.nunito(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Colors.white70,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    value,
                    style: GoogleFonts.nunito(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: band.accent,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.refresh, color: Colors.white54, size: 14),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(20),
        border:
            Border.all(color: band.accent.withValues(alpha: 0.35), width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          row('🦸', 'I am', heroName),
          if (scenarioName != null) row('🏰', 'Going to', scenarioName),
          if (buddyName != null) row('🐾', 'With', buddyName),
        ],
      ),
    );
  }

  Widget _buildAdventurerMissionBriefing(
      BuildContext context, AgeBandThemeData band, WizardData data) {
    if (_generationError != null) {
      return Center(
        child: _GenerationErrorWidget(
          isSprout: false,
          onRetry: () {
            setState(() => _generationError = null);
            _launchStoryCreation();
          },
        ),
      );
    }
    if (_isGenerating) {
      return MagicalLoadingView(
        status: _loadingStatus,
        onCancel: _cancelGeneration,
        isSproutBand: false,
        progress: _honestProgress,
        partialText: _partialTextForLoadingView,
      );
    }

    return Container(
      decoration: BoxDecoration(
        gradient: band.backgroundGradient,
        border: Border.all(
          color: const Color(0xFF80CBC4).withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            children: [
              // ── Header ─────────────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  MagicEarButton(
                    spokenText: _buildReviewSpokenText(band),
                    size: 32,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Review Your Adventure',
                      style: GoogleFonts.bitter(
                        color: band.accent,
                        fontSize: band.heading(20),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // ── RPG character sheet ─────────────────────────────────────
              AdventurerCharacterSheet(
                wizardData: data,
                band: band,
                heroAvatar: _HeroAvatar(
                  generatedAvatar: data.generatedAvatar,
                  characterName: data.characterName,
                  role: data.selectedArchetypeId,
                ),
                // Audit F-04: NAME and PARTY rows are tap-to-edit, matching
                // the affordance the summary rows below already expose.
                onTapName: _jumpToHero,
                onTapParty: _jumpToCompanions,
              ),
              const SizedBox(height: 16),

              // ── Story type / length / custom elements ───────────────────
              _StaggeredReveal(
                index: 0,
                child: _SummaryRow(
                  icon: Icons.auto_stories,
                  label: _storyTypeLabel(data, band),
                  band: band,
                  onTap: _jumpToStoryType,
                  colorAccent: const Color(0xFF9C4DCC),
                  isShimmering: true, // MR-2
                ),
              ),
              const SizedBox(height: 8),
              _StaggeredReveal(
                index: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      _LengthChip(
                        label: _lengthLabelForBand('quick', band),
                        isSelected: data.storyLength == 'quick',
                        onTap: () => setState(() => data.storyLength = 'quick'),
                        band: band,
                      ),
                      _LengthChip(
                        label: _lengthLabelForBand('standard', band),
                        isSelected: data.storyLength == 'standard',
                        onTap: () =>
                            setState(() => data.storyLength = 'standard'),
                        band: band,
                      ),
                      _LengthChip(
                        label: _lengthLabelForBand('epic', band),
                        isSelected: data.storyLength == 'epic',
                        onTap: () => setState(() => data.storyLength = 'epic'),
                        band: band,
                      ),
                    ],
                  ),
                ),
              ),
              if (data.customElements.isNotEmpty) ...[
                const SizedBox(height: 8),
                _StaggeredReveal(
                  index: 2,
                  child: _SummaryRow(
                    icon: Icons.auto_awesome,
                    band: band,
                    label: '"${data.customElements}"',
                    onTap: _jumpToScene,
                    colorAccent: const Color(0xFFFFD54F),
                    isShimmering: true,
                  ),
                ),
              ],

              const SizedBox(height: 28),

              // ── MISSION READY button ────────────────────────────────────
              MissionReadyButton(
                onTap: _launchStoryCreation,
                isEnabled: !_isGenerating && data.isComplete,
              ),
              const SizedBox(height: 8),
              _buildPickSomethingNewButton(),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  /// Adolescent/adult minimal review: dark card, protagonist + setting + CTA only.
  /// Skips orb, companion circles, and elaborate decoration — direct and fast.
  Widget _buildAdolescentMinimalReview(
      BuildContext context, AgeBandThemeData band, WizardData data) {
    if (_isGenerating) {
      return MagicalLoadingView(
        status: _loadingStatus,
        onCancel: _cancelGeneration,
        isSproutBand: false,
        progress: _honestProgress,
        partialText: _partialTextForLoadingView,
      );
    }

    final heroName =
        data.characterName.isNotEmpty ? data.characterName : 'Unnamed';
    final scenarioCard = data.selectedScenario != null
        ? ScenarioData.getById(data.selectedScenario!)
        : null;
    final scenarioLabel = scenarioCard?.titleForBand(band.band) ??
        (data.selectedScenario != null ? 'Your Story' : 'Your own adventure');
    final scenarioDesc = scenarioCard?.descriptionForAge(data.characterAge);
    // Adult band: surface the scenario's introspective question as a quiet
    // editorial banner above the summary (MT-275). Only the Adult band carries
    // adultThematicQuestion, so this stays null for Adolescent.
    final adultQuestion =
        band.band == AgeBand.adult ? scenarioCard?.adultThematicQuestion : null;
    final companionLine =
        data.companionNames.isEmpty ? 'Solo' : data.companionNames.join(', ');

    Widget editableLine({
      required String text,
      required TextStyle style,
      required VoidCallback onTap,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Row(
          children: [
            Expanded(child: Text(text, style: style)),
            const SizedBox(width: 6),
            const Icon(Icons.refresh, color: Colors.white54, size: 14),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Minimal header
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              MagicEarButton(
                spokenText: _buildReviewSpokenText(band),
                size: 26,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Ready to begin?',
                  style: GoogleFonts.sourceSans3(
                    color: band.textOnDark,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Adult-only introspective banner (MT-275)
          if (adultQuestion != null && adultQuestion.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: band.accent.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(band.cardRadiusBase),
                border: Border(
                  left: BorderSide(color: band.accent, width: 3),
                ),
              ),
              child: Text(
                adultQuestion,
                style: GoogleFonts.sourceSans3(
                  color: band.textOnDark.withValues(alpha: 0.85),
                  fontSize: 16,
                  height: 1.3,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],

          // Dark summary card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: band.surface,
              borderRadius: BorderRadius.circular(band.cardRadiusBase),
              border: Border.all(
                  color: band.accent.withValues(alpha: 0.25), width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Protagonist name
                editableLine(
                  text: heroName,
                  onTap: _jumpToHero,
                  style: GoogleFonts.sourceSans3(
                    color: band.accent,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (data.selectedArchetypeId != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    ArchetypeData.displayNameForStored(
                        data.selectedArchetypeId!, data.characterAge),
                    style: GoogleFonts.sourceSans3(
                      color: band.accent.withValues(alpha: 0.6),
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                // Setting
                editableLine(
                  text: scenarioLabel,
                  onTap: _jumpToScene,
                  style: GoogleFonts.sourceSans3(
                    color: band.textOnDark.withValues(alpha: 0.8),
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (scenarioDesc != null && scenarioDesc.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    scenarioDesc,
                    style: GoogleFonts.sourceSans3(
                      color: band.textOnDark.withValues(alpha: 0.45),
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
                if (data.companionNames.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  editableLine(
                    text: companionLine,
                    onTap: _jumpToCompanions,
                    style: GoogleFonts.sourceSans3(
                      color: band.textOnDark.withValues(alpha: 0.55),
                      fontSize: 14,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Divider(color: band.accent.withValues(alpha: 0.18), height: 1),
                const SizedBox(height: 10),
                Text(
                  '${_storyTypeLabel(data, band)} · ${_lengthLabelForBand(data.storyLength, band)}',
                  style: GoogleFonts.sourceSans3(
                    color: band.textOnDark.withValues(alpha: 0.45),
                    fontSize: 13,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          // CTA button — clean text button, no sparkles
          if (_generationError != null)
            _GenerationErrorWidget(
              isSprout: false,
              onRetry: () {
                setState(() => _generationError = null);
                _launchStoryCreation();
              },
            )
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: (!_isGenerating && data.isComplete)
                    ? _launchStoryCreation
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: band.accent,
                  // Amber gold (#BFA45A) has low contrast with white (~2.2:1);
                  // use dark text for the Adult band to meet 4.5:1 minimum.
                  foregroundColor: band.band == AgeBand.adult
                      ? const Color(0xFF1A1A1A)
                      : Colors.white,
                  disabledBackgroundColor: band.accent.withValues(alpha: 0.35),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(band.buttonRadiusBase),
                    // Warm rim on the Adult band so the amber button reads as
                    // active rather than muted/disabled.
                    side: band.band == AgeBand.adult
                        ? const BorderSide(color: Color(0xFFD4B97A), width: 1.5)
                        : BorderSide.none,
                  ),
                  elevation: band.band == AgeBand.adult ? 2 : 0,
                  shadowColor: band.band == AgeBand.adult
                      ? const Color(0xFFBFA45A).withValues(alpha: 0.4)
                      : null,
                ),
                child: Text(
                  band.launchStoryLabel,
                  style: GoogleFonts.sourceSans3(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          _buildPickSomethingNewButton(
            color: band.textOnDark.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  String _buildReviewSpokenText(AgeBandThemeData band) {
    final wd = widget.wizardData;
    final heroTerm = band.heroLabel.toLowerCase(); // 'your hero' or 'character'
    final hero = wd.characterName.isEmpty ? heroTerm : wd.characterName;
    final scenario = wd.selectedScenario != null
        ? (ScenarioData.getById(wd.selectedScenario!)
                ?.titleForAge(wd.characterAge) ??
            'a magical place')
        : (band.band.isMature ? 'a setting' : 'a magical place');
    final companions = wd.companionNames.isEmpty
        ? 'no companions yet'
        : wd.companionNames.join(' and ');
    final launchLabel =
        band.band == AgeBand.creator ? 'Start Writing' : band.launchStoryLabel;
    if (band.band == AgeBand.creator) {
      return 'Your story pitch. Character: $hero. Setting: $scenario. Cast: $companions. When you\'re ready, tap $launchLabel.';
    }
    return 'Here is your story summary. $hero is heading into $scenario with $companions. Check everything looks right, then tap $launchLabel.';
  }

  /// Creator band (12-14): editorial pitch document layout — no orb, clean card.
  Widget _buildCreatorPitchDocument(
      BuildContext context, AgeBandThemeData band, WizardData data) {
    const creatorAccent = Color(0xFF7C4DFF);
    final heroName =
        data.characterName.isNotEmpty ? data.characterName : 'Unnamed';
    final scenarioLabel = data.selectedScenario != null
        ? (ScenarioData.getById(data.selectedScenario!)
                ?.titleForBand(band.band) ??
            'Your Story')
        : 'Your own story';

    if (_isGenerating) {
      return MagicalLoadingView(
        status: _loadingStatus,
        onCancel: _cancelGeneration,
        isSproutBand: false,
        progress: _honestProgress,
        partialText: _partialTextForLoadingView,
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Header ──────────────────────────────────────────────────────
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              MagicEarButton(
                spokenText: _buildReviewSpokenText(band),
                size: 28,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Your Story Pitch',
                  style: GoogleFonts.bitter(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // ── Story card ───────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E2E),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: creatorAccent.withValues(alpha: 0.35), width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Character row (inline avatar + name)
                InkWell(
                  onTap: _jumpToHero,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: _HeroAvatar(
                              generatedAvatar: data.generatedAvatar,
                              characterName: data.characterName,
                              role: data.selectedArchetypeId,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                heroName,
                                style: GoogleFonts.sourceSans3(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (data.selectedArchetypeId != null)
                                Text(
                                  ArchetypeData.displayNameForStored(
                                      data.selectedArchetypeId!,
                                      data.characterAge),
                                  style: GoogleFonts.sourceSans3(
                                      color: creatorAccent, fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                        const Icon(Icons.refresh,
                            color: Colors.white54, size: 14),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(color: Colors.white12),
                const SizedBox(height: 12),
                // Setting
                _PitchRow(
                  icon: Icons.place_outlined,
                  label: 'Setting',
                  value: scenarioLabel,
                  onTap: _jumpToScene,
                ),
                const SizedBox(height: 10),
                // Companions — MR-4: show first companion thumbnail inline
                _PitchRow(
                  icon: Icons.people_outline,
                  label: 'Cast',
                  value: data.companionNames.isEmpty
                      ? 'Solo'
                      : data.companionNames.join(', '),
                  leadingWidget: data.companionNames.isNotEmpty
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: _CompanionAvatar(
                                companionImage: _companionImage),
                          ),
                        )
                      : null,
                  onTap: _jumpToCompanions,
                ),
                const SizedBox(height: 10),
                // Story type
                _PitchRow(
                  icon: Icons.auto_stories_outlined,
                  label: 'Format',
                  value: _storyTypeLabel(data, band),
                  onTap: _jumpToStoryType,
                ),
                if (data.customElements.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _PitchRow(
                    icon: Icons.edit_note_rounded,
                    label: 'Premise',
                    value: data.customElements,
                    onTap: _jumpToScene,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Length selector ──────────────────────────────────────────────
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _LengthChip(
                label: _lengthLabelForBand('quick', band),
                isSelected: data.storyLength == 'quick',
                onTap: () => setState(() => data.storyLength = 'quick'),
                band: band,
              ),
              _LengthChip(
                label: _lengthLabelForBand('standard', band),
                isSelected: data.storyLength == 'standard',
                onTap: () => setState(() => data.storyLength = 'standard'),
                band: band,
              ),
              _LengthChip(
                label: _lengthLabelForBand('epic', band),
                isSelected: data.storyLength == 'epic',
                onTap: () => setState(() => data.storyLength = 'epic'),
                band: band,
              ),
            ],
          ),
          const SizedBox(height: 32),

          // ── CTA ──────────────────────────────────────────────────────────
          if (_generationError != null)
            _GenerationErrorWidget(
              isSprout: false,
              onRetry: () {
                setState(() => _generationError = null);
                _launchStoryCreation();
              },
            )
          else ...[
            Text(
              'Your story, your way',
              textAlign: TextAlign.center,
              style: GoogleFonts.bitter(
                color: Colors.white38,
                fontSize: 13,
                fontStyle: FontStyle.italic,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: (!_isGenerating && data.isComplete)
                    ? _launchStoryCreation
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: creatorAccent,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: creatorAccent.withValues(alpha: 0.4),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
                child: Text(
                  'Start Writing',
                  style: GoogleFonts.sourceSans3(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            _buildPickSomethingNewButton(),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// Shown above the review when the child tapped "What happens next?" on a
  /// story. The close button turns it back into an ordinary new story.
  Widget _buildSequelBanner(WizardData data) {
    final title = (data.sequelOfTitle ?? '').trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Container(
        key: const Key('sequel_banner'),
        padding: const EdgeInsets.only(left: 14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white38),
        ),
        child: Row(
          children: [
            const Icon(Icons.arrow_circle_right_rounded,
                color: Colors.white, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  title.isEmpty
                      ? 'This story carries on from your last one.'
                      : 'What happens after “$title”',
                  maxLines: 2,
                  softWrap: true,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Make a new story instead',
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              onPressed: () => setState(() {
                data.sequelOfStoryId = null;
                data.sequelOfTitle = null;
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountdownOverlay(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.75),
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 400),
              transitionBuilder: (child, anim) {
                final curved = CurvedAnimation(
                  parent: anim,
                  curve: Curves.easeOutBack,
                );
                return ScaleTransition(
                  scale: Tween<double>(begin: 2.0, end: 1.0).animate(curved),
                  child: FadeTransition(opacity: anim, child: child),
                );
              },
              child: Text(
                '$_countdownNumber',
                key: ValueKey(_countdownNumber),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 120,
                  fontWeight: FontWeight.w900,
                  shadows: [
                    Shadow(
                      blurRadius: 32,
                      color: Color(0xFFBE8FFF),
                      offset: Offset(0, 0),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.wizardData;
    final screenWidth = MediaQuery.of(context).size.width;
    final band =
        Theme.of(context).extension<AgeBandThemeData>() ?? explorerTheme;

    Widget wrapCountdown(Widget content) {
      // "What happens next": say which story this one carries on from, on
      // every band's version of this screen.
      final body = (data.sequelOfStoryId != null && !_isGenerating)
          ? Column(
              children: [
                _buildSequelBanner(data),
                Expanded(child: content),
              ],
            )
          : content;
      if (!_showCountdown) return body;
      return Stack(children: [body, _buildCountdownOverlay(context)]);
    }

    // Sprout band (ages 2-5) skips the full review — show a single celebration
    // screen with a GO! button. Children this age don't need to re-confirm choices.
    if (band.band == AgeBand.sprout) {
      return wrapCountdown(_buildSproutLaunchScreen(context, band));
    }

    // Adventurer band (9-11) gets a mission briefing layout instead of the
    // standard orb-centric review.
    if (band.band == AgeBand.adventurer) {
      return wrapCountdown(
          _buildAdventurerMissionBriefing(context, band, data));
    }

    // Creator band (12-14) gets a story pitch document layout — no orb, clean card.
    if (band.band == AgeBand.creator) {
      return wrapCountdown(_buildCreatorPitchDocument(context, band, data));
    }

    // Adolescent/adult band: minimal dark card — protagonist, setting, CTA only.
    if (band.band == AgeBand.adolescent || band.band == AgeBand.adult) {
      return wrapCountdown(_buildAdolescentMinimalReview(context, band, data));
    }

    final orbSize =
        (screenWidth - band.space(64)).clamp(180.0, 220.0).toDouble();
    final heroFallback = band.heroLabel;
    final sideCircleSize = band.touchTarget(88).clamp(72.0, 112.0).toDouble();
    final scrollContent = SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: band.space(AppSpacing.lg),
            vertical: band.space(AppSpacing.xl)),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                MagicEarButton(
                  spokenText: _buildReviewSpokenText(band),
                  size: 32,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    band.band.isMature
                        ? "Review Your Story Brief"
                        : band.band == AgeBand.adventurer
                            ? "Review Your Adventure"
                            : "Your Adventure Awaits!",
                    textAlign: TextAlign.center,
                    softWrap: true,
                    overflow: TextOverflow.visible,
                    style: (band.band.isMature)
                        ? GoogleFonts.sourceSans3(
                            color: band.accent,
                            fontSize: band.heading(20),
                            fontWeight: FontWeight.bold,
                          )
                        : (band.band == AgeBand.adventurer)
                            ? GoogleFonts.bitter(
                                color: band.accent,
                                fontSize: band.heading(20),
                                fontWeight: FontWeight.bold,
                              )
                            : GoogleFonts.cinzelDecorative(
                                color: band.accent,
                                fontSize: band.heading(18),
                                fontWeight: FontWeight.bold,
                              ),
                  ),
                ),
              ],
            ),
            SizedBox(height: band.space(24)),
            // ── Hero orb (avatar only, no overlapping circles) ───────────────
            _PopInReveal(
              index: 0,
              child: SizedBox(
                height: orbSize + 50,
                child: Stack(alignment: Alignment.center, children: [
                  Container(
                    width: orbSize + 50,
                    height: orbSize + 50,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        const Color(0xFFFFEEA8).withValues(alpha: 0.45),
                        const Color(0xFFE985FF).withValues(alpha: 0.3),
                        const Color(0xFFB5F7FF).withValues(alpha: 0.2),
                        Colors.transparent,
                      ], stops: const [
                        0.0,
                        0.4,
                        0.7,
                        1.0
                      ]),
                    ),
                  ),
                  MagicOrbWidget(
                    imagePath: _scenarioImage,
                    size: orbSize * 0.95,
                    glowColor: band.accent, // MT-262: was hardcoded gold
                    topLabel: _scenarioLabel,
                    label: data.characterName.isNotEmpty
                        ? data.characterName
                        : heroFallback,
                    childScale: 0.92,
                    child: _HeroAvatar(
                      generatedAvatar: data.generatedAvatar,
                      characterName: data.characterName,
                      role: data.selectedArchetypeId,
                    ),
                  ),
                ]),
              ),
            ), // end _PopInReveal index 0
            SizedBox(height: band.space(8)),
            if (data.characterName.isNotEmpty) ...[
              InkWell(
                onTap: _jumpToHero,
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        data.characterName,
                        style: (band.band.isMature)
                            ? GoogleFonts.sourceSans3(
                                color: band.accent, // MT-273: was gold
                                fontSize: band.heading(16),
                                fontWeight: FontWeight.bold,
                              )
                            : (band.band == AgeBand.adventurer)
                                ? GoogleFonts.bitter(
                                    color: const Color(0xFFFFD700),
                                    fontSize: band.heading(16),
                                    fontWeight: FontWeight.bold,
                                  )
                                : GoogleFonts.cinzelDecorative(
                                    color: const Color(0xFFFFD700),
                                    fontSize: band.heading(16),
                                    fontWeight: FontWeight.bold,
                                  ),
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.refresh,
                          color: Colors.white54, size: 14),
                    ],
                  ),
                ),
              ),
              SizedBox(height: band.space(12)),
            ],
            // ── Setting + companion — below the orb so nothing overlaps ──────
            _PopInReveal(
              index: 1,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Setting
                  Flexible(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      MagicalFloat(
                        distance: 6.0,
                        duration: const Duration(seconds: 4),
                        delay: 100,
                        child: _AuraCircle(
                          size: sideCircleSize,
                          auraColor: const Color(0xFFFFD9A6),
                          child: ClipOval(
                              child: SafeAssetImage(
                            _scenarioImage,
                            fit: BoxFit.cover,
                            placeholder: Container(
                              color: const Color(0xFF3B1F6A),
                              child: const Icon(Icons.landscape,
                                  color: Colors.white54, size: 40),
                            ),
                          )),
                        ),
                      ),
                      SizedBox(height: band.space(6)),
                      InkWell(
                        onTap: _jumpToScene,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                              horizontal: band.space(10),
                              vertical: band.space(4)),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.2),
                                width: 1),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(_scenarioLabel,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 2,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontSize: band.body(11),
                                        fontWeight: FontWeight.bold)),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.refresh,
                                  color: Colors.white54, size: 14),
                            ],
                          ),
                        ),
                      ),
                    ]),
                  ),
                  // Companion (only if selected)
                  if (data.selectedCompanions.isNotEmpty) ...[
                    SizedBox(width: band.space(24)),
                    Flexible(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        MagicalFloat(
                          distance: 6.0,
                          duration: const Duration(seconds: 4),
                          delay: 500,
                          child: _AuraCircle(
                            size: sideCircleSize,
                            auraColor: const Color(0xFFF3AEFF),
                            child: _CompanionAvatar(
                                companionImage: _companionImage),
                          ),
                        ),
                        SizedBox(height: band.space(6)),
                        InkWell(
                          onTap: _jumpToCompanions,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                                horizontal: band.space(10),
                                vertical: band.space(4)),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    data.companionNames.isNotEmpty
                                        ? data.companionNames.first
                                        : 'Companion',
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontSize: band.body(12),
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(Icons.refresh,
                                    color: Colors.white54, size: 14),
                              ],
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ],
                ],
              ), // end Row
            ), // end _PopInReveal index 1
            SizedBox(height: band.space(24)),
            // ── Read-only story summary ──────────────────────────────────────
            _StaggeredReveal(
                index: 0,
                child: _SummaryRow(
                    icon: Icons.auto_stories,
                    label: _storyTypeLabel(data, band),
                    band: band,
                    onTap: _jumpToStoryType,
                    colorAccent: const Color(0xFF9C4DCC),
                    isShimmering: true)), // MR-2: shimmer on primary row
            SizedBox(height: band.space(8)),
            if (band.band != AgeBand.sprout)
              _StaggeredReveal(
                index: 1,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: band.space(4)),
                  child: Wrap(
                    spacing: band.space(8),
                    runSpacing: band.space(8),
                    alignment: WrapAlignment.center,
                    children: [
                      _LengthChip(
                        label: _lengthLabelForBand('quick', band),
                        isSelected: data.storyLength == 'quick',
                        onTap: () => setState(() => data.storyLength = 'quick'),
                        band: band,
                      ),
                      _LengthChip(
                        label: _lengthLabelForBand('standard', band),
                        isSelected: data.storyLength == 'standard',
                        onTap: () =>
                            setState(() => data.storyLength = 'standard'),
                        band: band,
                      ),
                      _LengthChip(
                        label: _lengthLabelForBand('epic', band),
                        isSelected: data.storyLength == 'epic',
                        onTap: () => setState(() => data.storyLength = 'epic'),
                        band: band,
                      ),
                    ],
                  ),
                ),
              ),
            if (data.customElements.isNotEmpty) ...[
              SizedBox(height: band.space(8)),
              _StaggeredReveal(
                  index: 2,
                  child: _SummaryRow(
                      icon: Icons.auto_awesome,
                      band: band,
                      label: '"${data.customElements}"',
                      onTap: _jumpToScene,
                      colorAccent: const Color(0xFFFFD54F),
                      isShimmering: true)),
            ],
            if (data.companionNames.isNotEmpty) ...[
              SizedBox(height: band.space(8)),
              _StaggeredReveal(
                  index: 3,
                  child: _SummaryRow(
                    icon: Icons.favorite,
                    band: band,
                    label: data.companionNames.join(', '),
                    onTap: _jumpToCompanions,
                    colorAccent: const Color(0xFFF06292),
                    leadingAvatar:
                        _CompanionAvatar(companionImage: _companionImage),
                  )),
            ],
            if (data.interactiveMode) ...[
              SizedBox(height: band.space(12)),
              Container(
                padding: EdgeInsets.all(band.space(14)),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFFFFD54F).withValues(alpha: 0.45),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      band.band.isMature
                          ? 'Want the same pick-a-path story without the screen?'
                          : 'Want this adventure in audio-only bedtime mode?',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: band.body(13),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: band.space(10)),
                    OutlinedButton.icon(
                      onPressed: _launchAudioOnlyAdventure,
                      icon: const Icon(Icons.bedtime_outlined),
                      label: Text(
                        band.band.isMature
                            ? 'Start Audio-Only Adventure'
                            : 'Start Bedtime Audio Adventure',
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFFFE082),
                        side: BorderSide(
                          color: const Color(0xFFFFE082).withValues(alpha: 0.7),
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: band.space(16),
                          vertical: band.space(12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            SizedBox(height: band.space(AppSpacing.xxl)),
            Center(
                child: _generationError != null
                    ? _GenerationErrorWidget(
                        isSprout: band.band == AgeBand.sprout,
                        onRetry: () {
                          setState(() => _generationError = null);
                          _launchStoryCreation();
                        },
                      )
                    : _isGenerating
                        ? MagicalLoadingView(
                            status: _loadingStatus,
                            onCancel: _cancelGeneration,
                            isSproutBand: band.band == AgeBand.sprout,
                            companionImagePath: band.band == AgeBand.sprout
                                ? _companionImage
                                : null,
                            progress: _honestProgress,
                            partialText: _partialTextForLoadingView,
                          )
                        : _PulsingCastSpellFrame(
                            isReady: !_isGenerating && data.isComplete,
                            child: ImageMakeMagicButton(
                                onTap: _launchStoryCreation,
                                isEnabled: !_isGenerating && data.isComplete,
                                label: band.launchStoryLabel))),
            const SizedBox(height: 8),
            _buildPickSomethingNewButton(),
            SizedBox(height: band.space(AppSpacing.xl)),
          ],
        ),
      ),
    );
    return wrapCountdown(scrollContent);
  }
}

/// A labeled row used inside the Creator band pitch document card.
class _PitchRow extends StatelessWidget {
  const _PitchRow({
    required this.icon,
    required this.label,
    required this.value,
    this.leadingWidget, // MR-4: optional avatar thumbnail before the value
    this.onTap,
  });
  final IconData icon;
  final String label;
  final String value;
  final Widget? leadingWidget;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, color: Colors.white38, size: 16),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: GoogleFonts.sourceSans3(
              color: Colors.white38, fontSize: 12, fontWeight: FontWeight.w600),
        ),
        if (leadingWidget != null) ...[
          leadingWidget!,
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            value,
            style: GoogleFonts.sourceSans3(color: Colors.white70, fontSize: 12),
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ),
        if (onTap != null) ...[
          const SizedBox(width: 6),
          const Icon(Icons.refresh, color: Colors.white54, size: 14),
        ],
      ],
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: row,
      ),
    );
  }
}

class _AuraCircle extends StatelessWidget {
  final double size;
  final Color auraColor;
  final Widget child;
  const _AuraCircle(
      {required this.size, required this.auraColor, required this.child});
  @override
  Widget build(BuildContext context) {
    return Stack(alignment: Alignment.center, children: [
      Container(
          width: size + 50,
          height: size + 50,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                auraColor.withValues(alpha: 0.4),
                auraColor.withValues(alpha: 0.2),
                Colors.transparent
              ], stops: const [
                0.0,
                0.5,
                1.0
              ]))),
      Container(
          width: size + 32,
          height: size + 32,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                auraColor.withValues(alpha: 0.7),
                auraColor.withValues(alpha: 0.4),
                auraColor.withValues(alpha: 0.2),
                Colors.transparent
              ], stops: const [
                0.0,
                0.4,
                0.7,
                1.0
              ]))),
      Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
            BoxShadow(
                color: Colors.white.withValues(alpha: 0.8),
                blurRadius: 16,
                spreadRadius: -2),
            BoxShadow(
                color: auraColor.withValues(alpha: 0.9),
                blurRadius: 50,
                spreadRadius: 6),
            BoxShadow(
                color: const Color(0xFFFFE4B8).withValues(alpha: 0.7),
                blurRadius: 30,
                spreadRadius: 2),
            BoxShadow(
                color: Colors.white.withValues(alpha: 0.4),
                blurRadius: 60,
                spreadRadius: 10)
          ]),
          child: child),
    ]);
  }
}

class _HeroAvatar extends StatelessWidget {
  final GeneratedAvatar? generatedAvatar;
  final String characterName;
  final String? role;
  const _HeroAvatar(
      {required this.generatedAvatar,
      required this.characterName,
      required this.role});
  @override
  Widget build(BuildContext context) {
    if (generatedAvatar == null) {
      return _GradientSphereFallback(
          child: _HeroFallbackIdentity(name: characterName, role: role));
    }
    final data = generatedAvatar!.imageBase64;
    Widget img;
    if (data.startsWith('assets/')) {
      img = SafeAssetImage(data, fit: BoxFit.cover);
    } else if (data.startsWith('http')) {
      img = Image.network(data, fit: BoxFit.cover);
    } else {
      try {
        img =
            Image.memory(base64Decode(data.split(',').last), fit: BoxFit.cover);
      } catch (_) {
        return _GradientSphereFallback(
            child: _HeroFallbackIdentity(name: characterName, role: role));
      }
    }
    // Crystal-ball glow: brighten the image + add a white radial highlight
    return ClipOval(
      child: Stack(fit: StackFit.expand, children: [
        ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            1.15,
            0,
            0,
            0,
            15,
            0,
            1.15,
            0,
            0,
            15,
            0,
            0,
            1.15,
            0,
            15,
            0,
            0,
            0,
            1,
            0,
          ]),
          child: img,
        ),
        // Radial white glow from the centre — like light through a crystal
        DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                Colors.white.withAlpha(55),
                Colors.white.withAlpha(20),
                Colors.transparent,
              ],
              stops: const [0.0, 0.45, 0.9],
            ),
          ),
        ),
      ]),
    );
  }
}

class _HeroFallbackIdentity extends StatelessWidget {
  final String name;
  final String? role;
  const _HeroFallbackIdentity({required this.name, required this.role});
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
            role?.toLowerCase().contains('artist') == true
                ? Icons.palette
                : (role?.toLowerCase().contains('athlete') == true
                    ? Icons.bolt
                    : Icons.face),
            color: Colors.white,
            size: 20),
        const SizedBox(height: 1),
        Text(name.isNotEmpty ? name[0].toUpperCase() : 'H',
            style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 12)),
      ],
    );
  }
}

class _CompanionAvatar extends StatelessWidget {
  final String? companionImage;
  const _CompanionAvatar({required this.companionImage});
  @override
  Widget build(BuildContext context) {
    if (companionImage == null) {
      return const _GradientSphereFallback(
          child: Icon(Icons.pets, color: Colors.white, size: 48));
    }
    if (companionImage!.startsWith('assets/')) {
      return ClipOval(
        clipBehavior: Clip.antiAlias,
        child: SafeAssetImage(
          companionImage!,
          fit: BoxFit.cover,
          placeholder: const _GradientSphereFallback(
            child: Icon(Icons.pets, color: Colors.white, size: 48),
          ),
        ),
      );
    }
    if (companionImage!.startsWith('http')) {
      return ClipOval(
        clipBehavior: Clip.antiAlias,
        child: Image.network(companionImage!, fit: BoxFit.cover),
      );
    }
    try {
      final normalized = companionImage!.contains(',')
          ? companionImage!.split(',').last
          : companionImage!;
      return ClipOval(
        clipBehavior: Clip.antiAlias,
        child: Image.memory(base64Decode(normalized), fit: BoxFit.cover),
      );
    } catch (_) {
      return const _GradientSphereFallback(
          child: Icon(Icons.pets, color: Colors.white, size: 48));
    }
  }
}

class _GradientSphereFallback extends StatelessWidget {
  final Widget child;
  const _GradientSphereFallback({required this.child});
  @override
  Widget build(BuildContext context) {
    return Container(
        clipBehavior: Clip.hardEdge,
        decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [
              Color(0xFFFFF3D6),
              Color(0xFFEAA6FF),
              Color(0xFFAA7CEB)
            ], stops: [
              0.1,
              0.6,
              1.0
            ])),
        child: Center(
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        ));
  }
}

class _PulsingCastSpellFrame extends StatefulWidget {
  final bool isReady;
  final Widget child;
  const _PulsingCastSpellFrame({required this.isReady, required this.child});
  @override
  State<_PulsingCastSpellFrame> createState() => _PulsingCastSpellFrameState();
}

class _PulsingCastSpellFrameState extends State<_PulsingCastSpellFrame>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  @override
  initState() {
    super.initState();
    _ctrl =
        AnimationController(vsync: this, duration: const Duration(seconds: 2));
    // Looping pulse started in didChangeDependencies so MotionPrefs.reduceMotion
    // is honored (WCAG 2.2 AA SC 2.2.2 Pause, Stop, Hide).
  }

  @override
  didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.isReady) _startPulse();
  }

  @override
  didUpdateWidget(old) {
    super.didUpdateWidget(old);
    if (widget.isReady != old.isReady) {
      if (widget.isReady) {
        _startPulse();
      } else {
        _ctrl.stop();
      }
    }
  }

  /// Starts the looping "cast spell" pulse only when motion is allowed.
  void _startPulse() {
    if (MotionPrefs.reduceMotion(context)) return;
    if (!_ctrl.isAnimating) _ctrl.repeat(reverse: true);
  }

  @override
  dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
        animation: _ctrl,
        builder: (ctx, child) =>
            Padding(padding: const EdgeInsets.all(8), child: child),
        child: widget.child);
  }
}

class _SummaryRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final AgeBandThemeData band;
  final VoidCallback? onTap;
  final Color? colorAccent;
  final Widget? leadingAvatar;
  final bool isShimmering;

  const _SummaryRow({
    required this.icon,
    required this.label,
    required this.band,
    this.onTap,
    this.colorAccent,
    this.leadingAvatar,
    this.isShimmering = false,
  });

  @override
  Widget build(BuildContext context) {
    Widget content = Semantics(
        button: true,
        label: 'Summary item: $label. Double tap to go back and edit.',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(band.radiusMd),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: band.space(16),
                vertical: band.space(14),
              ),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(35),
                borderRadius: BorderRadius.circular(band.radiusMd),
                // MR-1: border color tracks the row's accent so each card is
                // visually distinct (blue/gold/purple/pink per content type).
                border: Border.all(
                  color: colorAccent != null
                      ? colorAccent!.withAlpha(90)
                      : const Color(0xFFD4A0FF).withAlpha(80),
                ),
              ),
              child: Row(
                children: [
                  // Left accent bar
                  if (colorAccent != null)
                    Container(
                      width: band.space(4),
                      height: band.touchTarget(24),
                      margin: EdgeInsets.only(right: band.space(12)),
                      decoration: BoxDecoration(
                        color: colorAccent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),

                  // Leading Avatar or Icon
                  if (leadingAvatar != null) ...[
                    SizedBox(
                      width: 36,
                      height: 36,
                      child: leadingAvatar!,
                    ),
                    SizedBox(width: band.space(12)),
                  ] else ...[
                    Icon(
                      icon,
                      color: const Color(0xFFFFD700),
                      size: band.body(24),
                    ),
                    SizedBox(width: band.space(12)),
                  ],

                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                          color: Colors.white, fontSize: band.body(16)),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2,
                    ),
                  ),
                  if (onTap != null) ...[
                    SizedBox(width: band.space(8)),
                    const Icon(Icons.refresh, color: Colors.white54, size: 14),
                  ],
                ],
              ),
            ),
          ),
        ));

    if (isShimmering) {
      return _ShimmerWrapper(child: content);
    }
    return content;
  }
}

class _ShimmerWrapper extends StatefulWidget {
  final Widget child;
  const _ShimmerWrapper({required this.child});
  @override
  State<_ShimmerWrapper> createState() => _ShimmerWrapperState();
}

class _ShimmerWrapperState extends State<_ShimmerWrapper>
    with SingleTickerProviderStateMixin {
  late AnimationController _shimmerController;
  @override
  void initState() {
    super.initState();
    _shimmerController =
        AnimationController(vsync: this, duration: const Duration(seconds: 3))
          ..repeat();
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ageBand = Theme.of(context).extension<AgeBandThemeData>();
    return AnimatedBuilder(
      animation: _shimmerController,
      builder: (context, child) {
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            return (ageBand?.accentShimmer ??
                    const LinearGradient(
                        colors: [Colors.white24, Colors.white, Colors.white24]))
                .createShader(
              Rect.fromLTWH(
                -bounds.width + (bounds.width * 2 * _shimmerController.value),
                0,
                bounds.width,
                bounds.height,
              ),
            );
          },
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

class _StaggeredReveal extends StatefulWidget {
  final Widget child;
  final int index;
  const _StaggeredReveal({required this.child, required this.index});
  @override
  State<_StaggeredReveal> createState() => _StaggeredRevealState();
}

class _StaggeredRevealState extends State<_StaggeredReveal>
    with SingleTickerProviderStateMixin {
  late AnimationController _anim;
  late Animation<double> _opacity;
  late Animation<Offset> _slide;
  Timer? _staggerTimer;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _opacity = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(0, 0.2), end: Offset.zero)
        .animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutBack));
    _staggerTimer = Timer(Duration(milliseconds: 100 * widget.index), () {
      if (mounted) _anim.forward();
    });
  }

  @override
  void dispose() {
    _staggerTimer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
        opacity: _opacity,
        child: SlideTransition(position: _slide, child: widget.child));
  }
}

/// Scale+fade pop-in entrance, with elasticOut curve.
/// Respects MotionPrefs — shows child immediately when reduce-motion is on.
class _PopInReveal extends StatefulWidget {
  final Widget child;
  final int index;
  const _PopInReveal({required this.child, required this.index});
  @override
  State<_PopInReveal> createState() => _PopInRevealState();
}

class _PopInRevealState extends State<_PopInReveal>
    with SingleTickerProviderStateMixin {
  late AnimationController _anim;
  late Animation<double> _scale;
  late Animation<double> _opacity;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _scale = Tween<double>(begin: 0.55, end: 1.0)
        .animate(CurvedAnimation(parent: _anim, curve: Curves.elasticOut));
    _opacity = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _timer = Timer(Duration(milliseconds: 80 + widget.index * 200), () {
      if (mounted) _anim.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MotionPrefs.reduceMotion(context)) return widget.child;
    return FadeTransition(
      opacity: _opacity,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

/// Full-screen child-friendly error widget shown when story generation fails.
class _GenerationErrorWidget extends StatelessWidget {
  final bool isSprout;
  final VoidCallback onRetry;
  const _GenerationErrorWidget({required this.isSprout, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isSprout)
            const Column(
              children: [
                Text('🌧️', style: TextStyle(fontSize: 52)),
                SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('💧', style: TextStyle(fontSize: 20)),
                    SizedBox(width: 8),
                    Text('💧', style: TextStyle(fontSize: 20)),
                  ],
                ),
              ],
            )
          else
            const Text('✨', style: TextStyle(fontSize: 56)),
          const SizedBox(height: 16),
          Text(
            isSprout
                ? 'Uh oh! Something went wiggly.\nLet\'s try again!'
                : 'Something went wrong.\nWant to try again?',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: isSprout ? 22 : 18,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.auto_awesome, size: 22),
              label: Text(
                isSprout ? 'Try Again! ✨' : 'Try Again',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF9C4DCC),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LengthChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final AgeBandThemeData band;

  const _LengthChip({
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.band,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: EdgeInsets.symmetric(
          horizontal: band.space(16),
          vertical: band.space(10),
        ),
        decoration: BoxDecoration(
          color: isSelected
              ? band.accent.withValues(alpha: 0.3)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(band.buttonRadiusBase),
          border: Border.all(
            color: isSelected ? band.accent : Colors.white24,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? band.accent : band.textOnDark,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            fontSize: band.body(14),
          ),
        ),
      ),
    );
  }
}
