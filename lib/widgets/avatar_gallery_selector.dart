import 'package:story_weaver_app/theme/app_theme.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import '../models/generated_avatar.dart';
import '../premium_upgrade_screen.dart';
import '../services/api_service_manager.dart';
import '../services/avatar_service.dart';
import '../theme/age_band_theme.dart';
import '../ui/widgets/magical_avatar.dart';
import '../utils/motion_utils.dart';
import 'avatar_tweak_panel.dart';
import 'breathing_avatar.dart';

const int _kBatchSize = 12;

/// Avatar Gallery Selector - Shows pre-made curated avatar options
class AvatarGallerySelector extends StatefulWidget {
  final Function(GeneratedAvatar) onAvatarSelected;
  final VoidCallback onCancel;

  /// Whether the current user has premium access (enables hair/eye tweak).
  final bool isPremium;

  /// Called when the user taps the "Create a custom avatar that looks like
  /// me!" banner AND they already have premium access. The parent should
  /// dismiss the gallery and route to the custom-avatar wizard. When null
  /// (or when the user is not yet premium), tapping the banner shows the
  /// Premium upsell instead.
  final VoidCallback? onCreateCustomAvatar;

  const AvatarGallerySelector({
    super.key,
    required this.onAvatarSelected,
    required this.onCancel,
    this.isPremium = false,
    this.onCreateCustomAvatar,
  });

  @override
  State<AvatarGallerySelector> createState() => _AvatarGallerySelectorState();
}

class _AvatarGallerySelectorState extends State<AvatarGallerySelector> {
  final AvatarService _avatarService = AvatarService();
  final _rng = Random();

  /// Full filtered pool
  List<String> _pool = [];

  /// Current displayed batch
  List<String> _batch = [];

  /// Tracks which pool indices have been shown this round
  List<int> _remaining = [];

  bool _isLoading = true;
  String? _selectedAvatarPath;

  /// Mirrors widget.isPremium initially, but is refreshed live after the
  /// Premium upsell closes so the "Create a custom avatar that looks
  /// like me!" banner can route the user straight into the custom-avatar
  /// flow on their next tap instead of bouncing them back to the upsell.
  late bool _isPremium = widget.isPremium;

  @override
  void initState() {
    super.initState();
    _initializeService();
  }

  Future<void> _refreshPremiumStatus() async {
    final premium = await ApiServiceManager.hasPremiumAccess();
    if (!mounted) return;
    if (premium != _isPremium) setState(() => _isPremium = premium);
  }

