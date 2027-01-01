// lib/avatar_builder_screen.dart
// Avatar Builder Screen matching React web app features
// Therapeutic design with Sunset Jungle theme

import 'package:flutter/material.dart';
import 'sunset_jungle_theme.dart';
import 'avatar_models.dart';
import 'customizable_avatar_widget.dart';
import 'custom_avatar_screen.dart';
import 'services/progression_service.dart';
import 'theme/app_theme.dart';

class AvatarBuilderScreen extends StatefulWidget {
  final EnhancedCharacter? initialCharacter;
  final bool isEdit;

  const AvatarBuilderScreen({
    super.key,
    this.initialCharacter,
    this.isEdit = false,
  });

  @override
  State<AvatarBuilderScreen> createState() => _AvatarBuilderScreenState();
}

class _AvatarBuilderScreenState extends State<AvatarBuilderScreen> {
  final _progressionService = ProgressionService();
  bool _hasCustomColors = false;
  late TextEditingController _nameController;
  late CharacterAvatar _currentAvatar;

  // Customization options matching React app with additional white/fair tones
  final List<SkinToneOption> _skinTones = [
    const SkinToneOption(
        value: 'PorcelainWhite', label: 'Porcelain', color: Color(0xFFFFF5E6)),
    const SkinToneOption(
        value: 'VeryPale', label: 'Very Pale', color: Color(0xFFFFE8D1)),
    const SkinToneOption(
        value: 'Light', label: 'Light', color: Color(0xFFFFDFC4)),
    const SkinToneOption(
        value: 'Pale', label: 'Pale', color: Color(0xFFF0C8A0)),
    const SkinToneOption(
        value: 'Beige', label: 'Beige', color: Color(0xFFEECBA8)),
    const SkinToneOption(
        value: 'Tanned', label: 'Tanned', color: Color(0xFFE0AC7E)),
    const SkinToneOption(
        value: 'Yellow', label: 'Golden', color: Color(0xFFD49A6A)),
    const SkinToneOption(
        value: 'Brown', label: 'Brown', color: Color(0xFFC68642)),
    const SkinToneOption(
        value: 'DarkBrown', label: 'Dark Brown', color: Color(0xFFA67C52)),
    const SkinToneOption(
        value: 'Black', label: 'Ebony', color: Color(0xFF8D5524)),
    const SkinToneOption(
        value: 'DeepBrown', label: 'Deep Brown', color: Color(0xFF6D4C41)),
    const SkinToneOption(
        value: 'VeryDark', label: 'Deepest', color: Color(0xFF4A2C12)),
  ];

  final List<HairStyleOption> _hairStyles = [
    HairStyleOption('ShortHairShortFlat', 'Short Straight'),
    HairStyleOption('ShortHairShortCurly', 'Short Curly'),
    HairStyleOption('ShortHairShortWaved', 'Short Wavy'),
    HairStyleOption('LongHairStraight', 'Long Straight'),
    HairStyleOption('LongHairCurly', 'Long Curly'),
    HairStyleOption('LongHairBigHair', 'Big Hair'),
    HairStyleOption('LongHairBun', 'Bun'),
    HairStyleOption('LongHairBraids', 'Braids'),
    HairStyleOption('LongHairPonytail', 'Ponytail'),
    HairStyleOption('Hat', 'Hat 🎩'),
    HairStyleOption('Hijab', 'Hijab 🧕'),
  ];

  // Basic hair colors - always available
  final List<HairColorOption> _basicHairColors = [
    const HairColorOption(
        value: 'Platinum', label: 'Platinum', color: Color(0xFFF5F5DC)),
    const HairColorOption(
        value: 'BlondeGolden',
        label: 'Golden Blonde',
        color: Color(0xFFFFD700)),
    const HairColorOption(
        value: 'Blonde', label: 'Honey Blonde', color: Color(0xFFF4D03F)),
    const HairColorOption(
        value: 'Auburn', label: 'Auburn', color: Color(0xFFA04000)),
    const HairColorOption(
        value: 'Brown', label: 'Brown', color: Color(0xFF8B4513)),
    const HairColorOption(
        value: 'Black', label: 'Black', color: Color(0xFF2C3E50)),
    const HairColorOption(
        value: 'Red', label: 'Fiery Red', color: Color(0xFFC0392B)),
    const HairColorOption(
        value: 'SilverGray', label: 'Silver', color: Color(0xFFBDC3C7)),
  ];

  // Special/Custom colors - unlock at 15 stories
  final List<HairColorOption> _specialHairColors = [
    const HairColorOption(
        value: 'PastelPink', label: '✨ Pastel Pink', color: Color(0xFFFF6B9D)),
    const HairColorOption(
        value: 'Blue', label: '✨ Midnight Blue', color: Color(0xFF6495ED)),
    const HairColorOption(
        value: 'Purple', label: '✨ Royal Purple', color: Color(0xFF9B59B6)),
  ];

