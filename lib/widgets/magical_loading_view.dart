import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../utils/motion_utils.dart';
import 'safe_asset_image.dart';
import 'waiting_riddle_card.dart';

/// A magical loading view with a central weaving "loom" animation,
/// orbiting sparkles, rotating flavor messages, and layered aura glows.
///
/// For sprout band: shows a bouncing companion + star constellation countdown.
class MagicalLoadingView extends StatefulWidget {
  final String status;
  final VoidCallback? onCancel;

  /// Path to companion image (asset or URL). Shown bouncing for sprout band.
  final String? companionImagePath;

  /// When true, shows the child-friendly star constellation instead of the loom.
  final bool isSproutBand;

  /// PERF-01 "honest progress": real generation progress in [0.0, 1.0],
  /// derived by the caller from the accumulated length of the streamed
  /// partial-story text. When non-null, the 4-dot adventure indicator advances
  /// to mirror *actual* generation progress instead of a blind timer; the dot
  /// timer is disabled. When null (non-streaming callers), the dot indicator
  /// keeps its original timer-driven behaviour so those screens are unaffected.
  final double? progress;

  /// PERF-01 streaming preview: the readable-prose view of the in-flight
  /// story (backend `_partial_prose_view` — title + page text so far). When
  /// non-null and non-empty, a "story begins" panel renders the growing text
  /// under the status area so the child starts reading within seconds instead
  /// of watching a spinner. Null/empty hides the panel entirely (identical to
  /// pre-streaming behaviour). Never shown for the Sprout band (pre-readers).
  ///
  /// NOTE: this text is PRE-moderation model output (the post-generation
  /// moderation pass hasn't run yet); the kill-switch is
  /// FeatureFlags.partialStoryPreviewEnabled at the call site.
  final String? partialText;

  /// When true, the rotating flavor line is replaced by a tap-to-reveal
  /// riddle card ([WaitingRiddleCard]) so a reader has something to do for
  /// the whole wait. Written for the Explorer (6-8) band; ignored for Sprout
  /// (pre-readers get the star-catcher instead).
  final bool showRiddles;

  const MagicalLoadingView({
    super.key,
    required this.status,
    this.onCancel,
    this.companionImagePath,
    this.isSproutBand = false,
    this.progress,
    this.partialText,
    this.showRiddles = false,
  });

  @override
  State<MagicalLoadingView> createState() => _MagicalLoadingViewState();
}

