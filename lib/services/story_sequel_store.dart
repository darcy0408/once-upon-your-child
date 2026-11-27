import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/wizard_data.dart';

/// What "What happens next" needs to carry a saved story on later: the
/// server's id for the story, and the choices (hero, companions, scene) it
/// was made with.
class StorySequelContext {
  final String backendStoryId;
  final WizardData wizardData;

  const StorySequelContext({
    required this.backendStoryId,
    required this.wizardData,
  });
}

/// Keeps a [StorySequelContext] beside each saved story, so a child who comes
/// back to a story days later can still ask what happens next.
///
/// Stored on the device under `story_next_<local story id>`, a prefix
/// [LocalDataEraser] sweeps when a parent deletes the family's data.
class StorySequelStore {
  const StorySequelStore();

  static const String keyPrefix = 'story_next_';

  /// Above this size the avatar art is left out. The next story is still
  /// about the same hero; only the picture is looked up afresh. Browser
  /// storage is about 5 MB for the whole app, saved stories included.
  static const int maxEncodedChars = 150000;

  static const List<String> _heavyKeys = [
    'generated_avatar',
    'petAvatars',
  ];

  static String _key(String localStoryId) => '$keyPrefix$localStoryId';

  Future<void> save({
    required String localStoryId,
    required String backendStoryId,
    required WizardData wizardData,
  }) async {
    if (localStoryId.isEmpty || backendStoryId.isEmpty) return;
    try {
      final wizard = Map<String, dynamic>.from(wizardData.toJson());
      var encoded = jsonEncode({'storyId': backendStoryId, 'wizard': wizard});
      if (encoded.length > maxEncodedChars) {
        for (final key in _heavyKeys) {
          wizard.remove(key);
        }
        encoded = jsonEncode({'storyId': backendStoryId, 'wizard': wizard});
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(localStoryId), encoded);
    } catch (_) {
      // Carrying a story on is a nicety. Never let it break saving one.
    }
  }

  Future<StorySequelContext?> load(String localStoryId) async {
    if (localStoryId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(localStoryId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final storyId = decoded['storyId'];
      final wizard = decoded['wizard'];
      if (storyId is! String || storyId.isEmpty) return null;
      if (wizard is! Map<String, dynamic>) return null;
      return StorySequelContext(
        backendStoryId: storyId,
        wizardData: WizardData.fromJson(wizard),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> remove(String localStoryId) async {
    if (localStoryId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(localStoryId));
    } catch (_) {
      // Best effort.
    }
  }
}
