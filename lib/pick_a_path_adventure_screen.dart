import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'models.dart';
import 'services/app_tts_service.dart';
import 'services/api_service_manager.dart';
import 'story_result_screen.dart';
import 'services/interactive_story_analytics.dart';
import 'services/interactive_story_service.dart';
import 'services/chronicle_service.dart';
import 'services/isar_service.dart';
import 'services/logger_service.dart';
import 'services/offline_story_service.dart';
import 'services/reading_progress_service.dart';
import 'services/companion_unlock_service.dart';
import 'theme/age_band_theme.dart';
import 'package:story_weaver_app/widgets/app_button.dart';
import 'widgets/app_card.dart';
import 'widgets/companion_arrival_card.dart';
import 'widgets/error_message.dart';
import 'widgets/hero_creator/companion_widgets.dart' show CompanionData;
import 'widgets/magical_loading_view.dart';
import 'widgets/pick_a_path_app_bar.dart';
import 'widgets/storybook_progress_indicator.dart';
import 'widgets/voice_mic_button.dart';
import 'widgets/crisis_resources_panel.dart';
import 'utils/choice_question.dart';
import 'utils/input_sanitizer.dart';
import 'theme/app_theme.dart';

/// One save of a Pick a Path story: where the reader is and everything read
/// so far.
class AdventureProgress {
  const AdventureProgress({
    required this.storyId,
    required this.title,
    required this.theme,
    required this.tone,
    required this.length,
    required this.segmentNumber,
    required this.isCompleted,
    required this.createdAt,
    required this.storyText,
    required this.inventory,
    required this.state,
    required this.characters,
  });

  final String storyId;
  final String title;
  final String theme;
  final String tone;
  final String length;
  final int segmentNumber;
  final bool isCompleted;
  final DateTime createdAt;
  final String storyText;
  final List<InventoryItemData> inventory;
  final StoryStateData? state;
  final List<Character> characters;
}

/// Pick-A-Path Adventures: Interactive stories with inventory, state tracking, and age-calibrated content
class PickAPathAdventureScreen extends StatefulWidget {
  const PickAPathAdventureScreen({
    super.key,
    required this.userId,
    required this.character,
    required this.theme,
    this.tone = 'whimsical',
    this.length = 'medium',
    this.interests,
    this.mustInclude,
    this.avoid,
    this.existingStoryId, // For resuming stories
    this.lifeChallenge,
    this.personalitySliders,
    this.chronicleId, // Living Story Chronicle ID (null = normal story)
    this.bigFeelingsContext,
    this.companions,
    this.scenarioId,
    this.sceneResidents,
    this.worldBible,
    this.conflictHook,
    this.sensoryPalette,
    this.saveProgress,
    this.finishedStoryReader,
  });

  final String userId;
  final Character character;
  final String theme;
  final String tone;
  final String length;
  final List<String>? interests;
  final List<String>? mustInclude;
  final List<String>? avoid;
  final String? existingStoryId;
  final String? lifeChallenge;
  final Map<String, int>? personalitySliders;
  final String? chronicleId;
  final Map<String, dynamic>? bigFeelingsContext;

  /// Companion list built from WizardData — passed directly to backend so
  /// companions appear in the story even for wizard-created temp characters.
  final List<Map<String, dynamic>>? companions;

  /// The picked scene's id and who lives there ({name, what, personality}).
  /// The backend introduces them as locals — never as companions — and
  /// recognises a return visit to the same scene.
  final String? scenarioId;
  final List<Map<String, String>>? sceneResidents;

  /// MT-465: the picked scene's world bible, plot driver and atmosphere,
  /// sent to the backend as `worldBible` / `conflictHook` / `sensoryPalette`.
  final String? worldBible;
  final String? conflictHook;
  final String? sensoryPalette;

  /// Where each page's save goes. Defaults to the library on this device;
  /// tests pass their own.
  final Future<void> Function(AdventureProgress progress)? saveProgress;

  /// What a reopened story that turns out to be finished is read in.
  /// Defaults to the story reader; tests pass their own.
  final Widget Function(String title, String storyText)? finishedStoryReader;

  @override
  State<PickAPathAdventureScreen> createState() =>
      _PickAPathAdventureScreenState();
}

class _PickAPathAdventureScreenState extends State<PickAPathAdventureScreen> {
  final ScrollController _scrollController = ScrollController();
  final InteractiveStoryService _storyService = const InteractiveStoryService();

  String? _storyId;
  String? _storyTitle;
  StorySegmentData? _currentSegment;
  List<InventoryItemData> _inventory = [];
  StoryStateData? _state;
  bool _isCompleted = false;
  // Id of a magic companion this story unlocked; shown on the ending page.
  String? _arrivedCompanionId;

  bool _isLoading = true;
  bool _isContinuing = false;
  bool _isSaving = false;
  bool _storySaved = false;
  int _segmentsThisSession = 0;
  bool _sessionLimitReached = false;
  bool _ttsEnabled = false;
  bool _inventoryExpanded = false;
  bool _stateExpanded = false;

  String? _errorMessage;
  Future<void> Function()? _retryAction;

  // Async segment illustration: the backend returns text immediately and
  // generates the image in the background; the screen polls for it so the
  // child reads without waiting on any image work. The generation counter
  // invalidates stale polls when the reader advances to a new segment.
  int _illustrationPollGeneration = 0;
  bool _illustrationPending = false;

  // Accumulated text for the current chapter (used for Chronicle summarization)
  final StringBuffer _chapterTextBuffer = StringBuffer();

  // The story as this reader travelled it, one entry per page, without
  // the choice markers. This is what the library keeps.
  final List<String> _pathText = [];

  void _rememberSegment() {
    final content = _currentSegment?.content.trim() ?? '';
    if (content.isNotEmpty) _pathText.add(content);
  }

  // Stable creation timestamp for the persisted in-progress record, so repeated
  // saves of the same adventure don't churn its createdAt / sort order.
  DateTime _startedAt = DateTime.now();

  // A reopened story keeps the length it was started with, whatever the
  // library record says.
  String? _resumedLength;
  String get _length => _resumedLength ?? widget.length;

  bool get _isChronicleMode => widget.chronicleId != null;

  // Guards against double chapter summarization. Both the completion paths and
  // the session-break button call _triggerChapterSummarization; without this
  // flag a completed story closed via the break button would summarize twice
  // (double chapterCount increment + duplicate API call).
  bool _summarized = false;

