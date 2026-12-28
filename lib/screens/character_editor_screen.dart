import 'package:flutter/material.dart';
import '../models.dart';
import '../theme/app_theme.dart';
import '../services/api_service_manager.dart';

/// Ages 3-17, plus [current] when it falls outside that range.
///
/// This editor was built before the adult band existed and offered 3-17 only,
/// so opening it on an 18+ character tripped the same dropdown assertion as
/// [roleOptionsFor] below and threw instead of rendering. Including the real
/// age keeps it selectable without silently re-aging the character.
@visibleForTesting
List<int> ageOptionsFor(int current) {
  final ages = List.generate(15, (i) => i + 3);
  if (ages.contains(current)) return ages;
  return [...ages, current]..sort();
}

/// The six legacy roles, plus [current] when it isn't one of them.
///
/// Characters created through the modern wizard carry an archetype name
/// ('Storm Rider', 'Animal Whisperer', …), not a legacy role. Feeding such a
/// value to a dropdown whose items don't contain it trips DropdownButton's
/// "exactly one matching item" assertion, so opening the editor on a
/// wizard-made character threw instead of rendering.
///
/// Including the current value also stops a silent data change: previously the
/// only way to make the widget legal was to reset the selection to a legacy
/// role, and saving then overwrote the character's archetype with it.
@visibleForTesting
List<String> roleOptionsFor(String current) {
  const legacy = [
    'Adventurer',
    'Thinker',
    'Artist',
    'Helper',
    'Athlete',
    'Shy Friend',
  ];
  if (current.isEmpty || legacy.contains(current)) return legacy;
  return [current, ...legacy];
}

/// Character Editor Screen
///
/// Allows editing an existing character's details
class CharacterEditorScreen extends StatefulWidget {
  final Character character;

  const CharacterEditorScreen({
    super.key,
    required this.character,
  });

  @override
  State<CharacterEditorScreen> createState() => _CharacterEditorScreenState();
}

