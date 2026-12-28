import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../data/companion_data.dart';
import '../services/app_tts_service.dart';
import '../services/api_service_manager.dart';
import '../services/bedtime_replay_service.dart';
import '../services/interactive_story_service.dart';
import '../services/companion_unlock_service.dart';
import '../services/user_identity_service.dart';
import '../widgets/companion_arrival_card.dart' show companionForId;
import '../widgets/crisis_resources_panel.dart';
import '../models/story_generation_result.dart' show StoryGenerationCancelled;
import '../models.dart';
import '../models/hero_saga.dart';
import '../models/local/hero_profile_local.dart';
import '../providers/hero_profile_provider.dart';
import '../providers/hero_saga_provider.dart';
import '../theme/age_band_theme.dart';
import 'bedtime_tap_gate.dart';
import 'wizard_steps/superhero_entry_screen.dart' show SuperheroEntryScreen;
import 'wizard_steps/wizard_data_mapper.dart';
import '../theme/app_theme.dart';

/// Voice-driven bedtime story wizard.
/// Minimal screen — just a pulsing star and voice interaction.
/// The spoken goodnight at the end of a bedtime story. When the story
/// unlocked a magic companion, it is mentioned quietly, as something to look
/// forward to tomorrow; the screen stays dark and no card is shown.
String bedtimeDonePrompt({
  required String childName,
  required bool isMature,
  String? newBuddyName,
}) {
  final buddy = (newBuddyName == null || newBuddyName.trim().isEmpty)
      ? null
      : newBuddyName.trim();
  if (isMature) {
    return buddy == null
        ? "That's the end. Rest well, $childName."
        : "That's the end. $buddy has joined your companions. "
            "Rest well, $childName.";
  }
  return buddy == null
      ? "The end. Goodnight, $childName. Sweet dreams."
      : "The end. $buddy will be waiting to meet you tomorrow. "
          "Goodnight, $childName. Sweet dreams.";
}

class BedtimeWizardScreen extends ConsumerStatefulWidget {
  final String childName;
  final int childAge;
  final bool isInteractive;
  final int timerMinutes;

  // MT-361(b): "Play last night's story again". When both are non-empty the
  // wizard skips the whole Q&A flow and goes straight to narrating this saved
  // story instead of generating a new one — zero generation cost, instant
  // start. Passed in by bedtime_launch_sheet.dart's replay entry point.
  final String? replayTitle;
  final String? replayStoryText;

  // MT-361(e): answers already collected by the VISUAL wizard, handed over so
  // bedtime mode does not re-ask by voice what the user just typed. Any seed
  // left null is still asked for; a fully-seeded launch lands straight on the
  // confirm recap. Mirrors the replay* pattern above: the caller decides how
  // much of the Q&A to pre-fill.
  final String? seedHeroName;
  final String? seedCompanion;
  final String? seedSetting;
  final String? seedFeeling;
  final int? seedDurationMinutes;

  const BedtimeWizardScreen({
    super.key,
    required this.childName,
    required this.childAge,
    this.isInteractive = false,
    this.timerMinutes = 0,
    this.replayTitle,
    this.replayStoryText,
    this.seedHeroName,
    this.seedCompanion,
    this.seedSetting,
    this.seedFeeling,
    this.seedDurationMinutes,
  });

  @override
  ConsumerState<BedtimeWizardScreen> createState() =>
      _BedtimeWizardScreenState();
}

enum BedtimeStep {
  greeting, // "Hi [name]! Let's make a bedtime story!"
  age, // "How old are you?" (only asked if age unknown)
  sagaOffer, // Returning hero with continuity — "continue your saga?"
  heroName, // "What's your hero's name?"
  companion, // "Who's coming with you?"
  listeners, // "Are any brothers, sisters, or friends listening too?"
  setting, // "Where will your adventure happen?"
  feeling, // "What kind of story?"
  duration, // "How long should the story be?"
  confirm, // "OK! Ready?"
  generating, // "Making your story now... close your eyes..."
  reading, // Reading the story aloud
  done, // "The end. Goodnight!"
}

/// MT-361(e): the step that follows [step] when it is SKIPPED because the
/// visual wizard already supplied that answer.
///
/// This must mirror, case for case, the `_advance(...)` target each spoken
/// case in `_runStep` chooses — a seeded hand-off has to walk the same route
/// a voice run would. It is a top-level pure function (rather than a method)
/// purely so that correspondence can be unit-tested without standing up the
/// whole voice wizard, which pulls in speech recognition, TTS, Riverpod
/// providers and the network.
///
/// Note it does NOT carry the spoken companion case's Sprout side effects
/// (`_feelingChoice`/`_storyDurationMinutes`); `_advance` applies those before
/// calling this, since they mutate state rather than routing.
@visibleForTesting
BedtimeStep bedtimeStepAfterSkipping(
  BedtimeStep step, {
  required bool isSprout,
  required bool continueSaga,
}) {
  switch (step) {
    case BedtimeStep.heroName:
      return BedtimeStep.companion;
    case BedtimeStep.companion:
      // Sprout never hears the listeners question.
      return isSprout ? BedtimeStep.setting : BedtimeStep.listeners;
    case BedtimeStep.setting:
      return isSprout ? BedtimeStep.generating : BedtimeStep.feeling;
    case BedtimeStep.feeling:
      return BedtimeStep.duration;
    case BedtimeStep.duration:
      // A saga continuation was confirmed at the offer step — no recipe to
      // read back, so confirm is skipped entirely.
      return continueSaga ? BedtimeStep.generating : BedtimeStep.confirm;
    default:
      return step;
  }
}

/// MT-433: which single question a "change it" answer points at, or null
/// when the answer names nothing recognisable (the caller then falls back to
/// walking the questions again, as before).
///
/// Pure and top-level so the keyword mapping is unit-testable without the
/// voice wizard. Order matters: "friendship" must reach the story-kind case
/// before "friend" reaches the companion case, and "who's listening" must
/// reach listeners before "who" reaches the companion case.
@visibleForTesting
BedtimeStep? bedtimeStepToChange(String answer) {
  final a = answer.toLowerCase();
  if (a.trim().isEmpty) return null;
  // Whole words only: "dragon" must not match "go", "bedtime" must not match
  // "time", and "friendship" must not match "friend".
  bool has(List<String> words) =>
      RegExp('\\b(?:${words.join('|')})\\b').hasMatch(a);
  if (has([
    'listen',
    'listening',
    'listeners',
    'brother',
    'sister',
    'sibling',
    'just me'
  ])) {
    return BedtimeStep.listeners;
  }
  if (has([
    'long',
    'longer',
    'length',
    'minute',
    'minutes',
    'short',
    'shorter',
    'time'
  ])) {
    return BedtimeStep.duration;
  }
  if (has([
    'kind',
    'vibe',
    'mood',
    'feeling',
    'brave',
    'funny',
    'friendship',
    'calm',
    'calming',
    'adventure',
    'story',
  ])) {
    return BedtimeStep.feeling;
  }
  if (has([
    'place',
    'where',
    'setting',
    'world',
    'forest',
    'cave',
    'castle',
    'sea'
  ])) {
    return BedtimeStep.setting;
  }
  // A child often names the creature instead of the question, so the chip
  // animals count too.
  if (has([
    'buddy',
    'companion',
    'friend',
    'who',
    'coming',
    'pal',
    'dragon',
    'bunny',
    'owl',
    'fox',
    'wolf',
    'panther',
    'phoenix',
    'robin',
  ])) {
    return BedtimeStep.companion;
  }
  return null;
}