  final Map<String, List<ClothingOption>> _clothingCategories = {
    'Casual 👕': [
      ClothingOption('Hoodie', 'Hoodie'),
      ClothingOption('ShirtCrewNeck', 'Crew Neck'),
      ClothingOption('ShirtScoopNeck', 'Scoop Neck'),
    ],
    'Sporty ⚽': [
      ClothingOption('CollarSweater', 'Sweater'),
      ClothingOption('Overall', 'Overall'),
    ],
    'Dress 👗': [
      ClothingOption('BlazerShirt', 'Blazer Shirt'),
      ClothingOption('BlazerSweater', 'Blazer Sweater'),
    ],
    'Fancy ✨': [
      ClothingOption('GraphicShirt', 'Graphic Shirt'),
    ],
  };

  String _selectedClothingCategory = 'Casual 👕';

  final List<ClothingColorOption> _clothingColors = [
    const ClothingColorOption(
        value: 'White', label: 'White', color: Color(0xFFFFFFFF)),
    const ClothingColorOption(
        value: 'Black', label: 'Black', color: Color(0xFF2C3E50)),
    const ClothingColorOption(
        value: 'Gray01', label: 'Cool Gray', color: Color(0xFF95A5A6)),
    const ClothingColorOption(
        value: 'Gray02', label: 'Slate', color: Color(0xFF7F8C8D)),
    const ClothingColorOption(
        value: 'Blue01', label: 'Ocean', color: Color(0xFF3498DB)),
    const ClothingColorOption(
        value: 'Blue02', label: 'Sky', color: Color(0xFF5DADE2)),
    const ClothingColorOption(
        value: 'Blue03', label: 'Pastel Blue', color: Color(0xFF85C1E2)),
    const ClothingColorOption(
        value: 'Red', label: 'Red', color: Color(0xFFE74C3C)),
    const ClothingColorOption(
        value: 'PastelRed', label: 'Coral', color: Color(0xFFFF6B6B)),
    const ClothingColorOption(
        value: 'Pink', label: 'Hot Pink', color: Color(0xFFFF69B4)),
    const ClothingColorOption(
        value: 'PastelPink', label: 'Cotton Candy', color: Color(0xFFFFB6D9)),
    const ClothingColorOption(
        value: 'Purple', label: 'Purple', color: Color(0xFF9B59B6)),
    const ClothingColorOption(
        value: 'PastelPurple', label: 'Lavender', color: Color(0xFFC39BD3)),
    const ClothingColorOption(
        value: 'Green01', label: 'Forest', color: Color(0xFF27AE60)),
    const ClothingColorOption(
        value: 'PastelGreen', label: 'Mint', color: Color(0xFF58D68D)),
    const ClothingColorOption(
        value: 'Yellow', label: 'Sunshine', color: Color(0xFFF39C12)),
    const ClothingColorOption(
        value: 'PastelYellow', label: 'Lemon', color: Color(0xFFF4D03F)),
    const ClothingColorOption(
        value: 'Orange', label: 'Sunset', color: Color(0xFFE67E22)),
    const ClothingColorOption(
        value: 'PastelOrange', label: 'Peach', color: Color(0xFFFFB26B)),
    const ClothingColorOption(
        value: 'Brown', label: 'Warm Brown', color: Color(0xFF8B4513)),
    const ClothingColorOption(
        value: 'Heather', label: 'Heather Blue', color: Color(0xFF4DA3FF)),
  ];

  final List<ExpressionOption> _eyeExpressions = [
    ExpressionOption('Happy', 'Happy 😊'),
    ExpressionOption('Dizzy', 'Sad 😢'),
    ExpressionOption('Surprised', 'Surprised 😮'),
    ExpressionOption('Default', 'Calm 😌'),
    ExpressionOption('EyeRoll', 'Brave 💪'),
  ];