class _CharacterEditorScreenState extends State<CharacterEditorScreen> {
  late TextEditingController _nameController;
  late int _age;
  late String _gender;
  late String _role;
  late List<Map<String, dynamic>> _pets;
  late List<String> _friends;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.character.name);
    _age = widget.character.age;
    _gender = widget.character.gender ?? 'Girl';
    _role = widget.character.role;
    _pets = List.from(widget.character.pets ?? []);
    _friends = List.from(widget.character.friends ?? []);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveCharacter() async {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a name'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final body = {
        'name': _nameController.text.trim(),
        'age': _age,
        'gender': _gender,
        'role': _role,
        'pets': _pets,
        'friends': _friends,
      };

      final api = ApiServiceManager();
      await api.patch('/characters/${widget.character.id}', body);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Character updated successfully!'),
            backgroundColor: AppColors.success,
          ),
        );
        Navigator.pop(context, true); // Return true to indicate success
      }
    } catch (e) {
      debugPrint('Error saving character: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _showAddPetDialog() {
    final nameController = TextEditingController();
    String species = 'Dog';
    String personality = '';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text('Add Pet'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  style: const TextStyle(color: AppColors.textDark),
                  decoration: const InputDecoration(
                    labelText: 'Pet Name',
                    hintText: 'e.g. Fluffy',
                    filled: false,
                  ),
                  onChanged: (v) => setState(() {}),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: species,
                  items: ['Dog', 'Cat', 'Bird', 'Hamster', 'Fish', 'Bunny', 'Reptile', 'Other']
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => species = v);
                  },
                  style: _fieldItemStyle(context),
                  decoration: const InputDecoration(
                      labelText: 'Species', filled: false),
                ),
                const SizedBox(height: 16),
                TextField(
                  style: const TextStyle(color: AppColors.textDark),
                  decoration: const InputDecoration(
                    labelText: 'Personality',
                    hintText: 'e.g. Playful and curious',
                    filled: false,
                  ),
                  onChanged: (v) => personality = v,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: nameController.text.trim().isEmpty
                    ? null
                    : () {
                        this.setState(() {
                          _pets.add({
                            'name': nameController.text.trim(),
                            'species': species,
                            'personality': personality,
                          });
                        });
                        Navigator.pop(context);
                      },
                child: const Text('Add'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAddFriendDialog() {
    final nameController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Friend/Sibling'),
        content: TextField(
          controller: nameController,
          style: const TextStyle(color: AppColors.textDark),
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: 'e.g. Alex',
            filled: false,
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              if (nameController.text.trim().isNotEmpty) {
                setState(() {
                  _friends.add(nameController.text.trim());
                });
                Navigator.pop(context);
              }
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  /// Dark ink for dropdowns that sit on a light card or dialog; without it the
  /// selected value and the menu entries paint white.
  TextStyle? _fieldItemStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .titleMedium
      ?.copyWith(color: AppColors.textDark);

  String _getEmojiForSpecies(String? species) {
    switch (species) {
      case 'Dog':
        return '🐕';
      case 'Cat':
        return '🐱';
      case 'Bird':
        return '🐦';
      case 'Hamster':
        return '🐹';
      case 'Fish':
        return '🐠';
      case 'Bunny':
        return '🐰';
      case 'Reptile':
        return '🦎';
      default:
        return '🐾';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Character'),
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.textLight,
        actions: [
          if (_isSaving)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                ),
              ),
            )
          else
            IconButton(
              onPressed: _saveCharacter,
              icon: const Icon(Icons.check),
              tooltip: 'Save',
            ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: AppGradients.magicalBackground,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Name
              Card(
                color: AppColors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Character Name',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: AppColors.textDark,
                            ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextField(
                        controller: _nameController,
                        style: const TextStyle(color: AppColors.textDark),
                        decoration: const InputDecoration(
                          labelText: 'Character Name',
                          hintText: 'Enter name',
                          prefixIcon: Icon(Icons.person),
                          filled: false,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Age and Gender
              Card(
                color: AppColors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Age',
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.textDark,
                                  ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            DropdownButtonFormField<int>(
                              initialValue: _age,
                              items: ageOptionsFor(_age)
                                  .map((age) => DropdownMenuItem(
                                        value: age,
                                        child: Text('$age years'),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _age = v);
                              },
                              style: _fieldItemStyle(context),
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.cake),
                                filled: false,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Gender',
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.textDark,
                                  ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            DropdownButtonFormField<String>(
                              initialValue: _gender,
                              items: ['Girl', 'Boy', 'Other']
                                  .map((g) => DropdownMenuItem(
                                        value: g,
                                        child: Text(g),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _gender = v);
                              },
                              style: _fieldItemStyle(context),
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.person_outline),
                                filled: false,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Role/Archetype
              Card(
                color: AppColors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Role/Archetype',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: AppColors.textDark,
                            ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      DropdownButtonFormField<String>(
                        // Null rather than '' — an empty role is not one of the
                        // items either, and would assert just the same.
                        initialValue: _role.isEmpty ? null : _role,
                        items: roleOptionsFor(_role)
                            .map((r) => DropdownMenuItem(
                                  value: r,
                                  child: Text(r),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _role = v);
                        },
                        style: _fieldItemStyle(context),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.star),
                          filled: false,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Pets
              Card(
                color: AppColors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Pets',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textDark,
                                ),
                          ),
                          TextButton.icon(
                            onPressed: _showAddPetDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add Pet'),
                          ),
                        ],
                      ),
                      if (_pets.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8.0),
                          child: Text(
                            'No pets added',
                            style: TextStyle(
                              color: AppColors.textDark,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _pets.map((pet) {
                            return Chip(
                              avatar: Text(_getEmojiForSpecies(pet['species'])),
                              label: Text(pet['name'] ?? ''),
                              onDeleted: () {
                                setState(() => _pets.remove(pet));
                              },
                            );
                          }).toList(),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Friends/Siblings
              Card(
                color: AppColors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Friends & Siblings',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textDark,
                                ),
                          ),
                          TextButton.icon(
                            onPressed: _showAddFriendDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add'),
                          ),
                        ],
                      ),
                      if (_friends.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8.0),
                          child: Text(
                            'No friends/siblings added',
                            style: TextStyle(
                              color: AppColors.textDark,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _friends.map((friend) {
                            return Chip(
                              label: Text(friend),
                              onDeleted: () {
                                setState(() => _friends.remove(friend));
                              },
                            );
                          }).toList(),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xxl),

              // Save Button
              ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveCharacter,
                icon: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check),
                label: Text(_isSaving ? 'Saving...' : 'Save Changes'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textLight,
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