/// MT-434(c): the catalogue companion a bedtime pick corresponds to, so the
/// story request carries that companion's description and signature power
/// under the name the child actually chose. Null when nothing in the
/// catalogue matches (the request then carries the bare name, as before).
///
/// "Shining Puppy" is the catalogue dog; the rest match on the species word
/// the same way the mapper's own lookup does.
@visibleForTesting
String? bedtimeCompanionCatalogueId(String name) {
  final lower = name.toLowerCase();
  if (lower.contains('puppy')) return 'dog';
  for (final c in magicCompanions) {
    if (lower.contains(c.id)) return c.id;
  }
  return null;
}

/// MT-433: where the flow goes after the one question the child asked to
/// change has been re-asked — back to the recipe read-back, never onward
/// through the remaining questions. Generating is left alone so a Sprout
/// path (which has no read-back) is unaffected.
@visibleForTesting
BedtimeStep bedtimeStepAfterSingleChange(BedtimeStep next) =>
    next == BedtimeStep.generating ? next : BedtimeStep.confirm;

class _BedtimeWizardScreenState extends ConsumerState<BedtimeWizardScreen>
    with TickerProviderStateMixin {
  final SpeechToText _speech = SpeechToText();
  bool _speechAvailable = false;

  BedtimeStep _step = BedtimeStep.greeting;
  final WizardData _wizardData = WizardData();

  // Collected answers
  String? _heroName;
  String? _companionChoice;
  List<String> _listenerNames = [];
  String? _settingChoice;
  int _resolvedAge = 0; // 0 = not yet set
  String? _feelingChoice;
  int _storyDurationMinutes = 15;

  // Saga continuity (MT-235): a returning hero's saved profile + saga, keyed
  // by the same stable name-derived id the superhero flow uses. Loaded on
  // init; when continuity exists the wizard offers "continue your saga" and
  // the story runs as the next Issue (superhero theme + prior_saga) with a
  // calming bedtime overlay applied server-side.
  String _characterId = '';
  HeroSaga? _saga;
  HeroProfileLocal? _heroProfile;
  bool _continueSaga = false;

  // UI state
  String _statusText = '';

  // Tap-to-choose fallback: choice chips shown alongside each question so the
  // flow still works when the mic is unavailable (web/desktop/denied
  // permission) or a child prefers tapping. A tap resolves the same await
  // that speech does. The gate is armed the moment the chips appear, so a
  // tap made while the question is still being narrated counts (MT-430).
  List<String> _choiceOptions = [];
  final BedtimeTapGate _tapGate = BedtimeTapGate();

  // MT-433: set while the child is changing exactly one recipe answer from
  // the read-back; _advance returns to the read-back once it is re-asked.
  BedtimeStep? _changingOnly;

  // PERF-04: backend task id of the in-flight generation. dispose() cancels the
  // worker if the user leaves before the story is ready. Nulled once the story
  // arrives so a later dispose doesn't fire a pointless cancel.
  String? _activeTaskId;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _timerExpired = false;

  // Screen-free dimming: once narration starts the UI fades to near-black so
  // the phone can sit face-up without lighting the room. A tap wakes it
  // briefly (to find Exit); questions undim automatically (chips must be
  // visible for the no-mic path).
  bool _dimmed = false;
  Timer? _undimTimer;

  late AnimationController _orbController;
  Timer? _sleepTimer;

  // MT-361(c): the story-body narration loop (_readStoryAloud) previously
  // always used AppTtsService.speak's default rateScale (0.85) with no
  // young-band slowdown, even though the wizard's Q&A copy already reads
  // differently per band. 0.65 mirrors the Sprout-specific rate other
  // screens already use for this band (see life_quest_screen.dart and
  // hero_creator_step.dart's _speakForSprout) — slower than the default,
  // but not as slow as the 0.6-0.72 used for short single-line prompts,
  // since a full story read at that pace would run long.
  static const double _sproutStoryRateScale = 0.65;

  int get _effectiveAge => _resolvedAge > 0
      ? _resolvedAge
      : (widget.childAge > 0 ? widget.childAge : 8);
  AgeBand get _ageBand => ageBandFromAge(_effectiveAge);
  bool get _isMature =>
      _ageBand == AgeBand.creator ||
      _ageBand == AgeBand.adolescent ||
      _ageBand == AgeBand.adult;
  bool get _isYoung =>
      _ageBand == AgeBand.sprout || _ageBand == AgeBand.explorer;
  bool get _isSprout => _ageBand == AgeBand.sprout;

  @override
  void initState() {
    super.initState();
    _orbController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    // Screen-free mode's core promise: the phone can be put down and the
    // story keeps playing. Without a wakelock the device sleeps mid-story
    // and TTS dies with it. Released when the story ends (_releaseWakelock
    // in the done/timer paths) so a dark phone left on the nightstand
    // eventually times out per system settings. Best-effort: not every
    // platform grants it (web needs a user gesture + https), and bedtime
    // must never fail because the lock did.
    unawaited(WakelockPlus.enable().catchError((_) {}));

    if (widget.timerMinutes > 0) {
      _sleepTimer =
          Timer(Duration(minutes: widget.timerMinutes), _handleSleepTimer);
    }

    _initAndStart();
  }

  void _releaseWakelock() {
    unawaited(WakelockPlus.disable().catchError((_) {}));
  }

  /// Fade the UI once narration is running; bring it back for anything that
  /// needs eyes (questions, errors, crisis resources).
  void _setDimmed(bool value) {
    if (!mounted || _dimmed == value) return;
    setState(() => _dimmed = value);
  }

  /// A tap on a dimmed screen wakes it for a few seconds (long enough to
  /// find Exit), then re-dims if the story is still being narrated.
  void _wakeScreenBriefly() {
    _undimTimer?.cancel();
    _setDimmed(false);
    _undimTimer = Timer(const Duration(seconds: 12), () {
      if (mounted &&
          (_step == BedtimeStep.reading || _step == BedtimeStep.done)) {
        _setDimmed(true);
      }
    });
  }

  // Name of a magic companion tonight's story unlocked, if any.
  String? _arrivedCompanionName;

  void _handleSleepTimer() async {
    _timerExpired = true;
    _sleepTimer?.cancel();
    await _speech.stop();
    await AppTtsService.instance.stop();
    if (!mounted) return;
    setState(() => _step = BedtimeStep.done);
    await _speak(_isMature
        ? "Time's up. Rest well, ${widget.childName}."
        : "It's time for sleep now. Goodnight, ${widget.childName}. Sweet dreams.");
    _settleForTheNight();
  }

  /// End-of-story resting state: the timer fired or the story finished, and
  /// the child may already be asleep. Stay on this dark screen instead of
  /// popping back to the bright home screen, release the wakelock so the
  /// device can time out naturally, and let a tap exit whenever a grown-up
  /// picks the phone up.
  void _settleForTheNight() {
    _releaseWakelock();
    _undimTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _dimmed = true;
      _statusText = 'Tap anywhere to exit';
    });
  }

  Future<void> _initAndStart() async {
    _speechAvailable = await _speech.initialize();
    _resolvedAge = widget.childAge > 0 ? widget.childAge : 0;

    // MT-361(e): adopt whatever the visual wizard already collected. Blank
    // seeds are ignored so a partially-filled hand-off still asks for the
    // rest — _isAnswered() below decides which steps to skip.
    _heroName = _seed(widget.seedHeroName);
    _companionChoice = _seed(widget.seedCompanion);
    _settingChoice = _seed(widget.seedSetting);
    _feelingChoice = _seed(widget.seedFeeling);
    final seededDuration = widget.seedDurationMinutes;
    if (seededDuration != null && seededDuration > 0) {
      _storyDurationMinutes = seededDuration;
    }

    // MT-361(b): "Play last night's story again" — a saved story takes
    // priority over the wizard. No generation, no saga lookup, just narrate
    // straight away.
    final replayText = widget.replayStoryText?.trim();
    if (replayText != null && replayText.isNotEmpty) {
      await _replaySavedStory(replayText);
      return;
    }

    // Load any saved hero + saga for this child so bedtime can continue the
    // story where the superhero flow left off. Continuity is a bonus — a
    // failed load must never block bedtime.
    _wizardData.characterName = widget.childName;
    _characterId = SuperheroEntryScreen.resolveCharacterId(_wizardData);
    try {
      _saga = await ref.read(heroSagaProvider(_characterId).future);
      _heroProfile = await ref.read(heroProfileProvider(_characterId).future);
    } catch (_) {
      _saga = null;
      _heroProfile = null;
    }
    await _runStep();
  }

  /// MT-361(b): narrate a previously-saved bedtime story instead of running
  /// the wizard. Mirrors the tail end of [_runRegularStory] (dim, wind-down
  /// breath, read paragraphs, done) minus everything upstream of "the story
  /// text is ready" — there is no generation call and nothing to save here.
  Future<void> _replaySavedStory(String storyText) async {
    setState(() => _step = BedtimeStep.reading);
    final title = widget.replayTitle?.trim();
    final hasTitle = title != null && title.isNotEmpty;
    await _speak(_isMature
        ? "Playing back your last story${hasTitle ? ', $title' : ''}."
        : "Let's hear your story again!");
    _setDimmed(true);
    await _windDownBreath();
    await _readStoryAloud(storyText);
    if (!_timerExpired) _advance(BedtimeStep.done);
  }

  /// Whether this child can be offered a saga continuation tonight: they have
  /// recorded at least one Issue and are in a band that runs the Hero Saga.
  bool get _canOfferSaga =>
      (_saga?.hasContinuity ?? false) && _ageBand.usesHeroSaga;

  /// The step after age is known: returning heroes get the saga offer.
  BedtimeStep get _stepAfterAge =>
      _canOfferSaga ? BedtimeStep.sagaOffer : BedtimeStep.heroName;

  @override
  void dispose() {
    // PERF-04: if the user leaves before the story is ready, abandon the
    // in-flight backend task (best-effort). No-op once it has finished.
    final taskId = _activeTaskId;
    if (taskId != null && taskId.isNotEmpty) {
      unawaited(ApiServiceManager.cancelTask(taskId));
    }
    _sleepTimer?.cancel();
    _undimTimer?.cancel();
    _releaseWakelock();
    _orbController.dispose();
    _speech.stop();
    AppTtsService.instance.stop();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _runStep() async {
    switch (_step) {
      case BedtimeStep.greeting:
        final greeting = _isMature
            ? 'Hey ${widget.childName}. Let\'s build your story. Just talk to me.'
            : 'Hi ${widget.childName}! Let\'s make a magical bedtime story together. Just talk to me!';
        // Only ask age when we don't already know it — re-asking a known
        // child their age every night is pointless friction.
        await _speakAndAdvance(
          greeting,
          _resolvedAge > 0 ? _stepAfterAge : BedtimeStep.age,
        );
        break;

      case BedtimeStep.age:
        final ageAnswer = await _askQuestion(
          "How old are you? Say a number like five, seven, or ten.",
        );
        final parsed = _parseAge(ageAnswer);
        _resolvedAge =
            parsed > 0 ? parsed : (widget.childAge > 0 ? widget.childAge : 8);
        _advance(_stepAfterAge);
        break;

      case BedtimeStep.sagaOffer:
        final saga = _saga!;
        final savedHeroName = _heroProfile?.heroName?.trim();
        final heroLabel = (savedHeroName != null && savedHeroName.isNotEmpty)
            ? savedHeroName
            : widget.childName;
        // Spoken "Previously in your saga…" — same continuity fields the
        // welcome-back screen renders, condensed for the ear.
        final recap = StringBuffer();
        if (saga.whatChanged != null && saga.whatChanged!.isNotEmpty) {
          recap.write('Last time, ${saga.whatChanged}. ');
        }
        if (saga.nextHook != null && saga.nextHook!.isNotEmpty) {
          recap.write('And remember: ${saga.nextHook} ');
        }
        await _speak('$heroLabel is back! $recap');
        final answer = await _askQuestion(
          'Shall we find out what happens next in issue ${saga.issueNumber + 1} '
          'of your saga? Or say "new story" for something brand new.',
          options: const ['Continue the saga', 'New story'],
        );
        final lower = answer.toLowerCase();
        final wantsNew = lower.contains('new') ||
            lower.contains('different') ||
            lower.contains('fresh') ||
            lower.contains('no');
        final wantsContinue = lower.contains('continue') ||
            lower.contains('saga') ||
            lower.contains('next') ||
            _isAffirmative(answer);
        if (!wantsNew && wantsContinue) {
          // Silence counts as yes — continuing the saga is the cozy default
          // for a returning hero at bedtime.
          _continueSaga = true;
          _heroName = heroLabel;
          _feelingChoice = 'calming';
          _advance(BedtimeStep.duration);
        } else {
          _advance(BedtimeStep.heroName);
        }
        break;

      case BedtimeStep.heroName:
        final answer = await _askQuestion(
          "What's your hero's name? Or should I use ${widget.childName}?",
          options: widget.childName.trim().isNotEmpty
              ? [widget.childName.trim()]
              : const [],
        );
        _heroName = answer.isNotEmpty ? answer : widget.childName;
        _advance(BedtimeStep.companion);
        break;

      case BedtimeStep.companion:
        final answer = await _askQuestion(_companionPrompt(),
            options: _companionOptions());
        _companionChoice = _fuzzyMatchCompanion(answer);
        // Sprout (3-5) gets the shortest possible flow: no listeners, feeling,
        // duration, or read-back — companion, place, story. Duration stays 0
        // (= unsent) so the backend's band word caps rule: an explicit
        // duration OVERRIDES them, and 10 minutes of prose is far too long
        // for this band.
        if (_isSprout) {
          _feelingChoice = 'calming';
          _storyDurationMinutes = 0;
          _advance(BedtimeStep.setting);
        } else {
          _advance(BedtimeStep.listeners);
        }
        break;

      case BedtimeStep.listeners:
        final listenersAnswer = await _askQuestion(
          "Are any brothers, sisters, or friends listening with you tonight? Say their names, or say 'just me'.",
          options: const ['Just me'],
        );
        _listenerNames = _parseListenerNames(listenersAnswer);
        _advance(BedtimeStep.setting);
        break;

      case BedtimeStep.setting:
        final answer =
            await _askQuestion(_settingPrompt(), options: _settingOptions());
        _settingChoice = _fuzzyMatchScenario(answer);
        _advance(_isSprout ? BedtimeStep.generating : BedtimeStep.feeling);
        break;

      case BedtimeStep.feeling:
        final feelingPrompt = _isMature
            ? "What's the vibe? Brave, funny, friendship, or atmospheric?"
            : "What kind of story? A brave adventure, a funny story, a story about friendship, or a calming story?";
        final answer = await _askQuestion(
          feelingPrompt,
          options: const ['Brave', 'Funny', 'Friendship', 'Calming'],
        );
        _feelingChoice = _matchStoryMood(answer);
        _advance(BedtimeStep.duration);
        break;

      case BedtimeStep.duration:
        final answer = await _askQuestion(
          _isMature
              ? "How long should the story be? Ten, fifteen, or twenty minutes?"
              : "How long should the bedtime story be? Ten, fifteen, or twenty minutes?",
          options: const ['10 minutes', '15 minutes', '20 minutes'],
        );
        _storyDurationMinutes = _matchDurationMinutes(answer);
        // A saga continuation was already confirmed at the offer step — no
        // recipe to read back, go straight to generating.
        _advance(_continueSaga ? BedtimeStep.generating : BedtimeStep.confirm);
        break;

      case BedtimeStep.confirm:
        final listenersText = _listenerNames.isEmpty
            ? ''
            : ', with ${_listenerNames.join(' and ')}';
        final summary =
            "$_heroName$listenersText and $_companionChoice in $_settingChoice. A $_feelingChoice story for $_storyDurationMinutes minutes.";
        // MT-434(f): summary already ends in a full stop.
        final answer = await _askQuestion(
          "Here's your story recipe: $summary Shall I make it? Say yes, or tell me what to change.",
          options: const ['Yes!', 'Change it'],
        );
        if (_isAffirmative(answer)) {
          _advance(BedtimeStep.generating);
          break;
        }
        // MT-433: ask which one thing to change. Restarting at the companion
        // question meant five narrated questions to change one answer.
        final what = await _askQuestion(
          _isMature
              ? "Which part? The companion, the place, the vibe, the length, or who's listening?"
              : "What should I change? Your buddy, the place, the kind of story, how long it is, or who's listening?",
          options: _isMature
              ? const ['Companion', 'Place', 'Vibe', 'Length', 'Listeners']
              : const [
                  'Buddy',
                  'Place',
                  'Kind of story',
                  'Length',
                  "Who's listening"
                ],
        );
        final step = bedtimeStepToChange(what);
        if (step == null) {
          _advance(BedtimeStep.companion);
        } else {
          _changingOnly = step;
          _advance(step);
        }
        break;

      case BedtimeStep.generating:
        final genPrompt = _isMature
            ? "Writing your story now. Give it a moment..."
            : "Making your story now. Close your eyes and imagine...";
        await _speak(genPrompt);
        await _generateAndReadStory();
        break;

      case BedtimeStep.reading:
        break;

      case BedtimeStep.done:
        await _speak(bedtimeDonePrompt(
          childName: widget.childName,
          isMature: _isMature,
          newBuddyName: _arrivedCompanionName,
        ));
        _settleForTheNight();
        break;
    }
  }

  /// Counts tonight's story toward unlocks and remembers the name of a
  /// magic companion it unlocked, so the goodnight line can mention it.
  Future<void> _countStory() async {
    final id =
        await CompanionUnlockService.countStoryAndFindArrival(_effectiveAge);
    if (id == null) return;
    _arrivedCompanionName = companionForId(_ageBand, id)?.name;
  }

  /// Normalises a hand-off seed: blank/whitespace counts as "not provided".
  static String? _seed(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// MT-361(e): true when [step] asks for something we were already handed by
  /// the visual wizard, so it can be skipped instead of re-asked by voice.
  /// Only ever true for the five Q&A steps — greeting, confirm and everything
  /// downstream of it always run.
  bool _isAnswered(BedtimeStep step) {
    switch (step) {
      case BedtimeStep.heroName:
        return _seed(widget.seedHeroName) != null;
      case BedtimeStep.companion:
        return _seed(widget.seedCompanion) != null;
      case BedtimeStep.setting:
        return _seed(widget.seedSetting) != null;
      case BedtimeStep.feeling:
        return _seed(widget.seedFeeling) != null;
      case BedtimeStep.duration:
        final seeded = widget.seedDurationMinutes;
        return seeded != null && seeded > 0;
      default:
        return false;
    }
  }

  void _advance(BedtimeStep next) {
    if (!mounted) return;
    var target = next;
    // MT-433: a single-question change. Leaving the read-back for the chosen
    // question runs that question even if the visual wizard seeded it (the
    // child just asked to change it); leaving the chosen question returns
    // to the read-back instead of walking on through the rest.
    if (_changingOnly != null) {
      if (_step == BedtimeStep.confirm) {
        setState(() => _step = target);
        _runStep();
        return;
      }
      _changingOnly = null;
      target = bedtimeStepAfterSingleChange(target);
    }
    // Walk past any step the visual wizard already answered for us. Loop
    // rather than single-step: a fully-seeded hand-off skips five in a row
    // and should land on the confirm recap, not on the second seeded step.
    while (_isAnswered(target)) {
      if (target == BedtimeStep.companion && _isSprout) {
        // Mirror the side effects the spoken companion case applies for
        // Sprout. Duration 0 is load-bearing: an explicit duration OVERRIDES
        // the backend's band word caps, so leaving a seeded 15 here would
        // hand a 3-5yo a full-length story.
        _feelingChoice = 'calming';
        _storyDurationMinutes = 0;
      }
      final after = bedtimeStepAfterSkipping(
        target,
        isSprout: _isSprout,
        continueSaga: _continueSaga,
      );
      if (after == target) break; // defensive: never spin
      target = after;
    }
    setState(() => _step = target);
    _runStep();
  }

  Future<void> _speakAndAdvance(String text, BedtimeStep next) async {
    await _speak(text);
    _advance(next);
  }

  Future<void> _speak(String text) async {
    if (!mounted) return;
    setState(() {
      _isSpeaking = true;
      _statusText = text;
    });
    await AppTtsService.instance.speak(text, awaitCompletion: true);
    if (mounted) setState(() => _isSpeaking = false);
  }

  /// One guided wind-down breath, spoken as the story begins — the
  /// transition beat between wizard-question energy and listening
  /// stillness. Voice-led with wall-clock breath timing (real pauses, not
  /// TTS ellipses) while the ambient orb slows to breath tempo. Any TTS
  /// failure falls through to the story; a fired sleep timer skips it.
  Future<void> _windDownBreath() async {
    if (_timerExpired || !mounted) return;
    _orbController.duration = const Duration(seconds: 5);
    _orbController.repeat(reverse: true);
    try {
      await _speak(_isMature
          ? 'Almost ready. One slow breath first. In through your nose…'
          : 'Your story is almost here. First, one big sleepy breath. '
              'Breathe in… slow…');
      await Future.delayed(const Duration(seconds: 4));
      if (_timerExpired || !mounted) return;
      await _speak(
          _isMature ? '…and slowly out.' : '…and let it out… slow and soft…');
      await Future.delayed(const Duration(seconds: 6));
    } catch (_) {
      // Never let the breath block the story.
    } finally {
      if (mounted) {
        _orbController.duration = const Duration(seconds: 3);
        _orbController.repeat(reverse: true);
      }
    }
  }

  Future<String> _askQuestion(String question,
      {List<String> options = const []}) async {
    // Questions need eyes on the screen: chips are the whole interface when
    // there's no mic, and even voice-first kids glance at them.
    _undimTimer?.cancel();
    _setDimmed(false);
    if (mounted && options.isNotEmpty) {
      setState(() => _choiceOptions = options);
    }
    // Accept taps from the moment the chips are on screen, not only once the
    // question has finished narrating — young children tap immediately, and
    // a tap during narration used to be echoed and then thrown away.
    _tapGate.reset();
    _tapGate.arm();
    await _speak(question);

    String answer = '';
    if (_speechAvailable) {
      answer = await _listenOrTap();
      if (answer.isEmpty) {
        // One gentle retry before improvising — kids often need a beat.
        await _speak("I didn't catch that. One more time?");
        answer = await _listenOrTap();
      }
    } else if (options.isNotEmpty) {
      // No mic — the chips are the whole interface for this question.
      answer = await _waitForTap(const Duration(seconds: 45));
    }

    if (answer.isEmpty) {
      await _speak(
          _isYoung ? "I'll surprise you!" : "I'll pick something good.");
    }
    if (mounted) setState(() => _choiceOptions = []);
    _tapGate.reset();
    return answer;
  }

  /// Races speech recognition against a chip tap; first answer wins. A tap
  /// that already landed during narration wins outright — the mic never opens.
  Future<String> _listenOrTap() async {
    if (_tapGate.hasAnswer) return _tapGate.answer;
    final answer = await Future.any([_listen(), _tapGate.answer]);
    // If the tap won, _listen is still running — stop it so its onResult
    // can't overwrite the chosen answer's status text. If the mic timed out
    // instead, the gate stays open so a tap during the retry prompt counts.
    await _speech.stop();
    if (mounted) setState(() => _isListening = false);
    return answer;
  }

  Future<String> _waitForTap(Duration timeout) =>
      _tapGate.answer.timeout(timeout, onTimeout: () => '');

  void _onChipTap(String option) {
    // Only echo a tap that is actually being honoured. Echoing one that was
    // about to be dropped was the visible half of MT-430.
    if (!_tapGate.offer(option)) return;
    if (mounted) setState(() => _statusText = '"$option"');
  }

  Future<String> _listen() async {
    if (!mounted) return '';
    final completer = Completer<String>();
    setState(() => _isListening = true);

    await _speech.listen(
      onResult: (result) {
        if (!mounted) return;
        setState(() => _statusText = '"${result.recognizedWords}"');
        if (result.finalResult && !completer.isCompleted) {
          completer.complete(result.recognizedWords);
        }
      },
      listenOptions: SpeechListenOptions(
        listenFor: const Duration(seconds: 10),
        pauseFor: const Duration(seconds: 3),
      ),
    );

    final answer = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => '',
    );

    await _speech.stop();
    if (mounted) setState(() => _isListening = false);
    return answer;
  }

  List<String> _companionOptions() {
    switch (_ageBand) {
      case AgeBand.sprout:
        return const ['Fluffy Dragon', 'Magic Bunny', 'Moon Owl', 'Star Fox'];
      case AgeBand.explorer:
        // MT-434(b): 6-8 had the toddler list. Their own set, all of which
        // carry catalogue detail (see bedtimeCompanionCatalogueId).
        return const ['Moon Owl', 'Star Fox', 'Shining Puppy', 'Robin'];
      case AgeBand.adventurer:
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return const [
          'Thunder Wolf',
          'Shadow Panther',
          'Crystal Phoenix',
          'Robin'
        ];
    }
  }

  List<String> _settingOptions() {
    switch (_ageBand) {
      case AgeBand.sprout:
      case AgeBand.explorer:
        return const [
          'Rainbow World',
          'Magical Forest',
          'Cave Full of Crystals'
        ];
      case AgeBand.adventurer:
        return const [
          'Ruined Citadel',
          'Tidal Shrine',
          'Orbital Station',
          'Deep Archive'
        ];
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return const [
          'Deep Archive',
          'Tidal Shrine',
          'Orbital Station',
          'Quiet City Roof'
        ];
    }
  }

  String _companionPrompt() {
    switch (_ageBand) {
      case AgeBand.sprout:
        return "Who's coming with $_heroName? Fluffy Dragon, Magic Bunny, Moon Owl, Star Fox, or someone else?";
      case AgeBand.explorer:
        return "Who's coming with $_heroName? Moon Owl, Star Fox, Shining Puppy, Robin, or someone else?";
      case AgeBand.adventurer:
        return "Who's joining $_heroName? Thunder Wolf, Shadow Panther, Crystal Phoenix, Robin, or someone else?";
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return "Who's with $_heroName tonight? Thunder Wolf, Shadow Panther, Crystal Phoenix, Robin, or someone you invent?";
    }
  }

  String _fuzzyMatchCompanion(String input) {
    final lower = input.toLowerCase();
    final companions = switch (_ageBand) {
      AgeBand.sprout || AgeBand.explorer => {
          'dragon': 'Fluffy Dragon',
          'fluffy': 'Fluffy Dragon',
          'bunny': 'Magic Bunny',
          'rabbit': 'Magic Bunny',
          'owl': 'Moon Owl',
          'moon': 'Moon Owl',
          'fox': 'Star Fox',
          'star': 'Star Fox',
          'puppy': 'Shining Puppy',
          'dog': 'Shining Puppy',
          'fairy': 'Tiny Fairy',
          'robin': 'Robin',
        },
      AgeBand.adventurer ||
      AgeBand.creator ||
      AgeBand.adolescent ||
      AgeBand.adult =>
        {
          'wolf': 'Thunder Wolf',
          'thunder': 'Thunder Wolf',
          'panther': 'Shadow Panther',
          'shadow': 'Shadow Panther',
          'phoenix': 'Crystal Phoenix',
          'crystal': 'Crystal Phoenix',
          'robin': 'Robin',
          'hawk': 'Thunder Wolf',
          'lynx': 'Shadow Panther',
          'golem': 'Crystal Phoenix',
          'sprite': 'Robin',
        },
    };
    for (final entry in companions.entries) {
      if (lower.contains(entry.key)) return entry.value;
    }
    for (final entry in companions.entries) {
      if (entry.key.startsWith(lower.trim()) ||
          lower.contains(
              entry.key.substring(0, (entry.key.length * 0.6).ceil()))) {
        return entry.value;
      }
    }
    return input.isNotEmpty ? input : _defaultCompanion();
  }

  String _defaultCompanion() {
    switch (_ageBand) {
      case AgeBand.sprout:
        return 'Fluffy Dragon';
      case AgeBand.explorer:
        return 'Star Fox';
      case AgeBand.adventurer:
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return 'Thunder Wolf';
    }
  }

  String _settingPrompt() {
    switch (_ageBand) {
      case AgeBand.sprout:
      case AgeBand.explorer:
        return 'Where should the story go? A rainbow world, a magical forest, a cave full of crystals, or somewhere you make up?';
      case AgeBand.adventurer:
        return 'Where should the story go? A ruined citadel, a tidal shrine, an orbital station, a deep archive, or somewhere you invent?';
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return 'Where should the story unfold? A deep archive, a tidal shrine, an orbital station, a quiet city roof, or somewhere entirely your own?';
    }
  }

  String _fuzzyMatchScenario(String input) {
    final lower = input.toLowerCase();
    if (_isYoung) {
      if (lower.contains('rainbow')) {
        return 'Rainbow World';
      }
      if (lower.contains('crystal') || lower.contains('cave')) {
        return 'Cave Full of Crystals';
      }
      if (lower.contains('dragon')) {
        return 'Friendly Dragons';
      }
      if (lower.contains('brave') || lower.contains('hero')) {
        return 'Making a New Friend';
      }
      if (lower.contains('feel') || lower.contains('emotion')) {
        return _ageBand == AgeBand.sprout ? 'Big Feelings' : 'Life Quest';
      }
      if (lower.contains('forest') || lower.contains('magic')) {
        return 'Magical Forest';
      }
      return input.isNotEmpty ? input : _defaultSetting();
    }
    if (lower.contains('archive') || lower.contains('library')) {
      return 'Deep Archive';
    }
    if (lower.contains('tidal') ||
        lower.contains('shrine') ||
        lower.contains('ocean')) {
      return 'Tidal Shrine';
    }
    if (lower.contains('orbit') ||
        lower.contains('station') ||
        lower.contains('space')) {
      return 'Orbital Station';
    }
    if (lower.contains('citadel') || lower.contains('ruin')) {
      return 'Ruined Citadel';
    }
    if (lower.contains('roof') || lower.contains('city')) {
      return 'Quiet City Roof';
    }
    return input.isNotEmpty ? input : _defaultSetting();
  }

  String _defaultSetting() {
    switch (_ageBand) {
      case AgeBand.sprout:
      case AgeBand.explorer:
        return 'Magical Forest';
      case AgeBand.adventurer:
        return 'Ruined Citadel';
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return 'Deep Archive';
    }
  }

  String _matchStoryMood(String input) {
    final lower = input.toLowerCase();
    if (lower.contains('brave') || lower.contains('adventure')) return 'brave';
    if (lower.contains('funny') || lower.contains('silly')) return 'funny';
    if (lower.contains('friend')) return 'friendship';
    if (lower.contains('calm') ||
        lower.contains('relax') ||
        lower.contains('sleep')) {
      return 'calming';
    }
    return 'calming';
  }

  bool _isAffirmative(String input) {
    final lower = input.toLowerCase();
    return lower.contains('yes') ||
        lower.contains('yeah') ||
        lower.contains('ok') ||
        lower.contains('sure') ||
        lower.contains('ready') ||
        lower.isEmpty;
  }

  List<String> _parseListenerNames(String input) {
    final lower = input.toLowerCase().trim();
    if (lower.isEmpty ||
        lower.contains('just me') ||
        lower.contains('nobody') ||
        lower.contains('no one') ||
        lower.contains('only me')) {
      return [];
    }
    final parts = input
        .replaceAll(' and ', ',')
        .replaceAll(' with ', ',')
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s.length >= 2)
        .map((s) => s[0].toUpperCase() + s.substring(1))
        .toList();
    return parts.take(5).toList();
  }

  int _parseAge(String input) {
    final wordToNum = {
      'two': 2,
      'three': 3,
      'four': 4,
      'five': 5,
      'six': 6,
      'seven': 7,
      'eight': 8,
      'nine': 9,
      'ten': 10,
      'eleven': 11,
      'twelve': 12,
      'thirteen': 13,
      'fourteen': 14,
      'fifteen': 15,
      'sixteen': 16,
      'seventeen': 17,
      'eighteen': 18,
    };
    final lower = input.toLowerCase();
    for (final entry in wordToNum.entries) {
      if (lower.contains(entry.key)) return entry.value;
    }
    final digits = RegExp(r'\d+').firstMatch(input);
    if (digits != null) {
      final n = int.tryParse(digits.group(0)!);
      if (n != null && n >= 2 && n <= 18) return n;
    }
    return 0;
  }

  int _matchDurationMinutes(String input) {
    final lower = input.toLowerCase();
    if (lower.contains('20') || lower.contains('twenty')) return 20;
    if (lower.contains('10') || lower.contains('ten')) return 10;
    if (lower.contains('15') || lower.contains('fifteen')) return 15;
    return 15;
  }

  Future<void> _generateAndReadStory() async {
    _wizardData.characterName = _heroName ?? widget.childName;
    _wizardData.characterAge = _effectiveAge;
    final companionName = _companionChoice ?? _defaultCompanion();
    _wizardData.companionNames = [companionName];
    // MT-434(c): keep the child's chosen name on the wire while attaching
    // the catalogue companion's description and signature power. Without
    // this the mapper renamed "Moon Owl" to "a wise owl" in the story, and
    // sent picks with no catalogue match as a bare name.
    final catalogueId = bedtimeCompanionCatalogueId(companionName);
    if (catalogueId != null) {
      _wizardData.selectedCompanions = [catalogueId];
      _wizardData.companionCustomNames[catalogueId] = companionName;
    }
    _wizardData.customElements = '$_feelingChoice story about $_settingChoice';
    _wizardData.storyLength = 'standard';

    final requestData = WizardDataMapper.mapToStoryRequest(_wizardData);
    final additionalChars =
        _listenerNames.map((n) => <String, dynamic>{'name': n}).toList();

    try {
      // Saga continuations always run as a single narrated Issue — the
      // interactive endpoints have no saga support.
      if (widget.isInteractive && !_continueSaga) {
        await _runInteractiveStoryLoop(requestData);
      } else {
        await _runRegularStory(requestData, additionalChars);
      }
    } on StoryGenerationCancelled {
      // PERF-01 cancellation polish: the user abandoned the wizard mid-
      // generation (dispose fired cancelTask). Not an error — don't speak the
      // failure line. Just leave quietly; dispose() handles teardown.
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      await _speak(_isMature
          ? "Something went wrong generating the story. Try again in a moment."
          : "Oh no, something went wrong making the story. Let's try again tomorrow. Goodnight!");
      if (mounted) Navigator.of(context).pop();
    } finally {
      // PERF-01/PERF-04: clear the task id once generation has ended, whether
      // it succeeded, threw, or was cancelled. Without this, a throw on the
      // generation path would leave _activeTaskId set, so a later dispose()
      // would fire a pointless cancel against an already-terminal task.
      // Nulls the id in the success path and never re-fires after failure
      // (same pattern the old quick-story screen used). The success path in
      // _runRegularStory already nulls it before reading; this is the safety
      // net for the error/cancel paths.
      _activeTaskId = null;
    }
  }

  Future<void> _runRegularStory(
    Map<String, dynamic> requestData,
    List<Map<String, dynamic>> additionalChars,
  ) async {
    // Saga continuation: run the superhero path (the only one that consumes
    // prior_saga and emits saga_state) with the saved hero's identity; the
    // backend layers its calming bedtime overlay on top.
    final continuing = _continueSaga && _saga != null;
    final profile = _heroProfile;
    // MT-434(e): a long story can take a couple of minutes on a dim screen
    // with nothing said after the opening line. One spoken reassurance
    // partway through; cancelled the moment the story arrives.
    final reassurance = Timer(const Duration(seconds: 45), () {
      if (!mounted || _timerExpired) return;
      unawaited(_speak(_isMature
          ? 'Still writing. Nearly there.'
          : 'Still making your story. Almost there…'));
    });
    final result = await ApiServiceManager.generateStory(
        characterName: requestData['character'] ?? 'Hero',
        age: requestData['age'] ?? 5,
        theme:
            continuing ? 'superhero' : (_settingChoice ?? 'Magical Adventure'),
        characterId: requestData['character_id']?.toString(),
        companion: requestData['companion'] ?? '',
        characterDetails: requestData['characterDetails'],
        currentFeeling: null,
        additionalCharacters: additionalChars.isEmpty
            ? null
            : additionalChars.map((m) => m['name'] as String).toList(),
        includeIllustrations: false,
        rhymeTimeMode: false,
        learningToReadMode: false,
        companionPets: requestData['companion_pets'],
        companionCharacters: requestData['companion_characters'],
        storyLength: requestData['storyLength'] ?? 'standard',
        customElements: requestData['customElements'] ?? '',
        bedtimeMode: true,
        bedtimeMood: _feelingChoice ?? 'calming',
        bedtimeDurationMinutes: _storyDurationMinutes,
        subscriptionTier: 'free',
        heroCostumeColor: continuing ? profile?.costumeColor : null,
        heroCapeStyle: continuing ? profile?.capeStyle : null,
        heroEmblem: continuing ? profile?.emblem : null,
        heroPower: continuing ? profile?.power : null,
        heroAlias: continuing ? profile?.heroName : null,
        recentVillains: continuing ? profile?.recentVillains : null,
        recentProblems: continuing ? profile?.recentProblems : null,
        priorSaga: continuing ? _saga!.toPriorSaga() : null,
        // PERF-04: capture the task id so dispose() can cancel if abandoned.
        onTaskId: (id) => _activeTaskId = id,
        onProgress: (status) {
          if (mounted) setState(() => _statusText = status);
        });
    reassurance.cancel();
    // PERF-04: story text is in hand — nothing left to cancel.
    _activeTaskId = null;
    // A new bedtime story counts toward unlocks. A replayed one never
    // reaches this function.
    unawaited(_countStory());

    // MT-361(b): save so "Play last night's story again" can replay this one
    // next time with zero generation cost. Best-effort and fire-and-forget —
    // a failed save must never delay tonight's story. Interactive stories
    // aren't saved here (see _runInteractiveStoryLoop) since a pick-a-path
    // transcript isn't a simple story to replay verbatim.
    unawaited(BedtimeReplayService.save(
      characterId: _characterId,
      title: result.title ?? '',
      storyText: result.storyText,
    ));

    // Fold the completed Issue back into the saga so the next bedtime (or the
    // visual superhero flow) picks up where tonight left off. Non-fatal — the
    // story still reads if persistence fails.
    if (continuing) {
      final rawSaga = result.superheroMeta?['saga_state'];
      if (rawSaga is Map) {
        try {
          await ref.read(heroSagaControllerProvider.notifier).recordIssue(
                _characterId,
                Map<String, dynamic>.from(rawSaga),
                heroCode: _saga?.heroCode,
                title: result.title,
              );
        } catch (_) {}
      }
    }

    setState(() => _step = BedtimeStep.reading);
    _setDimmed(true);

    // Wind-down beat: one guided breath between "it's ready" and the first
    // line, so the story starts on a settled exhale.
    await _windDownBreath();

    await _readStoryAloud(result.storyText);

    if (!_timerExpired) _advance(BedtimeStep.done);
  }

  /// Reads [storyText] aloud paragraph-by-paragraph. Shared by the normal
  /// generate-then-read path ([_runRegularStory]) and the zero-generation
  /// replay path ([_replaySavedStory]).
  ///
  /// MT-361(c): slows down for the Sprout band (2-5) — 0.65 mirrors the
  /// Sprout-specific rate already used elsewhere for full narration (see
  /// _sproutStoryRateScale). Every other band keeps the service default.
  Future<void> _readStoryAloud(String storyText) async {
    final paragraphs = storyText.split(RegExp(r'\n\n+'));
    for (final paragraph in paragraphs) {
      if (_timerExpired) return;
      if (paragraph.trim().isEmpty) continue;
      if (!mounted) return;
      setState(() => _statusText = '...');
      try {
        await AppTtsService.instance.speak(
          paragraph.trim(),
          awaitCompletion: true,
          rateScale: _isSprout ? _sproutStoryRateScale : 0.85,
        );
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 800));
    }
  }

  /// Map the spoken duration choice onto the interactive endpoint's
  /// short/medium/long contract so "a ten minute story" actually means
  /// something in pick-a-path mode too. Sprout's unsent duration (0) lands
  /// on 'short' — right for ages 3-5.
  String _interactiveLength() {
    if (_storyDurationMinutes <= 10) return 'short';
    if (_storyDurationMinutes >= 20) return 'long';
    return 'medium';
  }

  Future<void> _runInteractiveStoryLoop(
      Map<String, dynamic> requestData) async {
    setState(() => _step = BedtimeStep.reading);

    // Wind-down beat before the first segment request — for pick-a-path the
    // breath doubles as cover for the opening generation wait.
    await _windDownBreath();

    final characterName = requestData['character'] ?? 'Hero';
    final theme = _settingChoice ?? 'Magical Adventure';

    // The magical companion AND any listening siblings/friends ride the
    // `companions` payload, so the prompt's Companion Contract weaves them
    // all into the segments. (Listeners were previously collected but
    // silently dropped on this path.)
    final companions = <Map<String, dynamic>>[
      {'name': _companionChoice ?? _defaultCompanion()},
      for (final n in _listenerNames) {'name': n},
    ];

    const service = InteractiveStoryService();
    final userId = await UserIdentityService.getOrCreateUserId();

    int turnCount = 0;
    const maxTurns = 5;

    try {
      final start = await service.startInteractiveStory(
        userId: userId,
        // Voice-mode heroes aren't backend Character rows; an empty id skips
        // the ownership lookup and the story is keyed to the account.
        characterId: '',
        theme: theme,
        tone: 'cozy-adventure',
        length: _interactiveLength(),
        age: _effectiveAge,
        characterName: characterName,
        companions: companions,
        includeImages: false, // audio-only: never renders image_url
      );

      unawaited(_countStory());

      final storyId = start.storyId;
      var segment = start.segment;
      var isCompleted = start.isCompleted;

      while (!_timerExpired) {
        final text = segment.content.trim();
        if (text.isNotEmpty) {
          _setDimmed(true);
          if (!mounted) return;
          setState(() => _statusText = '...');
          try {
            // MT-361(c): same Sprout-band slowdown as _readStoryAloud — this
            // segment text is also story-body narration, just delivered a
            // chunk at a time instead of all at once.
            await AppTtsService.instance.speak(
              text,
              awaitCompletion: true,
              rateScale: _isSprout ? _sproutStoryRateScale : 0.85,
            );
          } catch (_) {}
        }

        if (isCompleted || turnCount >= maxTurns - 1 || _timerExpired) break;

        final choices = segment.choices;
        String question = "What do you want to do next?";
        if (choices.length >= 2) {
          question =
              "Do you want to ${choices[0].text}, or ${choices[1].text}? Or something else?";
        } else if (choices.length == 1) {
          question = "Do you want to ${choices[0].text}? Or something else?";
        }

        final answer = await _askQuestion(question,
            options: [for (final c in choices) c.text]);
        if (_timerExpired) break;

        // Match the answer back to a listed choice (a chip tap echoes the
        // choice text verbatim; voice gets a contains-match in either
        // direction). Anything else goes down the backend's free-text lane
        // (choice_id 'custom'), which also runs its crisis screening.
        final lower = answer.toLowerCase().trim();
        StoryChoiceData? picked;
        if (lower.isNotEmpty) {
          for (final c in choices) {
            final choiceText = c.text.toLowerCase().trim();
            if (lower == choiceText ||
                choiceText.contains(lower) ||
                lower.contains(choiceText)) {
              picked = c;
              break;
            }
          }
        } else if (choices.isNotEmpty) {
          // Silence counts as "the first one" — keep the story moving.
          picked = choices.first;
        }

        if (!mounted) return;
        setState(() => _statusText = 'Generating next part...');
        final next = await service.continueInteractiveStory(
          storyId: storyId,
          choiceId: picked?.id ?? 'custom',
          customText: picked == null
              ? (answer.length > 200 ? answer.substring(0, 200) : answer)
              : null,
          includeImages: false,
        );
        segment = next.segment;
        isCompleted = next.isCompleted;
        turnCount++;
      }
    } on CrisisDisclosureException catch (e) {
      await _handleCrisisDisclosure(e.message);
      return;
    }

    if (!_timerExpired) _advance(BedtimeStep.done);
  }

  /// The backend detected a self-harm disclosure in the child's free-text
  /// answer (audit #5) and returned resources instead of a story segment.
  /// Audio mode's version of pick_a_path_adventure_screen's handler: wake
  /// the screen, say the gentle message out loud, and put the crisis panel
  /// up for a grown-up. The story does not continue.
  Future<void> _handleCrisisDisclosure(String? message) async {
    _undimTimer?.cancel();
    _setDimmed(false);
    await _speak(message ??
        "Thank you for telling me — that sounds really big. "
            "Let's show a grown-up some people who can help, okay?");
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: SingleChildScrollView(child: CrisisResourcesPanel()),
        ),
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0B2E), // Deep night sky
      body: SafeArea(
        child: GestureDetector(
          // Full-surface taps: exit once the story is over; wake a dimmed
          // screen briefly (to find Exit) while it's still going.
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_step == BedtimeStep.done) {
              if (mounted) Navigator.of(context).pop();
              return;
            }
            if (_dimmed) _wakeScreenBriefly();
          },
          child: AnimatedOpacity(
            // Slow fade to near-black once narration starts — the phone can
            // lie face-up without lighting the room. Never fully invisible so
            // a glance still finds the orb.
            opacity: _dimmed ? 0.08 : 1.0,
            duration: const Duration(milliseconds: 2500),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedBuilder(
                    animation: _orbController,
                    builder: (context, child) {
                      final scale = 1.0 + (_orbController.value * 0.3);
                      final opacity = 0.4 + (_orbController.value * 0.6);
                      return Transform.scale(
                        scale: scale,
                        child: Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                _isListening
                                    ? Colors.purple.withValues(alpha: opacity)
                                    : _isSpeaking
                                        ? Colors.amber
                                            .withValues(alpha: opacity)
                                        : Colors.indigo
                                            .withValues(alpha: opacity * 0.5),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          child: Icon(
                            _isListening
                                ? Icons.mic
                                : _isSpeaking
                                    ? Icons.auto_stories
                                    : Icons.star,
                            color: Colors.white.withValues(alpha: 0.8),
                            size: 48,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 40),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: Text(
                      _statusText,
                      style: TextStyle(
                        color: AppColors.lilacOnDark.withValues(alpha: 0.65),
                        fontSize: 14,
                        fontStyle: FontStyle.italic,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // Tap-to-choose chips: shown for every choice question so
                  // the flow works without a mic. Kept dim — the screen should
                  // stay ignorable.
                  if (_choiceOptions.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: _choiceOptions
                          .map(
                            // MT-434(d): the chip alone is announced as a
                            // checkbox; it is a one-shot answer, so expose
                            // it as a button.
                            (option) => Semantics(
                              button: true,
                              label: option,
                              onTap: () => _onChipTap(option),
                              child: ExcludeSemantics(
                                child: ActionChip(
                                  label: Text(option),
                                  onPressed: () => _onChipTap(option),
                                  labelStyle: const TextStyle(
                                    color: Color(0xFFE6E1FF),
                                  ),
                                  backgroundColor: const Color(0xFF2A2450),
                                  side: const BorderSide(
                                    color: Color(0xFF7C6FD9),
                                    width: 1,
                                  ),
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 60),
                  TextButton(
                    onPressed: () {
                      if (mounted) Navigator.of(context).pop();
                    },
                    child: Text(
                      'Exit Bedtime Mode',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