  final List<ExpressionOption> _mouthExpressions = [
    ExpressionOption('Smile', 'Smile 😊'),
    ExpressionOption('Concerned', 'Concerned 😟'),
    ExpressionOption('Default', 'Neutral 😐'),
    ExpressionOption('Twinkle', 'Excited 🤩'),
    ExpressionOption('Serious', 'Serious 😠'),
  ];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.initialCharacter?.name ?? '',
    );
    _currentAvatar =
        widget.initialCharacter?.avatar ?? CharacterAvatar.defaultAvatar;
    _loadUnlocks();
  }

  Future<void> _loadUnlocks() async {
    final hasCustomColors = await _progressionService.hasAccessToFeature(
      UnlockableFeatures.customColors,
    );

    if (mounted) {
      setState(() {
        _hasCustomColors = hasCustomColors;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _updateAvatar(CharacterAvatar newAvatar) {
    setState(() {
      _currentAvatar = newAvatar;
    });
  }

  void _saveCharacter() {
    final name = _nameController.text.trim();

    if (name.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Avatar saved successfully!'),
          ),
        );
      }
      return;
    }

    final character = EnhancedCharacter(
      id: widget.initialCharacter?.id,
      name: name,
      avatar: _currentAvatar,
      timestamp: DateTime.now(),
    );

    Navigator.of(context).pop(character);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('🌿 '),
            Text(widget.isEdit ? 'Edit Character' : 'Create Character'),
          ],
        ),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: SunsetJungleTheme.headerGradient,
          ),
        ),
      ),
      backgroundColor: SunsetJungleTheme.creamLight,
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Avatar Preview Section
              _buildAvatarPreview(),
              const SizedBox(height: 16),

              // Customization Options
              _buildSkinToneSection(),
              const SizedBox(height: 12),
              _buildHairStyleSection(),
              const SizedBox(height: 12),
              _buildHairColorSection(),
              const SizedBox(height: 12),
              _buildClothingSection(),
              const SizedBox(height: 12),
              _buildClothingColorSection(),
              const SizedBox(height: 12),
              _buildEyeExpressionSection(),
              const SizedBox(height: 12),
              _buildMouthExpressionSection(),
              const SizedBox(height: 16),

              // Save Section
              _buildSaveSection(),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAvatarPreview() {
    return Center(
      child: Column(
        children: [
          Text(
            'Your Avatar',
            style: SunsetJungleTheme.sectionTitleStyle.copyWith(fontSize: 16),
          ),
          const SizedBox(height: 12),
          Container(
            width: 150,
            height: 150,
            decoration: SunsetJungleTheme.avatarCanvasDecoration,
            child: Center(
              child: CustomizableAvatarWidget(
                avatar: _currentAvatar,
                size: 135,
              ),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: () async {
              final result = await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => CustomAvatarScreen(
                    initialName: _nameController.text,
                  ),
                ),
              );
              if (result != null && result is CharacterAvatar) {
                _updateAvatar(result);
              }
            },
            icon: const Icon(Icons.auto_awesome),
            label: const Text('✨ Magic Custom Avatar'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.indigo,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkinToneSection() {
    return _buildOptionGroup(
      title: 'Skin Tone',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: _skinTones.map((tone) {
          final isSelected = _currentAvatar.skinColor == tone.value;
          return _buildColorSwatch(
            color: tone.color,
            isSelected: isSelected,
            label: tone.label,
            onTap: () => _updateAvatar(
              _currentAvatar.copyWith(skinColor: tone.value),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildHairStyleSection() {
    return _buildOptionGroup(
      title: 'Hair Style',
      child: DropdownButtonFormField<String>(
        initialValue: _currentAvatar.hairStyle,
        decoration: SunsetJungleTheme.inputDecoration(),
        items: _hairStyles.map((style) {
          return DropdownMenuItem(
            value: style.value,
            child: Text(style.label),
          );
        }).toList(),
        onChanged: (value) {
          if (value != null) {
            _updateAvatar(_currentAvatar.copyWith(hairStyle: value));
          }
        },
      ),
    );
  }

  Widget _buildHairColorSection() {
    final allColors = [
      ..._basicHairColors,
      ..._specialHairColors,
    ];

    return _buildOptionGroup(
      title: 'Hair Color',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: allColors.map((color) {
          final isSpecial = _specialHairColors.contains(color);
          final isLocked = isSpecial && !_hasCustomColors;
          final isSelected = _currentAvatar.hairColor == color.value;

          return _buildColorSwatch(
            color: isLocked ? Colors.grey.shade300 : color.color,
            isSelected: isSelected,
            label: color.label,
            isLocked: isLocked,
            onTap: isLocked ? () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Unlock special colors at 15 stories!'),
                  backgroundColor: AppColors.warningDeep,
                  duration: Duration(seconds: 3),
                ),
              );
            } : () => _updateAvatar(
              _currentAvatar.copyWith(hairColor: color.value),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildClothingSection() {
    final currentCategory = _clothingCategories[_selectedClothingCategory]!;

    return _buildOptionGroup(
      title: 'Clothing Style',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Category buttons
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _clothingCategories.keys.map((category) {
              final isSelected = _selectedClothingCategory == category;
              return OutlinedButton(
                onPressed: () {
                  setState(() {
                    _selectedClothingCategory = category;
                  });
                },
                style: isSelected
                    ? ElevatedButton.styleFrom(
                        backgroundColor: SunsetJungleTheme.sunsetCoral,
                        foregroundColor: SunsetJungleTheme.creamLight,
                        side: BorderSide.none,
                      )
                    : SunsetJungleTheme.outlinedButtonStyle,
                child: Text(category),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          // Clothing dropdown
          DropdownButtonFormField<String>(
            initialValue: _currentAvatar.clothingStyle,
            decoration: SunsetJungleTheme.inputDecoration(),
            items: currentCategory.map((item) {
              return DropdownMenuItem(
                value: item.value,
                child: Text(item.label),
              );
            }).toList(),
            onChanged: (value) {
              if (value != null) {
                _updateAvatar(_currentAvatar.copyWith(clothingStyle: value));
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildClothingColorSection() {
    return _buildOptionGroup(
      title: 'Clothing Color',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: _clothingColors.map((color) {
          final isSelected = _currentAvatar.clothingColor == color.value;
          return _buildColorSwatch(
            color: color.color,
            isSelected: isSelected,
            label: color.label,
            onTap: () => _updateAvatar(
              _currentAvatar.copyWith(clothingColor: color.value),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildEyeExpressionSection() {
    return _buildOptionGroup(
      title: 'Eyes Expression',
      child: DropdownButtonFormField<String>(
        initialValue: _currentAvatar.eyeType,
        decoration: SunsetJungleTheme.inputDecoration(),
        items: _eyeExpressions.map((expr) {
          return DropdownMenuItem(
            value: expr.value,
            child: Text(expr.label),
          );
        }).toList(),
        onChanged: (value) {
          if (value != null) {
            _updateAvatar(_currentAvatar.copyWith(eyeType: value));
          }
        },
      ),
    );
  }

  Widget _buildMouthExpressionSection() {
    return _buildOptionGroup(
      title: 'Mouth Expression',
      child: DropdownButtonFormField<String>(
        initialValue: _currentAvatar.mouthType,
        decoration: SunsetJungleTheme.inputDecoration(),
        items: _mouthExpressions.map((expr) {
          return DropdownMenuItem(
            value: expr.value,
            child: Text(expr.label),
          );
        }).toList(),
        onChanged: (value) {
          if (value != null) {
            _updateAvatar(_currentAvatar.copyWith(mouthType: value));
          }
        },
      ),
    );
  }

  Widget _buildSaveSection() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: SunsetJungleTheme.saveSectionDecoration,
      child: Column(
        children: [
          Semantics(
            label: 'Character Name',
            textField: true,
            child: TextField(
              controller: _nameController,
              decoration: SunsetJungleTheme.inputDecoration(
                hintText: 'Enter character name...',
                labelText: 'Character Name',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Quicksand',
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: SunsetJungleTheme.jungleForest,
              ),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saveCharacter,
              style: SunsetJungleTheme.primaryButtonStyle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  widget.isEdit ? 'Update Character' : 'Save Character',
                  style: SunsetJungleTheme.buttonTextStyle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOptionGroup({
    required String title,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: SunsetJungleTheme.cardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: SunsetJungleTheme.sectionTitleStyle.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _buildColorSwatch({
    required Color color,
    required bool isSelected,
    required VoidCallback onTap,
    String? label,
    bool isLocked = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: isSelected ? 48 : 44,
            height: isSelected ? 48 : 44,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isLocked
                    ? Colors.grey
                    : (isSelected
                        ? SunsetJungleTheme.sunsetCoral
                        : Colors.black.withValues(alpha: 0.08)),
                width: isSelected ? 3 : 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black
                      .withValues(alpha: isSelected ? 0.16 : 0.08),
                  blurRadius: isSelected ? 10 : 4,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: isLocked
                ? const Icon(
                    Icons.lock,
                    color: Colors.grey,
                    size: 22,
                  )
                : (isSelected
                    ? const Icon(
                        Icons.check,
                        color: Colors.white,
                        size: 22,
                        shadows: [
                          Shadow(
                            color: Colors.black38,
                            blurRadius: 4,
                          ),
                        ],
                      )
                    : null),
          ),
          if (label != null) ...[
            const SizedBox(height: 6),
            SizedBox(
              width: 70,
              child: Text(
                label,
                style: const TextStyle(
                  fontFamily: 'Quicksand',
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: SunsetJungleTheme.jungleForest,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// Helper classes for customization options
class SkinToneOption {
  final String value;
  final String label;
  final Color color;
  const SkinToneOption({
    required this.value,
    required this.label,
    required this.color,
  });
}

class HairStyleOption {
  final String value;
  final String label;
  HairStyleOption(this.value, this.label);
}

class HairColorOption {
  final String value;
  final String label;
  final Color color;
  const HairColorOption({
    required this.value,
    required this.label,
    required this.color,
  });
}

class ClothingOption {
  final String value;
  final String label;
  ClothingOption(this.value, this.label);
}

class ClothingColorOption {
  final String value;
  final String label;
  final Color color;
  const ClothingColorOption({
    required this.value,
    required this.label,
    required this.color,
  });
}

class ExpressionOption {
  final String value;
  final String label;
  ExpressionOption(this.value, this.label);
}