  Future<void> _initializeService() async {
    try {
      await _avatarService.initialize();
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        _refreshPool();
      }
    } catch (e) {
      debugPrint('AvatarGallerySelector: Failed to initialize: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _refreshPool() {
    _pool = _avatarService.getCuratedAvatars();
    _remaining = List.generate(_pool.length, (i) => i);
    _remaining.shuffle(_rng);
    _nextBatch();
  }

  void _nextBatch() {
    if (_remaining.isEmpty) {
      // Seen everything — reshuffle for another round
      _remaining = List.generate(_pool.length, (i) => i);
      _remaining.shuffle(_rng);
    }
    final take =
        _remaining.length < _kBatchSize ? _remaining.length : _kBatchSize;
    final indices = _remaining.sublist(0, take);
    _remaining = _remaining.sublist(take);
    final newBatch = indices.map((i) => _pool[i]).toList();
    setState(() {
      _batch = newBatch;
    });
    // Precache all images in the new batch so they appear simultaneously
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final path in newBatch) {
        precacheImage(AssetImage(path), context);
      }
    });
  }

  void _selectAvatar(String assetPath) {
    // Long-press path: show the AvatarTweakPanel; don't fire onAvatarSelected.
    setState(() => _selectedAvatarPath = assetPath);
  }

  void _confirmAvatar(String imageData) {
    final avatarId = imageData.startsWith('assets/')
        ? imageData.split('/').last.split('.').first
        : 'tweaked_${DateTime.now().millisecondsSinceEpoch}';
    widget.onAvatarSelected(GeneratedAvatar(
      id: avatarId,
      imageBase64: imageData,
      seed: avatarId,
      style: 'pixar',
      attributes: const {},
      generatedAt: DateTime.now(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_selectedAvatarPath != null) {
      return Dialog(
        backgroundColor: Colors.transparent,
        child: AvatarTweakPanel(
          // Use the live, refreshed premium flag — not the stale mount-time
          // widget.isPremium — so a key entered earlier in this session
          // (e.g. via the banner upsell) is already reflected here.
          isPremium: _isPremium,
          assetPath: _selectedAvatarPath!,
          onConfirm: (imageData) {
            _confirmAvatar(imageData);
          },
          onBack: () {
            setState(() => _selectedAvatarPath = null);
            // MT-069(a): the tweak panel has its own Premium CTA. If the user
            // subscribed inside the panel, re-check premium on return so the
            // gallery's custom-avatar banner reflects the now-unlocked state
            // instead of re-showing the upsell.
            _refreshPremiumStatus();
          },
        ),
      );
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 800),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF2C1B47), Color(0xFF5C3A84), Color(0xFF4A2F72)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(52),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          children: [
            _buildHeader(),
            _buildGrid(),
            _buildShuffleFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFFFC44D), Color(0xFFFF9F43)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome, color: Color(0xFF3B2363), size: 28),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Choose Your Look',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: Color(0xFF3B2363),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: widget.onCancel,
            icon: const Icon(Icons.close, color: Color(0xFF3B2363)),
          ),
        ],
      ),
    );
  }

  Widget _buildGrid() {
    if (_isLoading) {
      return const Expanded(
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_pool.isEmpty) {
      return Expanded(
        child: Center(
          child: Text(
            'No characters found.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withAlpha(230), fontSize: 16),
          ),
        ),
      );
    }
    return Expanded(
      child: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            colors: [Color(0x447E57C2), Color(0x002C1B47)],
            radius: 1.2,
            center: Alignment(-0.2, -0.8),
          ),
        ),
        child: LayoutBuilder(builder: (context, constraints) {
          final cols = constraints.maxWidth >= 820
              ? 4
              : constraints.maxWidth >= 560
                  ? 3
                  : 2;
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 1.0,
            ),
            itemCount: _batch.length,
            itemBuilder: (context, index) {
              final assetPath = _batch[index];
              final isSelected = _selectedAvatarPath == assetPath;
              final isSprout =
                  Theme.of(context).extension<AgeBandThemeData>()?.band ==
                      AgeBand.sprout;
              return LayoutBuilder(builder: (context, cellConstraints) {
                final avatarSize = cellConstraints.maxWidth;
                final avatar = MagicalAvatar(
                  assetPath: assetPath,
                  size: avatarSize,
                  borderWidth: isSelected ? 4 : 0,
                  glowColor:
                      isSelected ? const Color(0xFFFFC44D) : Colors.transparent,
                  enableParticles: isSelected,
                );
                // For Sprout band, unselected thumbnails breathe with staggered
                // phase offsets so they feel alive, not static.
                final child = isSprout &&
                        !isSelected &&
                        !MotionPrefs.reduceMotion(context)
                    ? BreathingAvatar(
                        period:
                            Duration(milliseconds: 2800 + (index % 6) * 400),
                        minScale: 0.97,
                        maxScale: 1.03,
                        glowColor: Colors.amber.withAlpha(38),
                        child: avatar,
                      )
                    : avatar;
                return Semantics(
                  button: true,
                  selected: isSelected,
                  label: 'Avatar option ${index + 1}',
                  child: GestureDetector(
                    // A tap picks the face. Long-press opens the tweak panel
                    // (Use this look / Premium customise).
                    onTap: () => _confirmAvatar(assetPath),
                    onLongPress: () => _selectAvatar(assetPath),
                    child: child,
                  ),
                );
              });
            },
          );
        }),
      ),
    );
  }

  Widget _buildShuffleFooter() {
    if (_isLoading || _pool.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
      child: Column(
        children: [
          // Wrap, not Row: beside the Shuffle button the count had barely
          // 40px on a 320px phone and broke mid-word ("150 char/acters t…").
          // It now sits on its own line when there isn't room alongside.
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              Text(
                '${_pool.length} characters to discover',
                style: TextStyle(
                  color: Colors.white.withAlpha(153),
                  fontSize: 12,
                ),
              ),
              ElevatedButton.icon(
                onPressed: _nextBatch,
                icon: const Text('🎲', style: TextStyle(fontSize: 18)),
                label: const Text(
                  'Shuffle!',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7E57C2),
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                  elevation: 4,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Custom avatar upsell — shown to all users as a teaser.
          // When premium is already unlocked, tapping routes straight into
          // the custom-avatar flow (if the parent provided a callback)
          // instead of re-showing the Premium upsell.
          GestureDetector(
            onTap: () => _handleCustomAvatarTap(context),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFFD700), Color(0xFFFF9F43)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFFFD700).withAlpha(80),
                    blurRadius: 8,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Row(
                children: [
                  const Text('✨', style: TextStyle(fontSize: 16)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: const Text(
                      'Create a custom avatar that looks like me!',
                      style: TextStyle(
                        color: Color(0xFF3B2363),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                      // Wraps rather than ellipsising: on a 320-360px phone a
                      // single line truncates to "Create a custom avatar
                      // that…", hiding what the button actually does.
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _handleCustomAvatarTap(BuildContext context) {
    // Already premium and parent gave us a route → skip the upsell entirely.
    if (_isPremium && widget.onCreateCustomAvatar != null) {
      widget.onCreateCustomAvatar!();
      return;
    }
    _showCustomAvatarGate(context);
  }

  void _showCustomAvatarGate(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Text('✨', style: TextStyle(fontSize: 28)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Create YOUR Avatar',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Imagine an AI-generated portrait of your child as the hero — not a pre-made character, but THEM.',
              style: TextStyle(fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.gold),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('⭐ Included with Premium:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  SizedBox(height: 4),
                  Text('• Custom AI avatar generation',
                      style: TextStyle(fontSize: 13)),
                  Text('• Story illustrations', style: TextStyle(fontSize: 13)),
                  Text('• Unlimited stories', style: TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Maybe Later'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const PremiumUpgradeScreen(
                    requiredFeature: 'custom_avatar',
                  ),
                  fullscreenDialog: true,
                ),
              );
              // The user may have subscribed while the upsell was open.
              await _refreshPremiumStatus();
              // The user came here intending to make a custom avatar.
              // Now that they have premium, jump straight into that flow
              // rather than making them tap the banner again.
              if (mounted &&
                  _isPremium &&
                  widget.onCreateCustomAvatar != null) {
                widget.onCreateCustomAvatar!();
              }
            },
            icon: const Icon(Icons.star_rounded, size: 16),
            label: const Text('See Premium Plans →'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7E57C2),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