  // "Something Else" free-text choice state
  bool _showCustomInput = false;
  bool _showingSessionBreak = false;
  final TextEditingController _customChoiceController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // TTS enabled for all bands — young kids hear choices read aloud,
    // older kids/adults get automatic narration as they advance.
    _initTts();
    if (widget.existingStoryId != null) {
      _resumeStory();
    } else {
      _startNewStory();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _customChoiceController.dispose();
    AppTtsService.instance.stop();
    super.dispose();
  }

  void _initTts() {
    if (mounted) setState(() => _ttsEnabled = true);
  }

  /// Speaks the segment; for young bands also reads choices aloud.
  /// Sprouts on continuation-only segments auto-advance after TTS.
  void _speakSegmentWithChoices() {
    if (!_ttsEnabled) return;
    final segment = _currentSegment;
    if (segment == null) return;
    final clean = segment.content.replaceAll(RegExp(r'\*+'), '').trim();

    final age = widget.character.age;
    final isSprout = age <= 5;
    final isYoung = age <= 8; // sprout + explorer

    if (!isYoung || segment.choices.isEmpty) {
      // For sprouts on continuation segments: auto-advance after narration.
      if (isSprout && segment.isContinuation && !_isCompleted) {
        unawaited(_speakThenAutoAdvance(clean));
      } else if (!isYoung && segment.choices.isNotEmpty && !_isCompleted) {
        // Readers over 8 hear the story, then the choices as one question
        // that ends with the open door — "…or something else?" — matching
        // the "Do something else" field under the buttons. Owner request
        // 2026-09-14 from an adult play-through; the prompt now ends each
        // segment on the moment and leaves this question to the app.
        final question =
            choiceQuestion(segment.choices.map((c) => c.text).toList());
        unawaited(_speakThenSay(clean, question));
      } else {
        unawaited(AppTtsService.instance.speak(clean));
      }
      return;
    }

    // Young bands with choices: read segment then choices.
    final choiceParts = segment.choices
        .asMap()
        .entries
        .map((e) => 'Choice ${e.key + 1}: ${e.value.text}')
        .join('. ');
    unawaited(_speakThenChoices(clean, choiceParts));
  }

  Future<void> _speakThenChoices(String content, String choicesText) async {
    await _speakThenSay(content, 'What will you choose? $choicesText');
  }

  /// Speaks the segment, then one follow-up line once narration has finished.
  Future<void> _speakThenSay(String content, String followUp) async {
    await AppTtsService.instance.speak(content, awaitCompletion: true);
    if (!mounted) return;
    await AppTtsService.instance.speak(followUp);
  }