class _MagicalLoadingViewState extends State<MagicalLoadingView>
    with TickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final AnimationController _rotationController;
  late final AnimationController _weaveController;
  // Sprout: companion bounce
  AnimationController? _bounceController;
  // Sprout: constellation countdown
  int _starsLit = 0;
  Timer? _constellationTimer;

  final List<_Sparkle> _sparkles = <_Sparkle>[];
  final Random _random = Random();

  int _tapCount = 0;
  final List<_Firework> _fireworks = [];

  // Mini-game: drifting tap-targets that earn points when caught.
  final List<_TapTarget> _tapTargets = [];
  Timer? _targetSpawnTimer;

  static const List<List<Color>> _fireworkPalettes = <List<Color>>[
    [Color(0xFFFFD700), Color(0xFFFFAB00), Color(0xFFFFFFFF)], // sunburst
    [Color(0xFFFF4081), Color(0xFFFF80AB), Color(0xFFFFFFFF)], // pink pop
    [Color(0xFF40E0FF), Color(0xFF80DEEA), Color(0xFFFFFFFF)], // aqua wish
    [Color(0xFFB388FF), Color(0xFFE1BEE7), Color(0xFFFFD700)], // royal sparkle
    [
      Color(0xFFFFD700),
      Color(0xFFFF4081),
      Color(0xFF40E0FF),
      Color(0xFF7CFC00),
    ], // rainbow mix
  ];

  void _spawnFirework(Offset position, {bool reduced = false}) {
    final palette =
        _fireworkPalettes[_random.nextInt(_fireworkPalettes.length)];
    final particleCount = reduced ? 5 : (10 + _random.nextInt(4));
    final particles = List<_FireworkParticle>.generate(particleCount, (i) {
      final base = (i / particleCount) * 2 * pi;
      final jitter = (_random.nextDouble() - 0.5) * 0.45;
      return _FireworkParticle(
        angle: base + jitter,
        distance: (reduced ? 32.0 : 58.0) + _random.nextDouble() * 38.0,
        color: palette[_random.nextInt(palette.length)],
        size: 5.0 + _random.nextDouble() * 4.5,
      );
    });
    _fireworks.add(_Firework(
      position: position,
      born: DateTime.now(),
      particles: particles,
    ));
    if (_fireworks.length > 5) _fireworks.removeAt(0);
  }

  /// Spawns one Sprout loading star. It enters just off the left or right
  /// edge, in the purple band above or below the centred companion, and
  /// drifts slowly to the far side — so stars glide across the sky instead
  /// of piling up on top of the companion.
  _TapTarget _spawnSproutStar(DateTime now) {
    final fromLeft = _random.nextBool();
    final alongTop = _random.nextBool();
    // Lane clear of the companion, which sits at the centre of the stage.
    final y = alongTop
        ? 0.04 + _random.nextDouble() * 0.14 // 0.04–0.18, above the companion
        : 0.82 + _random.nextDouble() * 0.14; // 0.82–0.96, below it
    // Calm, trackable pace — a full edge-to-edge crossing takes ~5–6.5s.
    final speed = 0.20 + _random.nextDouble() * 0.06; // stage-widths / second
    const travel = 1.28; // -0.14 -> 1.14: just off one edge to just off the far
    return _TapTarget(
      x: fromLeft ? -0.14 : 1.14,
      y: y,
      vx: fromLeft ? speed : -speed,
      born: now,
      ttlMs: (travel / speed * 1000).round(),
      spawnRotation: _random.nextDouble() * 2 * pi,
    );
  }

  Widget _buildFirework(_Firework fw) {
    const stageSize = 220.0;
    return Positioned(
      left: fw.position.dx - stageSize / 2,
      top: fw.position.dy - stageSize / 2,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          key: ValueKey(fw.born),
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: _Firework.lifetimeMs),
          curve: Curves.linear,
          builder: (_, t, __) => CustomPaint(
            size: const Size(stageSize, stageSize),
            painter: _FireworkPainter(
              progress: t,
              particles: fw.particles,
            ),
          ),
        ),
      ),
    );
  }

  int _elapsedSeconds = 0;
  Timer? _elapsedTimer;

  static const List<String> _phaseMessages = <String>[
    'Your hero is lacing up their boots...',
    'The adventure map is being drawn...',
    'Something magical is about to happen...',
    'Gathering courage and a sprinkle of wonder...',
    'Your world is coming to life...',
    'Writing the first exciting scene...',
    'Adding plot twists and surprises...',
    'Making sure the magic is just right...',
    'Your story is almost ready to tell...',
    'The adventure begins very soon...',
    'Sprinkling in some extra magic...',
  ];

  static const List<String> _adventureSteps = [
    'Entering your world',
    'Finding your hero',
    'Writing the story',
    'Almost ready!',
  ];

  Timer? _messageTimer;
  Timer? _stepTimer;
  int _messageIndex = 0;
  int _stepIndex = 0;

  // PERF-01 streaming preview: keeps the growing partial-story panel pinned
  // to its newest line as snapshots arrive.
  final ScrollController _previewScrollController = ScrollController();

  /// Maps an honest progress fraction (0..1) to a dot index in
  /// [_adventureSteps]. The first dot is lit immediately (progress 0 => "we've
  /// started"); the final dot lights only once progress reaches ~95%, so the
  /// indicator never claims "Almost ready!" before generation truly nears
  /// completion. Monotonicity is enforced at the call site by clamping the
  /// incoming progress, so the dot row only ever moves forward.
  int _stepIndexForProgress(double progress) {
    final steps = _adventureSteps.length; // 4
    final p = progress.clamp(0.0, 1.0);
    // Reserve the last step for "near complete". Distribute the first
    // (steps - 1) dots across [0, 0.95); the last dot lights at >= 0.95.
    if (p >= 0.95) return steps - 1;
    final idx = (p / 0.95 * (steps - 1)).floor();
    return idx.clamp(0, steps - 1);
  }

  /// Timer fallback for callers with no real progress signal. It walks the
  /// first three steps and then stays on "Writing the story": a real wait is
  /// a couple of minutes, and a timer cannot know when the story is nearly
  /// done, so it never lights "Almost ready!". Only real progress does (see
  /// [_stepIndexForProgress]). The old version lit it after about 9 seconds.
  void _startBlindStepTimer() {
    _stepTimer?.cancel();
    _stepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = _blindStepForElapsed(_elapsedSeconds);
      if (next > _stepIndex) setState(() => _stepIndex = next);
    });
  }

  static int _blindStepForElapsed(int seconds) {
    if (seconds >= 15) return 2;
    if (seconds >= 6) return 1;
    return 0;
  }

  @override
  void initState() {
    super.initState();

    // Looping controllers are constructed without `..repeat()` here; the
    // repeat is started in didChangeDependencies so MotionPrefs.reduceMotion
    // is honored at runtime (A11Y-007 sweep).
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );

    _rotationController = AnimationController(
      duration: const Duration(seconds: 8),
      vsync: this,
    );

    _weaveController = AnimationController(
      duration: const Duration(milliseconds: 1800),
      vsync: this,
    );

    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsedSeconds++);
    });

    // A lightweight particle field: orbit + drift + twinkle.
    for (int i = 0; i < 22; i++) {
      _sparkles.add(
        _Sparkle(
          angle: _random.nextDouble() * 2 * pi,
          distance: 42.0 + _random.nextDouble() * 50.0,
          size: 3.0 + _random.nextDouble() * 7.0,
          speed: 0.5 + _random.nextDouble() * 1.5,
          twinklePhase: _random.nextDouble() * 2 * pi,
          twinkleSpeed: 0.8 + _random.nextDouble() * 2.4,
          driftPhase: _random.nextDouble() * 2 * pi,
          driftSpeed: 0.15 + _random.nextDouble() * 0.9,
        ),
      );
    }

    // Mini-game: spawn drifting tap-targets. Sprout band gets a softer
    // cadence (slower spawn, longer-lived stars) tuned for little fingers.
    final spawnIntervalMs = widget.isSproutBand ? 2800 : 2000;
    final maxTargetsLive = 3;
    final baseTtlMs = 2400; // non-sprout lifetime; sprout: see _spawnSproutStar
    _targetSpawnTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(() {
        final now = DateTime.now();
        _tapTargets.removeWhere((t) => t.isExpired);
        _fireworks.removeWhere((fw) => fw.isExpired);
        final shouldSpawn = _tapTargets.isEmpty ||
            (_tapTargets.length < maxTargetsLive &&
                now.difference(_tapTargets.last.born).inMilliseconds >=
                    spawnIntervalMs);
        if (shouldSpawn) {
          _tapTargets.add(
            widget.isSproutBand
                ? _spawnSproutStar(now)
                : _TapTarget(
                    x: 0.1 + _random.nextDouble() * 0.8,
                    y: 0.05 + _random.nextDouble() * 0.75,
                    born: now,
                    ttlMs: baseTtlMs + _random.nextInt(1200),
                    spawnRotation: _random.nextDouble() * 2 * pi,
                  ),
          );
        }
      });
    });

    // Rotate flavor messages independent of backend status updates.
    _messageTimer = Timer.periodic(const Duration(milliseconds: 4200), (_) {
      if (!mounted) return;
      setState(
          () => _messageIndex = (_messageIndex + 1) % _phaseMessages.length);
    });

    // PERF-01: honest progress when a progress signal is supplied.
    // - progress != null: derive the dot index from real progress; no timer.
    // - progress == null: fall back to the original blind timer so callers
    //   that don't stream partial text behave exactly as before.
    if (widget.progress != null) {
      _stepIndex = _stepIndexForProgress(widget.progress!);
    } else {
      _startBlindStepTimer();
    }

    if (widget.isSproutBand) {
      // Companion bounce: continuous hop cycle. Start in didChangeDependencies.
      _bounceController = AnimationController(
        duration: const Duration(milliseconds: 700),
        vsync: this,
      );

      // Star constellation: light 1 star every 4s (5 stars over 20s)
      _constellationTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!mounted) return;
        setState(() {
          if (_starsLit < 5) _starsLit++;
        });
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Honor system reduce-motion: stop looping controllers and settle them to
    // a sensible static value so the existing reduced-motion fallback in
    // build() can render without controllers spinning in the background.
    final reduce = MotionPrefs.reduceMotion(context);
    if (reduce) {
      _pulseController.stop();
      _pulseController.value = 1.0;
      _rotationController.stop();
      _rotationController.value = 0.0;
      _weaveController.stop();
      _weaveController.value = 0.5;
      _bounceController?.stop();
      _bounceController?.value = 0.0;
    } else {
      if (!_pulseController.isAnimating) _pulseController.repeat(reverse: true);
      if (!_rotationController.isAnimating) _rotationController.repeat();
      if (!_weaveController.isAnimating) _weaveController.repeat();
      final bounce = _bounceController;
      if (bounce != null && !bounce.isAnimating) bounce.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant MagicalLoadingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // PERF-01 streaming preview: as a new partial-text snapshot lands, keep
    // the panel scrolled to the newest words (post-frame, once laid out).
    if (widget.partialText != oldWidget.partialText &&
        (widget.partialText?.isNotEmpty ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_previewScrollController.hasClients) return;
        _previewScrollController
            .jumpTo(_previewScrollController.position.maxScrollExtent);
      });
    }
    // PERF-01: keep the dot indicator in step with the latest honest progress.
    final progress = widget.progress;
    if (progress != null) {
      // A caller switched from timer-mode to progress-mode (or progress grew):
      // cancel any leftover blind timer and recompute the dot index. Step index
      // only ever moves forward (monotonic) — never snap backwards on jitter.
      _stepTimer?.cancel();
      _stepTimer = null;
      final next = _stepIndexForProgress(progress);
      if (next > _stepIndex) {
        setState(() => _stepIndex = next);
      }
    } else if (oldWidget.progress != null && _stepTimer == null) {
      // Reverted to a non-streaming caller: restart the blind-timer fallback.
      _startBlindStepTimer();
    }
  }

  @override
  void dispose() {
    _messageTimer?.cancel();
    _stepTimer?.cancel();
    _targetSpawnTimer?.cancel();
    _constellationTimer?.cancel();
    _elapsedTimer?.cancel();
    _previewScrollController.dispose();
    _pulseController.dispose();
    _rotationController.dispose();
    _weaveController.dispose();
    _bounceController?.dispose();
    super.dispose();
  }

  /// PERF-01 streaming preview: the growing "your story begins" panel.
  /// Rendered only when partial prose has arrived (and never for Sprout —
  /// pre-readers get the star-catcher, not text).
  Widget _buildPartialStoryPreview(String text) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 150),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.gold.withValues(alpha: 0.45),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.menu_book_rounded,
                  size: 14, color: AppColors.gold),
              const SizedBox(width: 6),
              Text(
                'Your story begins...',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.4,
                  color: AppColors.gold.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Flexible(
            child: SingleChildScrollView(
              controller: _previewScrollController,
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Colors.white.withValues(alpha: 0.92),
                      height: 1.45,
                    ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final stageSize = (screenWidth * 0.42).clamp(150.0, 210.0);
    final panelWidth = screenWidth.clamp(280.0, 460.0);
    final reduced = MotionPrefs.reduceMotion(context);
    final particles = MotionPrefs.showParticles(context);
    final intensity = MotionPrefs.sparkleIntensity(context);
    final particleCount = (22 * intensity).round();

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: panelWidth),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.xl),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1A0E36), // deep navy-purple — matches brand dark
              Color(0xFF2C1B47), // rich purple — brand mid
              Color(0xFF1A0E36),
            ],
          ),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.55),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.18),
              blurRadius: 26,
              spreadRadius: 2,
            ),
            BoxShadow(
              color: AppColors.gold.withValues(alpha: 0.14),
              blurRadius: 34,
              spreadRadius: 5,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isSproutBand) ...[
              _buildSproutLoadingContent(),
            ] else if (reduced) ...[
              // Static fallback for reduced-motion users
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) {
                  if (!mounted) return;
                  HapticFeedback.lightImpact();
                  setState(() {
                    _tapCount++;
                    _spawnFirework(details.localPosition, reduced: true);
                  });
                },
                child: SizedBox(
                  height: stageSize,
                  width: stageSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(
                              color: AppColors.primary,
                            ),
                            const SizedBox(height: AppSpacing.md),
                            Icon(
                              Icons.auto_awesome,
                              size: 36,
                              color: AppColors.primary.withValues(alpha: 0.6),
                            ),
                          ],
                        ),
                      ),
                      ..._fireworks
                          .where((fw) => !fw.isExpired)
                          .map(_buildFirework),
                    ],
                  ),
                ),
              ),
            ] else ...[
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) {
                  if (!mounted) return;
                  HapticFeedback.lightImpact();
                  setState(() {
                    _tapCount++;
                    _spawnFirework(details.localPosition);
                  });
                  _pulseController.forward(from: 0.0);
                },
                child: SizedBox(
                  height: stageSize,
                  width: stageSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Layered aura (3 gradient layers)
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          return _AuraHalo(
                            size: stageSize,
                            t: _pulseController.value,
                            primary: AppColors.gold,
                            secondary: AppColors.primary,
                            tertiary: const Color(0xFF80DEEA),
                          );
                        },
                      ),

                      // Rotating magical ring
                      AnimatedBuilder(
                        animation: _rotationController,
                        builder: (context, child) {
                          final ringSize = stageSize * 0.80;
                          return Transform.rotate(
                            angle: _rotationController.value * 2 * pi,
                            child: Container(
                              width: ringSize,
                              height: ringSize,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppColors.gold.withValues(alpha: 0.28),
                                  width: 2,
                                ),
                                gradient: SweepGradient(
                                  colors: [
                                    AppColors.gold.withValues(alpha: 0.0),
                                    AppColors.gold.withValues(alpha: 0.55),
                                    AppColors.gold.withValues(alpha: 0.0),
                                  ],
                                  stops: const [0.0, 0.5, 1.0],
                                ),
                              ),
                            ),
                          );
                        },
                      ),

                      // Central "magic loom" weaving animation
                      AnimatedBuilder(
                        animation: Listenable.merge(
                            [_weaveController, _pulseController]),
                        builder: (context, child) {
                          final loomSize = stageSize * 0.60;
                          final pulse = _pulseController.value;
                          return Transform.scale(
                            scale: 0.98 + (pulse * 0.04),
                            child: CustomPaint(
                              size: Size.square(loomSize),
                              painter: _MagicLoomPainter(
                                phase: _weaveController.value,
                                glow: AppColors.gold,
                                accent: AppColors.primary,
                              ),
                            ),
                          );
                        },
                      ),

                      // Center sigil
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          final pulse = _pulseController.value;
                          final sigilSize = stageSize * 0.34;
                          return Transform.scale(
                            scale: 1.0 + (pulse * 0.08),
                            child: Container(
                              width: sigilSize,
                              height: sigilSize,
                              decoration: BoxDecoration(
                                color:
                                    AppColors.primary.withValues(alpha: 0.08),
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.30 * pulse),
                                    blurRadius: 20 * pulse,
                                    spreadRadius: 5 * pulse,
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.auto_awesome,
                                size: 36,
                                color: AppColors.primary,
                              ),
                            ),
                          );
                        },
                      ),

                      // Orbiting sparkles (respects particle prefs + intensity)
                      if (particles)
                        ..._sparkles.take(particleCount).map((sparkle) {
                          return _AnimatedSparkle(
                            controller: _rotationController,
                            twinkleController: _weaveController,
                            sparkle: sparkle,
                          );
                        }),

                      // Mini-game: drifting tap targets
                      ..._tapTargets.where((t) => !t.isExpired).map((target) {
                        final age = target.ageMs;
                        final ttl = target.ttlMs;
                        // Fade in over 300ms, fade out over last 400ms
                        final opacity = age < 300
                            ? (age / 300.0).clamp(0.0, 1.0)
                            : age > ttl - 400
                                ? ((ttl - age) / 400.0).clamp(0.0, 1.0)
                                : 1.0;
                        return Positioned(
                          left: target.x * stageSize - 22,
                          top: target.y * stageSize - 22,
                          child: GestureDetector(
                            onTap: () {
                              if (!mounted) return;
                              setState(() {
                                _tapTargets.remove(target);
                                _tapCount++;
                                _spawnFirework(Offset(
                                  target.x * stageSize,
                                  target.y * stageSize,
                                ));
                              });
                            },
                            child: Opacity(
                              opacity: opacity,
                              child: TweenAnimationBuilder<double>(
                                key: ValueKey(target.born),
                                tween: Tween(begin: 0.8, end: 1.2),
                                duration: const Duration(milliseconds: 700),
                                curve: Curves.easeInOut,
                                builder: (_, scale, __) => Transform.scale(
                                  scale: scale,
                                  child: Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: AppColors.gold
                                          .withValues(alpha: 0.18),
                                      border: Border.all(
                                        color: AppColors.gold
                                            .withValues(alpha: 0.75),
                                        width: 2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppColors.gold
                                              .withValues(alpha: 0.45),
                                          blurRadius: 10,
                                        ),
                                      ],
                                    ),
                                    child: const Center(
                                      child: Icon(
                                        Icons.auto_awesome,
                                        color: AppColors.gold,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),

                      // Firework bursts (rendered on top so they read clearly)
                      ..._fireworks
                          .where((fw) => !fw.isExpired)
                          .map(_buildFirework),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Text(
              widget.status,
              textAlign: TextAlign.center,
              // Gold, not the brand purple: this sits on the view's own dark
              // purple card, where purple text was close to unreadable.
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: AppColors.gold,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'Quicksand',
                  ),
            ),
            const SizedBox(height: 4),
            AnimatedOpacity(
              opacity: _elapsedSeconds >= 10 ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 600),
              child: Text(
                _elapsedSeconds >= 90
                    ? 'Still writing — a good story can take a couple of minutes ✨'
                    : '${_elapsedSeconds}s',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: _elapsedSeconds >= 90 ? 12 : 11,
                  color:
                      _elapsedSeconds >= 90 ? AppColors.gold : Colors.white38,
                  fontStyle: _elapsedSeconds >= 90
                      ? FontStyle.italic
                      : FontStyle.normal,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (widget.showRiddles && !widget.isSproutBand)
              const WaitingRiddleCard()
            else
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 54),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.36),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.58),
                    width: 1,
                  ),
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 650),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) {
                    return FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.08),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    );
                  },
                  child: Center(
                    child: Text(
                      _phaseMessages[_messageIndex],
                      key: ValueKey<int>(_messageIndex),
                      textAlign: TextAlign.center,
                      softWrap: true,
                      maxLines: 3,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Colors.white70,
                            fontStyle: FontStyle.italic,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ),
              ),
            // ── Streaming story preview (PERF-01) ─────────────────────────
            if (!widget.isSproutBand &&
                (widget.partialText?.trim().isNotEmpty ?? false)) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildPartialStoryPreview(widget.partialText!.trim()),
            ],
            // ── Adventure progress steps ──────────────────────────────────
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: List.generate(_adventureSteps.length, (i) {
                final done = i < _stepIndex;
                final active = i == _stepIndex;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      width: active ? 14 : 10,
                      height: active ? 14 : 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done || active
                            ? AppColors.gold
                            : Colors.white.withValues(alpha: 0.3),
                        boxShadow: active
                            ? [
                                BoxShadow(
                                    color:
                                        AppColors.gold.withValues(alpha: 0.7),
                                    blurRadius: 8)
                              ]
                            : [],
                      ),
                      child: done
                          ? const Icon(Icons.check,
                              size: 8, color: Colors.black)
                          : null,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _adventureSteps[i],
                      style: TextStyle(
                        fontSize: 9,
                        color: active
                            ? AppColors.gold
                            : done
                                ? Colors.white.withValues(alpha: 0.7)
                                : Colors.white.withValues(alpha: 0.35),
                        fontWeight:
                            active ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ],
                );
              }),
            ),
            if (_tapCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: Text(
                    _tapCount == 1
                        ? '✨ 1 sparkle!'
                        : _tapCount < 5
                            ? '✨ $_tapCount sparkles!'
                            : _tapCount < 10
                                ? '🌟 $_tapCount sparkles! Keep going!'
                                : _tapCount < 20
                                    ? '💫 $_tapCount sparkles! You\'re magic!'
                                    : '🌈 $_tapCount sparkles! You ARE the magic!',
                    key: ValueKey(_tapCount),
                    style: const TextStyle(
                      color: AppColors.gold,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            if (_tapCount == 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  widget.isSproutBand
                      ? 'Tap the stars! 🌟'
                      : 'Catch the sparkles! ✨',
                  style: TextStyle(color: Colors.purple.shade300, fontSize: 12),
                ),
              ),
            if (widget.onCancel != null) ...[
              const SizedBox(height: AppSpacing.md),
              TextButton(
                onPressed: widget.onCancel,
                child: const Text('Cancel'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Sprout-specific loading UI: bouncing companion centered on a tappable
  /// star-catcher stage, with the 5-star constellation countdown below.
  Widget _buildSproutLoadingContent() {
    final screenWidth = MediaQuery.of(context).size.width;
    final stageSize = (screenWidth * 0.62).clamp(220.0, 280.0);
    const targetSize = 80.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            if (!mounted) return;
            HapticFeedback.lightImpact();
            setState(() {
              _tapCount++;
              _spawnFirework(details.localPosition);
            });
          },
          child: SizedBox(
            height: stageSize,
            width: stageSize,
            // Repaints every frame (the rotation controller loops forever) so
            // drifting stars glide smoothly between the 100ms spawn ticks.
            child: AnimatedBuilder(
              animation: _rotationController,
              builder: (context, _) => Stack(
                alignment: Alignment.center,
                children: [
                  // Drifting tap-target stars — built first so they render
                  // behind the companion: a star crossing the stage slides
                  // behind the robin rather than piling up on top of it.
                  ..._tapTargets.where((t) => !t.isExpired).map((target) {
                    final age = target.ageMs;
                    final ttl = target.ttlMs;
                    final opacity = age < 300
                        ? (age / 300.0).clamp(0.0, 1.0)
                        : age > ttl - 400
                            ? ((ttl - age) / 400.0).clamp(0.0, 1.0)
                            : 1.0;
                    return Positioned(
                      left: target.driftX * stageSize - targetSize / 2,
                      top: target.y * stageSize - targetSize / 2,
                      child: GestureDetector(
                        onTap: () {
                          if (!mounted) return;
                          HapticFeedback.lightImpact();
                          setState(() {
                            _tapTargets.remove(target);
                            _tapCount++;
                            _spawnFirework(Offset(
                              target.driftX * stageSize,
                              target.y * stageSize,
                            ));
                          });
                        },
                        child: Opacity(
                          opacity: opacity,
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(target.born),
                            tween: Tween(begin: 0.85, end: 1.15),
                            duration: const Duration(milliseconds: 850),
                            curve: Curves.easeInOut,
                            builder: (_, scale, __) => Transform.scale(
                              scale: scale,
                              child: AnimatedBuilder(
                                animation: Listenable.merge(
                                    [_pulseController, _rotationController]),
                                builder: (context, _) {
                                  final pulse = _pulseController.value;
                                  final rotation = _rotationController.value *
                                          2 *
                                          pi *
                                          0.25 +
                                      target.spawnRotation;
                                  final haloSize =
                                      targetSize * (0.95 + 0.20 * pulse);
                                  return SizedBox(
                                    width: targetSize,
                                    height: targetSize,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Container(
                                          width: haloSize,
                                          height: haloSize,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: RadialGradient(
                                              colors: [
                                                AppColors.gold.withValues(
                                                    alpha: 0.22 + 0.20 * pulse),
                                                AppColors.gold
                                                    .withValues(alpha: 0.0),
                                              ],
                                              stops: const [0.0, 1.0],
                                            ),
                                          ),
                                        ),
                                        Transform.rotate(
                                          angle: rotation,
                                          child: Stack(
                                            alignment: Alignment.center,
                                            children: [
                                              Icon(
                                                Icons.star_rounded,
                                                size: targetSize * 0.95,
                                                color: AppColors.gold
                                                    .withValues(alpha: 0.40),
                                              ),
                                              const Icon(
                                                Icons.star_rounded,
                                                size: 56,
                                                color: AppColors.gold,
                                              ),
                                              Icon(
                                                Icons.star_rounded,
                                                size: 28,
                                                color: Colors.white
                                                    .withValues(alpha: 0.92),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),

                  // Bouncing companion — centerpiece of the stage, drawn
                  // after the stars so it always stays clear on top.
                  if (_bounceController != null)
                    AnimatedBuilder(
                      animation: _bounceController!,
                      builder: (context, _) {
                        final hop = -18.0 * _bounceController!.value;
                        return Transform.translate(
                          offset: Offset(0, hop),
                          child: ClipOval(
                            child: SizedBox(
                              width: 110,
                              height: 110,
                              child: widget.companionImagePath != null
                                  ? _loadCompanionImage(
                                      widget.companionImagePath!)
                                  : const ColoredBox(
                                      color: Color(0xFF3A1060),
                                      child: Icon(Icons.auto_awesome,
                                          size: 64, color: Color(0xFF9E6CFF)),
                                    ),
                            ),
                          ),
                        );
                      },
                    )
                  else
                    const Icon(Icons.auto_awesome,
                        size: 64, color: Color(0xFF9E6CFF)),

                  // Firework bursts — sparkle particles radiate outward,
                  // clearly distinct from the idle star shape so kids never
                  // confuse a celebration for a new tappable target.
                  ..._fireworks
                      .where((fw) => !fw.isExpired)
                      .map(_buildFirework),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // 5-star constellation countdown
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: List.generate(5, (i) {
            final isLit = i < _starsLit;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                child: Icon(
                  isLit ? Icons.star_rounded : Icons.star_outline_rounded,
                  key: ValueKey(isLit),
                  size: 36,
                  color:
                      isLit ? const Color(0xFFFFD700) : const Color(0xFFB0A0CC),
                  shadows: isLit
                      ? [
                          const Shadow(
                            color: Color(0xFFFFD700),
                            blurRadius: 12,
                          )
                        ]
                      : null,
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _loadCompanionImage(String path) {
    if (path.startsWith('assets/')) {
      return SafeAssetImage(path,
          fit: BoxFit.cover,
          placeholder: const Icon(Icons.auto_awesome,
              size: 64, color: Color(0xFF9E6CFF)));
    }
    if (path.startsWith('http')) {
      return Image.network(path,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const Icon(Icons.auto_awesome,
              size: 64, color: Color(0xFF9E6CFF)));
    }
    return const Icon(Icons.auto_awesome, size: 64, color: Color(0xFF9E6CFF));
  }
}

class _Sparkle {
  final double angle;
  final double distance;
  final double size;
  final double speed;
  final double twinklePhase;
  final double twinkleSpeed;
  final double driftPhase;
  final double driftSpeed;

  _Sparkle({
    required this.angle,
    required this.distance,
    required this.size,
    required this.speed,
    required this.twinklePhase,
    required this.twinkleSpeed,
    required this.driftPhase,
    required this.driftSpeed,
  });
}

class _AnimatedSparkle extends StatelessWidget {
  final AnimationController controller;
  final AnimationController twinkleController;
  final _Sparkle sparkle;

  const _AnimatedSparkle({
    required this.controller,
    required this.twinkleController,
    required this.sparkle,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller, twinkleController]),
      builder: (context, child) {
        final orbitAngle =
            sparkle.angle + (controller.value * 2 * pi * sparkle.speed);
        final drift = 1.0 +
            (0.07 *
                sin((controller.value * 2 * pi * sparkle.driftSpeed) +
                    sparkle.driftPhase));
        final dx = cos(orbitAngle) * sparkle.distance * drift;
        final dy = sin(orbitAngle) * sparkle.distance * drift;

        final tw = 0.5 +
            0.5 *
                sin((twinkleController.value * 2 * pi * sparkle.twinkleSpeed) +
                    sparkle.twinklePhase);
        final opacity = (0.18 + (0.82 * tw)).clamp(0.0, 1.0);
        final s = sparkle.size * (0.80 + (0.45 * tw));

        return Transform.translate(
          offset: Offset(dx, dy),
          child: Opacity(
            opacity: opacity,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  Icons.auto_awesome,
                  color: AppColors.gold.withValues(alpha: 0.45),
                  size: s * 1.55,
                ),
                Icon(
                  Icons.star_rounded,
                  color: Colors.white.withValues(alpha: 0.85),
                  size: s,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AuraHalo extends StatelessWidget {
  final double size;
  final double t;
  final Color primary;
  final Color secondary;
  final Color tertiary;

  const _AuraHalo({
    required this.size,
    required this.t,
    required this.primary,
    required this.secondary,
    required this.tertiary,
  });

  @override
  Widget build(BuildContext context) {
    final s1 = size * (0.95 + (0.04 * t));
    final s2 = size * (0.78 + (0.03 * (1 - t)));
    final s3 = size * (0.62 + (0.02 * t));

    return Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: s1,
          height: s1,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                tertiary.withValues(alpha: 0.0),
                tertiary.withValues(alpha: 0.10 + (0.06 * t)),
                Colors.transparent,
              ],
              stops: const [0.0, 0.65, 1.0],
            ),
          ),
        ),
        Container(
          width: s2,
          height: s2,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                secondary.withValues(alpha: 0.12 + (0.06 * t)),
                primary.withValues(alpha: 0.10 + (0.08 * t)),
                Colors.transparent,
              ],
              stops: const [0.0, 0.55, 1.0],
            ),
          ),
        ),
        Container(
          width: s3,
          height: s3,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                primary.withValues(alpha: 0.16 + (0.08 * t)),
                Colors.white.withValues(alpha: 0.06 + (0.04 * t)),
                Colors.transparent,
              ],
              stops: const [0.0, 0.6, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}

class _MagicLoomPainter extends CustomPainter {
  final double phase; // 0..1
  final Color glow;
  final Color accent;

  _MagicLoomPainter({
    required this.phase,
    required this.glow,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.46;

    // Soft glow backplate
    final back = Paint()
      ..color = glow.withValues(alpha: 0.18)
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18);
    canvas.drawCircle(center, r * 0.92, back);

    // Loom frame ring
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.05).clamp(3.0, 7.0)
      ..shader = SweepGradient(
        colors: [
          glow.withValues(alpha: 0.0),
          glow.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.25),
          glow.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.45, 0.65, 1.0],
        transform: GradientRotation(phase * 2 * pi),
      ).createShader(Rect.fromCircle(center: center, radius: r));
    canvas.drawCircle(center, r, ring);

    // Warp threads (vertical)
    final warpPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (size.width * 0.012).clamp(1.0, 2.4)
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.0),
          accent.withValues(alpha: 0.35),
          Colors.white.withValues(alpha: 0.25),
          accent.withValues(alpha: 0.25),
          accent.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.18, 0.5, 0.82, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r));

    final left = center.dx - (r * 0.72);
    final right = center.dx + (r * 0.72);
    final top = center.dy - (r * 0.70);
    final bottom = center.dy + (r * 0.70);

    const threadCount = 9;
    for (int i = 0; i < threadCount; i++) {
      final x = left + (i / (threadCount - 1)) * (right - left);
      final wobble = 1.0 + 0.03 * sin((phase * 2 * pi) + i * 0.7);
      canvas.drawLine(Offset(x, top), Offset(x, bottom * wobble), warpPaint);
    }

    // Weft thread (horizontal wave moving downward)
    final weftY = top + (phase * (bottom - top));
    final weft = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (size.width * 0.020).clamp(1.4, 3.2)
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          glow.withValues(alpha: 0.0),
          glow.withValues(alpha: 0.65),
          Colors.white.withValues(alpha: 0.5),
          glow.withValues(alpha: 0.65),
          glow.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
      ).createShader(Rect.fromLTWH(left, weftY - 20, right - left, 40));

    final path = Path();
    const segments = 18;
    for (int i = 0; i <= segments; i++) {
      final t = i / segments;
      final x = left + t * (right - left);
      final wave = sin((t * 2 * pi * 2) + (phase * 2 * pi * 1.3)) * (r * 0.08);
      final y = weftY + wave;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, weft);

    // Small glints on the ring
    final glint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..style = PaintingStyle.fill
      ..blendMode = BlendMode.plus;
    final a1 = (phase * 2 * pi);
    final a2 = a1 + pi * 0.78;
    canvas.drawCircle(center + Offset(cos(a1), sin(a1)) * r,
        (size.width * 0.02).clamp(1.2, 3.0), glint);
    canvas.drawCircle(center + Offset(cos(a2), sin(a2)) * r,
        (size.width * 0.015).clamp(1.0, 2.6), glint);
  }

  @override
  bool shouldRepaint(covariant _MagicLoomPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.glow != glow ||
        oldDelegate.accent != accent;
  }
}

/// A drifting sparkle target that the user can tap to earn points.
/// Position is expressed as fractions of the stage area (0..1).
class _TapTarget {
  final double x; // spawn x, as a fraction of the stage (0..1)
  final double y; // y, as a fraction of the stage (0..1)
  final double vx; // horizontal drift, stage-fractions per second
  final DateTime born;
  final int ttlMs; // How long before auto-expiry (ms)
  final double spawnRotation; // 0..2π — varies the idle-star starting angle

  _TapTarget({
    required this.x,
    required this.y,
    this.vx = 0.0,
    required this.born,
    required this.ttlMs,
    required this.spawnRotation,
  });

  int get ageMs => DateTime.now().difference(born).inMilliseconds;
  bool get isExpired => ageMs >= ttlMs;

  /// Current x after horizontal drift. Equals [x] when [vx] is 0, so the
  /// non-sprout loom view (which spawns stationary targets) is unaffected.
  double get driftX => x + vx * (ageMs / 1000.0);
}

/// A celebration burst spawned at a tap point. Holds pre-randomized particle
/// trajectories so each firework is shaped consistently across rebuilds.
class _Firework {
  final Offset position;
  final DateTime born;
  final List<_FireworkParticle> particles;

  static const int lifetimeMs = 800;

  _Firework({
    required this.position,
    required this.born,
    required this.particles,
  });

  int get ageMs => DateTime.now().difference(born).inMilliseconds;
  bool get isExpired => ageMs >= lifetimeMs;
}

class _FireworkParticle {
  final double angle; // radians, direction of travel
  final double distance; // peak travel distance in px
  final Color color;
  final double size; // sparkle radius at peak

  _FireworkParticle({
    required this.angle,
    required this.distance,
    required this.color,
    required this.size,
  });
}

class _FireworkPainter extends CustomPainter {
  final double progress; // 0..1
  final List<_FireworkParticle> particles;

  _FireworkPainter({required this.progress, required this.particles});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final eased = Curves.easeOutCubic.transform(progress);
    const fadeStart = 0.55;
    final opacity = progress < fadeStart
        ? 1.0
        : (1.0 - (progress - fadeStart) / (1.0 - fadeStart)).clamp(0.0, 1.0);

    for (final p in particles) {
      final gravity = progress * progress * 14.0;
      final dx = cos(p.angle) * p.distance * eased;
      final dy = sin(p.angle) * p.distance * eased + gravity;
      final pos = center + Offset(dx, dy);

      // Streak from ~55% behind current pos to current pos so each spark
      // reads as a moving sparkle, not a static dot.
      const tailFrac = 0.55;
      final tailEased = eased * tailFrac;
      final tailGravity = gravity * tailFrac * tailFrac;
      final tail = center +
          Offset(
            cos(p.angle) * p.distance * tailEased,
            sin(p.angle) * p.distance * tailEased + tailGravity,
          );
      canvas.drawLine(
        tail,
        pos,
        Paint()
          ..color = p.color.withValues(alpha: 0.45 * opacity)
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );

      _drawSparkle(
          canvas, pos, p.size * (1.0 - 0.35 * progress), p.color, opacity);
    }
  }

  /// Four-point sparkle (rounded diamond cross) — visually distinct from the
  /// solid star icon used for tap targets.
  void _drawSparkle(
      Canvas canvas, Offset c, double r, Color color, double alpha) {
    if (r <= 0) return;
    final r2 = r * 0.32;
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..lineTo(c.dx + r2, c.dy - r2)
      ..lineTo(c.dx + r, c.dy)
      ..lineTo(c.dx + r2, c.dy + r2)
      ..lineTo(c.dx, c.dy + r)
      ..lineTo(c.dx - r2, c.dy + r2)
      ..lineTo(c.dx - r, c.dy)
      ..lineTo(c.dx - r2, c.dy - r2)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: alpha * 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: alpha));
  }

  @override
  bool shouldRepaint(covariant _FireworkPainter old) =>
      old.progress != progress || old.particles != particles;
}