  /// Sprout-only: speaks content then waits briefly before auto-advancing.
  Future<void> _speakThenAutoAdvance(String content) async {
    await AppTtsService.instance.speak(content, awaitCompletion: true);
    if (!mounted || _isContinuing || _isCompleted) return;
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted || _isContinuing || _isCompleted) return;
    unawaited(_handleContinue());
  }

  int get _targetSegmentCount {
    switch (_length) {
      case 'short':
        return 3;
      case 'long':
        return 10;
      default:
        return 6;
    }
  }

  /// Max segments to show per sitting, based on age. Chronicle mode only.
  /// Outside chronicle mode there is no limit.
  int get _maxSegmentsPerSession {
    if (!_isChronicleMode) return 9999;
    final age = widget.character.age;
    if (age <= 5) return 3; // ~5 minutes
    if (age <= 7) return 5; // ~8 minutes
    if (age <= 10) return 8; // ~15 minutes
    if (age <= 14) return 15; // Adventurer/Creator: ~25-30 minutes
    return 20; // Adolescent/Adult: ~40 minutes
  }

  // Removed _progressText - now using StorybookProgressIndicator widget

  Future<void> _startNewStory() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _retryAction = null;
    });

    try {
      Map<String, dynamic>? chronicleContext;
      if (_isChronicleMode) {
        chronicleContext = await ChronicleService.buildChapterStartPayload(
            widget.chronicleId!);
      }

      final response = await _runWithAuthRetry(() {
        return _storyService.startInteractiveStory(
          userId: widget.userId,
          characterId: widget.character.id,
          theme: widget.theme,
          tone: widget.tone,
          length: widget.length,
          age: widget.character.age,
          characterName: widget.character.name,
          companions: widget.companions,
          interests: widget.interests,
          mustInclude: widget.mustInclude,
          avoid: widget.avoid,
          lifeChallenge: widget.lifeChallenge,
          personalitySliders: widget.personalitySliders,
          chronicleContext: chronicleContext,
          bigFeelingsContext: widget.bigFeelingsContext,
          scenarioId: widget.scenarioId,
          sceneResidents: widget.sceneResidents,
          worldBible: widget.worldBible,
          conflictHook: widget.conflictHook,
          sensoryPalette: widget.sensoryPalette,
        );
      });

      if (!mounted) return;
      setState(() {
        _storyId = response.storyId;
        _storyTitle = response.title;
        _currentSegment = response.segment;
        _inventory = response.inventory;
        _state = response.state;
        _isCompleted = response.isCompleted;
        _isLoading = false;
      });
      _beginIllustrationPolling();
      if (_ttsEnabled && _currentSegment != null) {
        _speakSegmentWithChoices();
      }

      _chapterTextBuffer.write(_currentSegment?.content ?? '');
      _rememberSegment();

      // A Pick a Path story counts toward unlocks like any other story.
      // Counted here, once, when a new story starts; a resumed story does
      // not come through this function. A buddy the story unlocked is
      // announced on the ending page.
      unawaited(CompanionUnlockService.countStoryAndFindArrival(
        widget.character.age,
      ).then((id) {
        if (mounted && id != null) setState(() => _arrivedCompanionId = id);
      }));

      unawaited(
        InteractiveStoryAnalytics.trackStoryStarted(
          characterId: widget.character.id,
          characterName: widget.character.name,
          characterAge: widget.character.age,
          theme: widget.theme,
          hasCompanion: _state?.companionStatus.isNotEmpty ?? false,
        ),
      );

      _scrollToBottom();
      _saveAfterSegment();
    } on InteractiveStoryException catch (e, s) {
      _handleError(_storyTroubleMessage, _startNewStory,
          cause: e, stackTrace: s);
    } on TimeoutException {
      _handleError(
        _isYoung
            ? 'The story is taking a long time. Tap below to try again.'
            : 'This is taking longer than usual. Please try again.',
        _startNewStory,
      );
    } catch (e, s) {
      _handleError(_storyTroubleMessage, _startNewStory,
          cause: e, stackTrace: s);
    }
  }

  Future<void> _resumeStory() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _retryAction = null;
    });

    try {
      // The whole story so far: its title, every page already read, and
      // whether it was in fact finished.
      final full = await _runWithAuthRetry(() {
        return _storyService.getStory(widget.existingStoryId!);
      });
      if (!mounted) return;
      _pathText
        ..clear()
        ..addAll(full.segments
            .map((s) => s.content.trim())
            .where((text) => text.isNotEmpty));
      if (full.title.isNotEmpty) _storyTitle = full.title;
      _startedAt = full.createdAt;
      _resumedLength = full.length;

      if (full.isCompleted && full.segments.isNotEmpty) {
        await _openFinishedStory(full);
        return;
      }

      final response = await _runWithAuthRetry(() {
        return _storyService.resumeStory(widget.existingStoryId!);
      });

      if (!mounted) return;
      setState(() {
        _storyId = response.storyId;
        _currentSegment = response.segment;
        _inventory = response.inventory;
        _state = response.state;
        _isCompleted = response.isCompleted;
        _isLoading = false;
      });
      _beginIllustrationPolling();
      if (_ttsEnabled && _currentSegment != null) {
        _speakSegmentWithChoices();
      }

      _scrollToBottom();
      unawaited(_persistProgress());
    } on InteractiveStoryException catch (e, s) {
      _handleError(_storyTroubleMessage, _resumeStory, cause: e, stackTrace: s);
    } catch (e, s) {
      _handleError(_storyTroubleMessage, _resumeStory, cause: e, stackTrace: s);
    }
  }

  /// A story that was already finished has nothing left to choose, so it
  /// opens in the reader. Its full text is saved first: stories finished
  /// before the library kept Pick a Path text were stored empty.
  Future<void> _openFinishedStory(InteractiveStoryData full) async {
    setState(() {
      _storyId = full.id.isNotEmpty ? full.id : widget.existingStoryId;
      _currentSegment = full.segments.last;
      _inventory = full.inventory;
      _state = full.state;
      _isCompleted = true;
    });
    await _persistProgress();
    if (!mounted) return;
    final title = _storyTitle ?? '${widget.character.name}\'s Adventure';
    final storyText = _pathText.join('\n\n');
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            widget.finishedStoryReader?.call(title, storyText) ??
            StoryResultScreen(
              title: title,
              storyText: storyText,
              characterName: widget.character.name,
              storyId: _storyId,
              characterAge: widget.character.age,
              isInteractive: true,
            ),
      ),
    );
  }

  /// Child-safe copy for the story-server failures a reader can do nothing
  /// about (MT-382e). Every message that reached this screen carried raw
  /// diagnostics — an HTTP status, the server's error text, or, when the body
  /// was not JSON, the entire response body. None of it is actionable and all
  /// of it is alarming to a child, so it is logged rather than rendered.
  String get _storyTroubleMessage => _isYoung
      ? 'The story got tangled up! Tap below and we will try again.'
      : _isMature
          ? 'The story could not be reached just now. Try again in a moment.'
          : 'Something went wrong reaching your story. Let us try again!';

  /// Title for the same panel. `Error` is the wrong register for a bedtime
  /// app; the younger bands get warmth, the mature bands get plain language.
  String get _storyTroubleTitle => _isYoung
      ? 'Oops!'
      : _isMature
          ? 'Story unavailable'
          : 'Something went wrong';

  /// Shows child-safe copy and sends the real cause to the logs (and to Sentry
  /// in release builds). `cause` is never rendered — see [_storyTroubleMessage].
  void _handleError(
    String message,
    Future<void> Function() retry, {
    Object? cause,
    StackTrace? stackTrace,
  }) {
    if (cause != null) {
      LoggerService.error(
        'PickAPath: story request failed (age ${widget.character.age})',
        cause,
        stackTrace,
      );
    }
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _isContinuing = false;
      _errorMessage = message;
      _retryAction = retry;
    });
  }

  bool _isAuthError(InteractiveStoryException error) =>
      error.message.contains('code 401');

  Future<T> _runWithAuthRetry<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on InteractiveStoryException catch (error) {
      if (!_isAuthError(error)) {
        rethrow;
      }
      await ApiServiceManager.resetAndReauthenticate();
      return action();
    }
  }

  /// Starts (or restarts) polling for the current segment's async-generated
  /// illustration. The segment text is already on screen; when the image
  /// arrives it slots in above the text. No-op when the segment already has
  /// an image or will never get one (no image_description).
  void _beginIllustrationPolling() {
    final generation = ++_illustrationPollGeneration; // invalidate stale polls
    final segment = _currentSegment;
    final storyId = _storyId;
    if (segment == null || storyId == null) return;
    if (segment.imageUrl != null || segment.imageDescription == null) {
      if (_illustrationPending) {
        setState(() => _illustrationPending = false);
      }
      return;
    }
    setState(() => _illustrationPending = true);
    unawaited(_pollSegmentIllustration(storyId, segment.id, generation));
  }

  Future<void> _pollSegmentIllustration(
      String storyId, String segmentId, int generation) async {
    // ~30s total: the backend's Flux call usually completes in a few seconds.
    for (var attempt = 0; attempt < 12; attempt++) {
      await Future.delayed(Duration(milliseconds: attempt == 0 ? 1200 : 2500));
      if (!mounted || generation != _illustrationPollGeneration) return;
      try {
        final result = await _storyService.fetchSegmentIllustration(
          storyId: storyId,
          segmentId: segmentId,
        );
        if (!mounted || generation != _illustrationPollGeneration) return;
        if (result.status == 'none') break; // no illustration coming
        final imageUrl = result.imageUrl;
        if (imageUrl != null && imageUrl.isNotEmpty) {
          setState(() {
            _illustrationPending = false;
            final current = _currentSegment;
            if (current != null && current.id == segmentId) {
              _currentSegment = current.copyWith(imageUrl: imageUrl);
            }
          });
          return;
        }
      } catch (_) {
        // Transient failure — keep polling until attempts run out. The image
        // is decorative; the reader already has the text.
      }
    }
    if (mounted && generation == _illustrationPollGeneration) {
      setState(() => _illustrationPending = false);
    }
  }

  Future<void> _handleChoiceSelected(StoryChoiceData choice) async {
    if (_isContinuing || _isCompleted || _storyId == null) return;

    HapticFeedback.selectionClick();
    // Stop any in-progress narration the instant a choice/skip is tapped, so the
    // previous page's audio doesn't keep reading over the next page while the
    // next segment is generated (the fetch can take several seconds). The new
    // page's narration starts via _speakSegmentWithChoices() once it loads.
    unawaited(AppTtsService.instance.stop());
    setState(() {
      _isContinuing = true;
      _errorMessage = null;
      _retryAction = null;
      _showCustomInput = false;
    });

    try {
      final response = await _runWithAuthRetry(() {
        return _storyService.continueInteractiveStory(
          storyId: _storyId!,
          choiceId: choice.id,
        );
      });

      if (!mounted) return;
      setState(() {
        _currentSegment = response.segment;
        _inventory = response.inventory;
        _state = response.state;
        _isCompleted = response.isCompleted;
        _isContinuing = false;
      });
      _beginIllustrationPolling();
      if (_ttsEnabled && _currentSegment != null) {
        _speakSegmentWithChoices();
      }
      _segmentsThisSession++;
      if (_segmentsThisSession >= _maxSegmentsPerSession) {
        setState(() => _sessionLimitReached = true);
      }

      _chapterTextBuffer.write('\n\n[Choice: ${choice.text}]\n\n');
      _chapterTextBuffer.write(_currentSegment?.content ?? '');
      _rememberSegment();

      _scrollToBottom();
      _saveAfterSegment();

      if (_isCompleted) {
        unawaited(
          InteractiveStoryAnalytics.trackStorySaved(
            characterId: widget.character.id,
            theme: widget.theme,
            choiceCount: _currentSegment?.segmentNumber ?? 0,
            segmentCount: _currentSegment?.segmentNumber ?? 0,
            wordCount: _currentSegment?.content.split(' ').length ?? 0,
          ),
        );
        if (_isChronicleMode) {
          _triggerChapterSummarization(choice.text);
        }
      }
    } on InteractiveStoryException catch (e, s) {
      _handleError(_storyTroubleMessage, () => _handleChoiceSelected(choice),
          cause: e, stackTrace: s);
    } catch (e, s) {
      _handleError(_storyTroubleMessage, () => _handleChoiceSelected(choice),
          cause: e, stackTrace: s);
    }
  }

  Future<void> _handleCustomChoice() async {
    final text = _customChoiceController.text.trim();
    if (text.isEmpty || _isContinuing || _isCompleted || _storyId == null) {
      return;
    }

    // Audit #5: self-harm disclosure guard. Fast client-side check before the
    // network call — if the child types a self-harm disclosure, surface crisis
    // resources with warmth instead of generating a story from it. The backend
    // re-checks authoritatively (a bypassed client still hits the server guard).
    if (InputSanitizer.detectCrisis(text)) {
      HapticFeedback.selectionClick();
      _customChoiceController.clear();
      setState(() => _showCustomInput = false);
      _showCrisisResources();
      return;
    }

    HapticFeedback.selectionClick();
    // Stop any in-progress narration the instant a choice/skip is tapped, so the
    // previous page's audio doesn't keep reading over the next page while the
    // next segment is generated (the fetch can take several seconds). The new
    // page's narration starts via _speakSegmentWithChoices() once it loads.
    unawaited(AppTtsService.instance.stop());
    setState(() {
      _isContinuing = true;
      _errorMessage = null;
      _retryAction = null;
      _showCustomInput = false;
    });
    _customChoiceController.clear();

    try {
      final response = await _runWithAuthRetry(() {
        return _storyService.continueInteractiveStory(
          storyId: _storyId!,
          choiceId: 'custom',
          customText: text,
        );
      });

      if (!mounted) return;
      setState(() {
        _currentSegment = response.segment;
        _inventory = response.inventory;
        _state = response.state;
        _isCompleted = response.isCompleted;
        _isContinuing = false;
      });
      _beginIllustrationPolling();
      if (_ttsEnabled && _currentSegment != null) {
        _speakSegmentWithChoices();
      }
      _segmentsThisSession++;
      if (_segmentsThisSession >= _maxSegmentsPerSession) {
        setState(() => _sessionLimitReached = true);
      }

      _chapterTextBuffer.write('\n\n[Choice: $text]\n\n');
      _chapterTextBuffer.write(_currentSegment?.content ?? '');
      _rememberSegment();

      _scrollToBottom();
      _saveAfterSegment();

      if (_isCompleted) {
        unawaited(
          InteractiveStoryAnalytics.trackStorySaved(
            characterId: widget.character.id,
            theme: widget.theme,
            choiceCount: _currentSegment?.segmentNumber ?? 0,
            segmentCount: _currentSegment?.segmentNumber ?? 0,
            wordCount: _currentSegment?.content.split(' ').length ?? 0,
          ),
        );
        if (_isChronicleMode) {
          _triggerChapterSummarization(text);
        }
      }
    } on CrisisDisclosureException {
      // Backend caught a self-harm disclosure the client check missed.
      if (!mounted) return;
      setState(() {
        _isContinuing = false;
        _errorMessage = null;
        _retryAction = null;
      });
      _showCrisisResources();
    } on InteractiveStoryException catch (e, s) {
      _handleError(_storyTroubleMessage, () => _handleCustomChoice(),
          cause: e, stackTrace: s);
    } catch (e, s) {
      _handleError(_storyTroubleMessage, () => _handleCustomChoice(),
          cause: e, stackTrace: s);
    }
  }

  /// Surface crisis support resources (988 / Crisis Text Line / Trevor Project)
  /// with warmth when a self-harm disclosure is detected in free-text (audit
  /// #5). Reuses the same CrisisResourcesPanel as Life Quests and story end.
  void _showCrisisResources() {
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: 16 + MediaQuery.of(sheetContext).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CrisisResourcesPanel(),
                const SizedBox(height: 12),
                AppButton.secondary(
                  label: 'Close',
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleContinue() async {
    if (_isContinuing || _isCompleted || _storyId == null) return;

    HapticFeedback.selectionClick();
    // Stop any in-progress narration the instant a choice/skip is tapped, so the
    // previous page's audio doesn't keep reading over the next page while the
    // next segment is generated (the fetch can take several seconds). The new
    // page's narration starts via _speakSegmentWithChoices() once it loads.
    unawaited(AppTtsService.instance.stop());
    setState(() {
      _isContinuing = true;
      _errorMessage = null;
      _retryAction = null;
    });

    try {
      // For CONTINUE segments, we create a pseudo-choice to advance the story
      // The backend will recognize this and generate the next segment
      final response = await _runWithAuthRetry(() {
        return _storyService.continueInteractiveStory(
          storyId: _storyId!,
          choiceId: 'continue', // Special ID for continuation
        );
      });

      if (!mounted) return;
      setState(() {
        _currentSegment = response.segment;
        _inventory = response.inventory;
        _state = response.state;
        _isCompleted = response.isCompleted;
        _isContinuing = false;
      });
      _beginIllustrationPolling();
      if (_ttsEnabled && _currentSegment != null) {
        _speakSegmentWithChoices();
      }
      _segmentsThisSession++;
      if (_segmentsThisSession >= _maxSegmentsPerSession) {
        setState(() => _sessionLimitReached = true);
      }

      _chapterTextBuffer.write('\n\n');
      _chapterTextBuffer.write(_currentSegment?.content ?? '');
      _rememberSegment();

      _scrollToBottom();
      _saveAfterSegment();

      if (_isCompleted) {
        unawaited(
          InteractiveStoryAnalytics.trackStorySaved(
            characterId: widget.character.id,
            theme: widget.theme,
            choiceCount: _currentSegment?.segmentNumber ?? 0,
            segmentCount: _currentSegment?.segmentNumber ?? 0,
            wordCount: _currentSegment?.content.split(' ').length ?? 0,
          ),
        );
        if (_isChronicleMode) {
          _triggerChapterSummarization('');
        }
      }
    } on InteractiveStoryException catch (e, s) {
      _handleError(_storyTroubleMessage, _handleContinue,
          cause: e, stackTrace: s);
    } catch (e, s) {
      _handleError(_storyTroubleMessage, _handleContinue,
          cause: e, stackTrace: s);
    }
  }

  void _triggerChapterSummarization(String choiceMadeText) {
    if (!_isChronicleMode || widget.chronicleId == null) return;
    // Idempotency guard: only summarize once per chapter. Prevents the double
    // increment/duplicate API call when a completed chapter is also closed via
    // the session-break button.
    if (_summarized) return;
    _summarized = true;

    // Extract last 2 sentences from chapter text as the "ending"
    final fullText = _chapterTextBuffer.toString();
    final sentences = fullText
        .split(RegExp(r'(?<=[.!?])\s+'))
        .where((s) => s.trim().isNotEmpty)
        .toList();
    final lastTwo = sentences.length >= 2
        ? sentences.sublist(sentences.length - 2).join(' ')
        : (sentences.isNotEmpty ? sentences.last : '');

    // Determine chapter number: chronicle.chapterCount + 1
    // We use chapterCount from the chronicle; the service will increment after
    unawaited(
      ChronicleService.getChronicle(widget.chronicleId!).then((chronicle) {
        final chapterNumber = (chronicle?.chapterCount ?? 0) + 1;
        unawaited(
          ChronicleService.handleChapterComplete(
            chronicleId: widget.chronicleId!,
            chapterNumber: chapterNumber,
            chapterText: fullText,
            characterName: widget.character.name,
            lastChapterEnding: lastTwo,
            choiceMadeToStart: choiceMadeText,
          ),
        );
      }),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Saves the adventure to the library after every page: the text read so
  /// far and where the reader is. The library is where a half-read story is
  /// reopened from, and where a finished one is read again, so there is no
  /// separate save step. The record is keyed by [_storyId].
  ///
  /// Returns whether the save worked. A failure never blocks the reader.
  Future<bool> _persistProgress() async {
    final storyId = _storyId;
    final segment = _currentSegment;
    if (storyId == null || storyId.isEmpty || segment == null) return false;

    try {
      await (widget.saveProgress ?? _saveToLibrary)(AdventureProgress(
        storyId: storyId,
        title: _storyTitle ?? '${widget.character.name}\'s Adventure',
        theme: widget.theme,
        tone: widget.tone,
        length: _length,
        segmentNumber: segment.segmentNumber,
        isCompleted: _isCompleted,
        createdAt: _startedAt,
        storyText: _pathText.join('\n\n'),
        inventory: _inventory,
        state: _state,
        characters: [widget.character],
      ));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _saveToLibrary(AdventureProgress progress) async {
    final isar = await IsarService.getInstance();
    // The service builds the platform-appropriate StoryLocal internally.
    await OfflineStoryService(isar).saveInteractiveProgressFields(
      storyId: progress.storyId,
      title: progress.title,
      theme: progress.theme,
      tone: progress.tone,
      length: progress.length,
      currentSegmentNumber: progress.segmentNumber,
      isCompleted: progress.isCompleted,
      createdAt: progress.createdAt,
      storyText: progress.storyText,
      inventory: progress.inventory,
      state: progress.state,
      characters: progress.characters,
    );
  }

  /// After each new page: a plain save while the story is under way; at
  /// the end, the story counts as one this child finished and the finished
  /// text is saved.
  void _saveAfterSegment() {
    if (!_isCompleted) {
      unawaited(_persistProgress());
      return;
    }
    final storyId = _storyId;
    if (storyId != null && storyId.isNotEmpty) {
      unawaited(ReadingProgressService().markFinished(storyId));
    }
    unawaited(_saveFinishedStory());
  }

  /// Saves the finished story. [announce] is the retry button: only then is
  /// a failure shown, because otherwise the child did not ask for anything.
  Future<void> _saveFinishedStory({bool announce = false}) async {
    if (mounted) setState(() => _isSaving = true);
    final saved = await _persistProgress();
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      _storySaved = saved;
    });
    if (!saved && announce) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isYoung
              ? 'We could not tuck your story away. Try again!'
              : 'We could not save your story. Please try again.'),
          backgroundColor: AppColors.errorDeep,
        ),
      );
    }
  }

  AgeBandThemeData get _bandTheme => themeForAge(widget.character.age);

  bool get _isSprout => widget.character.age <= 5;
  bool get _isYoung => widget.character.age <= 8;
  bool get _isMature => _bandTheme.band.isMature;

  /// Whether the storybook progress row belongs under the app-bar title.
  bool get _showProgressIndicator =>
      !_isLoading && _currentSegment != null && !_showingSessionBreak;

  String get _continueLabel {
    if (_isSprout) return 'Keep going! ➡️';
    if (_isYoung) return 'What happens next? →';
    if (_isMature) return 'Continue';
    return 'Next →';
  }

  @override
  Widget build(BuildContext context) {
    final band = _bandTheme;
    return Scaffold(
      backgroundColor: band.gradientStart,
      appBar: PickAPathAppBar(
        title: _storyTitle ?? 'Pick-A-Path Adventure',
        band: band,
        isSprout: _isSprout,
        progress: _showProgressIndicator
            ? StorybookProgressIndicator(
                currentPage: _currentSegment!.segmentNumber,
                totalPages: _targetSegmentCount,
                stageLabel: _currentSegment!.stageLabel,
                isCompleted: _isCompleted,
              )
            : null,
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [band.gradientStart, band.gradientMid, band.gradientEnd],
          ),
        ),
        child: _isLoading
            ? MagicalLoadingView(
                status: _isSprout
                    ? 'Getting your story ready...'
                    : _isYoung
                        ? 'Weaving your adventure...'
                        : _isMature
                            ? 'Crafting your story...'
                            : 'Building your adventure...',
                isSproutBand: _isSprout,
              )
            : _errorMessage != null
                ? Center(
                    child: ErrorMessage(
                      title: _storyTroubleTitle,
                      message: _errorMessage!,
                      onRetry: _retryAction,
                    ),
                  )
                : _buildStoryContent(),
      ),
    );
  }

  Widget _buildStoryContent() {
    if (_currentSegment == null) {
      return const Center(child: Text('No story segment available'));
    }

    return SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Current segment
          _buildSegmentCard(),
          const SizedBox(height: 16),

          // Inventory section — hidden for Sprouts (too abstract)
          if (_inventory.isNotEmpty && !_isSprout) ...[
            _buildInventorySection(),
            const SizedBox(height: 16),
          ],

          // Story state section — only for Adventurer+ who enjoy tracking
          if (_state != null && !_isSprout && !_isYoung) ...[
            _buildStoryStateSection(),
            const SizedBox(height: 16),
          ],

          // Choices, Continue, or completion
          if (_sessionLimitReached && _isChronicleMode)
            Builder(builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_showingSessionBreak) {
                  setState(() => _showingSessionBreak = true);
                }
              });
              return _buildSessionBreakSection();
            })
          else if (_isCompleted)
            _buildCompletionSection()
          else if (_currentSegment!.requiresChoice)
            _buildChoicesSection()
          else if (_currentSegment!.isContinuation)
            _buildContinueSection()
          // Fallback: a non-completed segment whose output_type is neither
          // CHOICE nor CONTINUE used to render with no way forward, stranding
          // the reader. Always offer a path: show choices if any exist,
          // otherwise a continue button.
          else if (_currentSegment!.choices.isNotEmpty)
            _buildChoicesSection()
          else
            _buildContinueSection(),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSegmentCard() {
    final band = _bandTheme;
    final double fontSize = _isSprout
        ? 19
        : _isYoung
            ? 17
            : _isMature
                ? 15
                : 16;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_ttsEnabled)
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                icon: Icon(Icons.volume_off_rounded, color: band.accentLight),
                tooltip: 'Stop reading',
                onPressed: () => AppTtsService.instance.stop(),
              ),
            ),
          // Illustration — arrives asynchronously after the text renders.
          if (_currentSegment!.imageUrl != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _buildSegmentImage(_currentSegment!.imageUrl!, band),
            ),
            const SizedBox(height: 16),
          ] else if (_illustrationPending) ...[
            // Gentle placeholder while the background illustration finishes.
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                height: 120,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      band.primary.withValues(alpha: 0.25),
                      band.gradientMid.withValues(alpha: 0.4),
                    ],
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _isSprout ? '🎨' : '✨',
                      style: const TextStyle(fontSize: 32),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: 90,
                      child: LinearProgressIndicator(
                        minHeight: 3,
                        backgroundColor: Colors.white.withValues(alpha: 0.2),
                        color: Colors.white.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Story content
          Text(
            _currentSegment!.content,
            style: TextStyle(
              fontFamily: band.uiFontFamily,
              fontSize: fontSize,
              height: 1.7,
              color: band.onCard,
            ),
          ),
        ],
      ),
    );
  }

  /// Renders a segment illustration from either a base64 data URI (how the
  /// backend delivers Flux images) or a plain network URL.
  Widget _buildSegmentImage(String imageUrl, AgeBandThemeData band) {
    Widget fallback(BuildContext context, Object error, StackTrace? stack) =>
        Container(
          height: 120,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: LinearGradient(
              colors: [
                band.primary.withValues(alpha: 0.3),
                band.gradientMid.withValues(alpha: 0.5),
              ],
            ),
          ),
          child: Center(
            child: Text(
              _isSprout
                  ? '✨'
                  : _isYoung
                      ? '🌟'
                      : '📖',
              style: const TextStyle(fontSize: 48),
            ),
          ),
        );

    if (imageUrl.startsWith('data:image')) {
      try {
        final base64Part = imageUrl.substring(imageUrl.indexOf(',') + 1);
        return Image.memory(
          base64Decode(base64Part),
          width: double.infinity,
          height: 200,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: fallback,
        );
      } catch (_) {
        return fallback(context, 'invalid data uri', null);
      }
    }
    return Image.network(
      imageUrl,
      width: double.infinity,
      height: 200,
      fit: BoxFit.cover,
      errorBuilder: fallback,
    );
  }

  /// Ink of the app theme's card, which is what [AppCard] paints.
  Color get _cardInk =>
      (Theme.of(context).extension<AgeBandThemeData>() ?? explorerTheme).onCard;

  Widget _buildInventorySection() {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () =>
                setState(() => _inventoryExpanded = !_inventoryExpanded),
            child: Row(
              children: [
                Icon(_isMature ? Icons.list_alt_rounded : Icons.backpack,
                    size: 20),
                const SizedBox(width: 8),
                Text(
                  _isMature
                      ? 'Story Items (${_inventory.length})'
                      : 'My Backpack (${_inventory.length})',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        // This context is above the card, so name its ink.
                        color: _cardInk,
                      ),
                ),
                const Spacer(),
                Icon(
                  _inventoryExpanded ? Icons.expand_less : Icons.expand_more,
                ),
              ],
            ),
          ),
          if (_inventoryExpanded) ...[
            const SizedBox(height: 12),
            ..._inventory.map((item) => Padding(
                  padding: const EdgeInsets.only(bottom: 8.0),
                  child: Row(
                    children: [
                      const Icon(Icons.star, size: 16, color: Colors.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.name,
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                    ],
                  ),
                )),
          ],
        ],
      ),
    );
  }

  Widget _buildStoryStateSection() {
    if (_state == null) return const SizedBox.shrink();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _stateExpanded = !_stateExpanded),
            child: Row(
              children: [
                Icon(_isMature ? Icons.timeline_rounded : Icons.map, size: 20),
                const SizedBox(width: 8),
                Text(
                  _isMature ? 'Story Thread' : 'Adventure Map',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: _cardInk,
                      ),
                ),
                const Spacer(),
                Icon(
                  _stateExpanded ? Icons.expand_less : Icons.expand_more,
                ),
              ],
            ),
          ),
          if (_stateExpanded) ...[
            const SizedBox(height: 12),
            if (_state!.currentLocation.isNotEmpty) ...[
              _buildStateItem('Location', _state!.currentLocation),
              const SizedBox(height: 8),
            ],
            if (_state!.currentGoal.isNotEmpty) ...[
              _buildStateItem('Goal', _state!.currentGoal),
              const SizedBox(height: 8),
            ],
            if (_state!.keyClues.isNotEmpty) ...[
              _buildStateItem('Clues', _state!.keyClues.join(', ')),
              const SizedBox(height: 8),
            ],
            if (_state!.companionStatus.isNotEmpty) ...[
              _buildStateItem('Companion', _state!.companionStatus),
              const SizedBox(height: 8),
            ],
            if (_state!.timePressure != null) ...[
              _buildStateItem('Urgency', _state!.timePressure!),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStateItem(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 80,
          child: Text(
            '$label:',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 14),
          ),
        ),
      ],
    );
  }

  /// Tries to match [spoken] words against the current choices.
  /// Returns the best-matching choice or null if no confident match found.
  StoryChoiceData? _matchSpokenToChoice(String spoken) {
    if (_currentSegment == null) return null;
    final words = spoken.toLowerCase().split(RegExp(r'\s+'));
    int bestScore = 0;
    StoryChoiceData? best;
    for (final choice in _currentSegment!.choices) {
      final choiceWords = choice.text.toLowerCase().split(RegExp(r'\s+'));
      final hits =
          words.where((w) => w.length > 2 && choiceWords.contains(w)).length;
      if (hits > bestScore) {
        bestScore = hits;
        best = choice;
      }
    }
    // Require at least one meaningful keyword match
    return bestScore >= 1 ? best : null;
  }

  void _handleVoiceResult(String spoken) {
    final match = _matchSpokenToChoice(spoken);
    if (match != null) {
      _handleChoiceSelected(match);
    } else {
      // No match — put the text into the "do something else" field
      setState(() {
        _showCustomInput = true;
        _customChoiceController.text = spoken;
      });
    }
  }

  Widget _buildChoicesSection() {
    if (_currentSegment!.choices.isEmpty) {
      return const Center(child: Text('No choices available'));
    }
    return widget.character.age <= 7
        ? _buildYoungChoicesSection()
        : _buildStandardChoicesSection();
  }

  Widget _buildYoungChoicesSection() {
    final band = _bandTheme;
    final isSprout = widget.character.age <= 5;
    final isExplorer = widget.character.age <= 8 && !isSprout;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Column(
            children: [
              Text(
                isSprout
                    ? 'What should happen? 🎙️'
                    : isExplorer
                        ? 'What do you choose? 🎙️'
                        : 'Say your choice or tap one!',
                style: TextStyle(
                  fontSize: isSprout ? 20 : 17,
                  fontWeight: FontWeight.bold,
                  color: band.textOnDark,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              VoiceMicButton(
                onResult: _handleVoiceResult,
                hint: 'Say what happens next...',
                disabled: _isContinuing,
                size: isSprout ? 72 : 56,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        ..._currentSegment!.choices.asMap().entries.map((entry) {
          final idx = entry.key;
          final choice = entry.value;
          final gradients = [
            [const Color(0xFF7B2FBE), const Color(0xFF9B59B6)],
            [const Color(0xFF1A7A4A), const Color(0xFF27AE60)],
            [const Color(0xFFB7410E), const Color(0xFFE74C3C)],
          ];
          final grad = gradients[idx % gradients.length];
          return Padding(
            padding: const EdgeInsets.only(bottom: 14.0),
            child: GestureDetector(
              onTap: _isContinuing ? null : () => _handleChoiceSelected(choice),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: grad),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: grad[0].withValues(alpha: 0.4),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Text(
                  choice.text,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: isSprout ? 18 : 16,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          );
        }),
        const SizedBox(height: 8),
        _buildYoungSomethingElse(),
        if (isSprout) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _isContinuing ? null : _showParentCopilotSheet,
            icon: const Icon(Icons.family_restroom, color: Colors.orange),
            label: const Text(
              'Grown-up adds to the story...',
              style: TextStyle(color: Colors.orange, fontSize: 14),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildYoungSomethingElse() {
    final isSprout = widget.character.age <= 5;
    if (_showCustomInput) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.deepPurple.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(16),
          color: Colors.deepPurple.withValues(alpha: 0.05),
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _customChoiceController.text,
              style: TextStyle(
                fontSize: isSprout ? 18 : 16,
                fontWeight: FontWeight.w600,
                color: _bandTheme.quietOnDark,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    style: TextButton.styleFrom(
                        foregroundColor: _bandTheme.quietOnDark),
                    onPressed: () => setState(() {
                      _showCustomInput = false;
                      _customChoiceController.clear();
                    }),
                    child: const Text('Try again'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _isContinuing ? null : _handleCustomChoice,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.deepPurple,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      isSprout ? 'Yes! Do that! 🌟' : 'Use this!',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    // Sprouts can't type — only show the "my own idea" button if voice
    // captured something. For Explorer+, tapping opens the text field.
    if (isSprout) {
      return const SizedBox.shrink();
    }
    return GestureDetector(
      onTap:
          _isContinuing ? null : () => setState(() => _showCustomInput = true),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          border: Border.all(
              color: Colors.deepPurple.withValues(alpha: 0.5), width: 2),
          borderRadius: BorderRadius.circular(20),
          color: Colors.deepPurple.withValues(alpha: 0.04),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.mic_rounded, color: _bandTheme.quietOnDark, size: 28),
            const SizedBox(width: 10),
            Text(
              'Something else...',
              style: TextStyle(
                color: _bandTheme.quietOnDark,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showParentCopilotSheet() {
    final controller = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E0538),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '👨‍👧 Add to the story',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Type something that happens next — it will appear in the story!',
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Semantics(
              label: 'Add to the story',
              textField: true,
              child: TextField(
                controller: controller,
                autofocus: true,
                maxLines: 3,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'e.g. "Then a grown-up appeared with a magic map!"',
                  hintStyle: const TextStyle(color: AppColors.hintOnDark),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Colors.purple),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Colors.purple),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isNotEmpty) {
                  Navigator.of(ctx).pop();
                  _customChoiceController.text = text;
                  _handleCustomChoice();
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orange,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text(
                'Add this to the story!',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Renamed copy of the original _buildChoicesSection — body is unchanged.
  Widget _buildStandardChoicesSection() {
    // Safety check: ensure we have choices to display
    if (_currentSegment!.choices.isEmpty) {
      return const Center(
        child: Text('No choices available'),
      );
    }

    final band = _bandTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                'What do you do next?',
                style: TextStyle(
                  fontSize: band.body(18),
                  fontWeight: FontWeight.bold,
                  color: band.textOnDark,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 8),
            VoiceMicButton(
              onResult: _handleVoiceResult,
              hint: 'Or say your choice',
              disabled: _isContinuing,
              size: 36,
            ),
          ],
        ),
        const SizedBox(height: 16),
        ..._currentSegment!.choices.asMap().entries.map((entry) {
          final choice = entry.value;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12.0),
            child: AppButton.primary(
              label: choice.text,
              // FIXED: Only disable during actual API call, not when displaying new segment
              onPressed:
                  _isContinuing ? null : () => _handleChoiceSelected(choice),
            ),
          );
        }),
        // "Something Else" free-text option
        const SizedBox(height: 4),
        if (!_showCustomInput)
          Padding(
            padding: const EdgeInsets.only(bottom: 4.0),
            child: TextButton.icon(
              onPressed: _isContinuing
                  ? null
                  : () => setState(() => _showCustomInput = true),
              icon: const Icon(Icons.auto_awesome, size: 16),
              label: const Text('✨ Do something else...'),
              style: TextButton.styleFrom(
                foregroundColor: band.quietOnDark,
              ),
            ),
          )
        else
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              border:
                  Border.all(color: Colors.deepPurple.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(12),
              color: Colors.deepPurple.withValues(alpha: 0.05),
            ),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'What would YOU do?',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: band.quietOnDark,
                  ),
                ),
                const SizedBox(height: 8),
                Semantics(
                  label: 'What would you do? Type your own idea',
                  textField: true,
                  child: TextField(
                    controller: _customChoiceController,
                    maxLength: 200,
                    maxLines: 2,
                    autofocus: true,
                    style: TextStyle(color: band.quietOnDark),
                    decoration: InputDecoration(
                      hintText: 'Type your own idea...',
                      hintStyle: TextStyle(
                          color: AppColors.lilacOnDark.withValues(alpha: 0.85)),
                      filled: false,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      counterStyle:
                          TextStyle(fontSize: 11, color: band.quietOnDark),
                    ),
                    onSubmitted: (_) => _handleCustomChoice(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: band.quietOnDark),
                      onPressed: () => setState(() {
                        _showCustomInput = false;
                        _customChoiceController.clear();
                      }),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: _isContinuing ? null : _handleCustomChoice,
                      icon: const Icon(Icons.arrow_forward, size: 16),
                      label: const Text('Let\'s go!'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.deepPurple,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildContinueSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton.primary(
          label: _continueLabel,
          onPressed: _isContinuing ? null : _handleContinue,
          icon: Icons.arrow_forward,
        ),
      ],
    );
  }

  CompanionData? get _arrivedCompanion {
    final id = _arrivedCompanionId;
    return id == null ? null : companionForId(_bandTheme.band, id);
  }

  Widget _buildCompletionSection() {
    final band = _bandTheme;
    final age = widget.character.age;
    final isChronicle = _isChronicleMode && widget.chronicleId != null;
    final isSprout = age <= 5;

    final String title = isChronicle
        ? (isSprout
            ? '🌟 Chapter done! Great job!'
            : age <= 7
                ? 'Chapter Complete! Amazing! 🎉'
                : age <= 10
                    ? 'Chapter Complete!'
                    : 'Chapter Complete')
        : (isSprout
            ? 'The End! 🌈'
            : age <= 7
                ? 'Adventure Complete! 🎉'
                : 'Adventure Complete!');

    final String saveLabel = isChronicle
        ? (isSprout
            ? 'Save my story! ⭐'
            : age <= 7
                ? 'Save it!'
                : 'Save & continue another day')
        : (isSprout ? 'Keep this story! 📖' : 'Save to Library');

    final String continueLabel = isSprout
        ? 'Keep going! ➡️'
        : age <= 7
            ? 'Next chapter!'
            : age <= 10
                ? 'Start next chapter'
                : 'Continue Chronicle';

    return Column(
      children: [
        Icon(
          isChronicle ? Icons.menu_book_rounded : Icons.auto_awesome,
          size: isSprout ? 80 : 64,
          color: Colors.amber,
        ),
        const SizedBox(height: 16),
        Text(
          title,
          style: TextStyle(
              fontSize: isSprout ? 28 : 24,
              fontWeight: FontWeight.bold,
              color: band.textOnDark),
          textAlign: TextAlign.center,
        ),
        if (_arrivedCompanion != null) ...[
          const SizedBox(height: 16),
          CompanionArrivalCard(
            companion: _arrivedCompanion!,
            band: band,
            onDismiss: () => setState(() => _arrivedCompanionId = null),
          ),
        ],
        const SizedBox(height: 24),
        // The story saves itself; the button is only there to try again
        // when that save did not work.
        if (!_storySaved && !_isSaving) ...[
          AppButton.primary(
            label: saveLabel,
            onPressed: () => _saveFinishedStory(announce: true),
          ),
          const SizedBox(height: 12),
        ],
        if (_storySaved) ...[
          Text(
            isSprout
                ? '✓ Saved! Great adventuring!'
                : '✓ Saved to your library!',
            style: const TextStyle(
                color: Colors.green, fontWeight: FontWeight.bold),
          ),
          if (isChronicle) ...[
            const SizedBox(height: 12),
            AppButton.secondary(
              label: continueLabel,
              onPressed: () {
                Navigator.of(context).pop('chapter_complete');
              },
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildSessionBreakSection() {
    final band = _bandTheme;
    final age = widget.character.age;
    final isSprout = age <= 5;
    return Column(
      children: [
        const SizedBox(height: 16),
        Icon(
          isSprout ? Icons.bedtime_rounded : Icons.bookmark_rounded,
          size: isSprout ? 72 : 56,
          color: Colors.amber,
        ),
        const SizedBox(height: 12),
        Text(
          isSprout
              ? 'Great adventuring! Time for a rest! 🌙'
              : age <= 7
                  ? 'Amazing! Your story is saved! Come back for more!'
                  : 'Good stopping point. Your chronicle is saved.',
          style: TextStyle(
            fontSize: isSprout ? 22 : 18,
            fontWeight: FontWeight.bold,
            color: band.textOnDark,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          isSprout
              ? 'Your story will be waiting for you!'
              : 'Continue whenever you\'re ready.',
          style: TextStyle(
              fontSize: isSprout ? 18 : 14,
              color: band.textOnDark.withValues(alpha: 0.7)),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        AppButton.primary(
          label: isSprout ? 'All done! 🌟' : 'Save & finish for now',
          onPressed: () {
            setState(() => _showingSessionBreak = false);
            _triggerChapterSummarization('');
            Navigator.of(context).pop('chapter_complete');
          },
        ),
      ],
    );
  }
}
