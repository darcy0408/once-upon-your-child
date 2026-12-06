import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/environment.dart';
import 'api_service_manager.dart';
import 'child_profile_service.dart';

/// How many stories each child has read to the end.
///
/// This is the number that earns new things in the app. It is kept per child
/// profile (or once for the family when no profiles are set up), a story read
/// twice counts once, and it is copied to the family's account so a new phone
/// or a cleared browser does not start a child again from nothing.
///
/// The device copy is the one the app reads, so everything works offline; the
/// account copy is merged in whenever it can be reached.
class ReadingProgressService {
  ReadingProgressService({
    http.Client? client,
    Future<String?> Function()? userId,
    Future<Map<String, String>> Function()? authHeaders,
    Future<String?> Function()? activeProfileId,
    String? baseUrl,
  })  : _client = client,
        _userId = userId ?? (() => ApiServiceManager().storedUserId()),
        _authHeaders = authHeaders ?? ApiServiceManager.authHeaders,
        _activeProfileId = activeProfileId ??
            (() => ChildProfileService().getActiveProfileId()),
        _baseUrl = baseUrl;

  /// Prefs keys start with this; swept by LocalDataEraser.
  static const String keyPrefix = 'finished_stories_';
  static const String _seededPrefix = 'finished_stories_seeded_';
  static const String _familyBucket = 'family';
  static const String _carriedOverKey = 'earlier-';

  /// Stories made before this count existed are carried over, up to this many.
  static const int maxCarriedOver = 50;
  static const int _maxKeysPerRequest = 100;
  static const int _maxIdChars = 64;

  final http.Client? _client;
  final Future<String?> Function() _userId;
  final Future<Map<String, String>> Function() _authHeaders;
  final Future<String?> Function() _activeProfileId;
  final String? _baseUrl;

  /// Stories the active child has finished.
  Future<int> finishedCount() async => (await _load()).length;

  /// The active child's count, how much of it was carried over from before
  /// the count existed, and the name their numbers are kept under.
  Future<({int finished, int carriedOver, String child})> snapshot() async {
    final child = await _child();
    final keys = await _load(child: child);
    return (
      finished: keys.length,
      carriedOver: keys.where((k) => k.startsWith(_carriedOverKey)).length,
      child: child,
    );
  }

  /// Records that the active child read [storyKey] to the end. Returns the
  /// new count. Never throws: a failed save must not interrupt the reader.
  Future<int> markFinished(String storyKey) async {
    try {
      final key = cleanId(storyKey);
      if (key.isEmpty) return finishedCount();
      final child = await _child();
      final keys = await _load(child: child);
      if (keys.add(key)) {
        await _store(child, keys);
      }
      // Fire and forget: the device copy is already right.
      _syncChild(child).ignore();
      return keys.length;
    } catch (e) {
      debugPrint('ReadingProgressService.markFinished failed: $e');
      return 0;
    }
  }

  /// Merges the device copy and the account copy for the active child.
  /// Returns the count afterwards.
  Future<int> sync() async {
    final child = await _child();
    await _syncChild(child);
    return (await _load(child: child)).length;
  }

  /// An id the server will accept: letters, digits, '-' and '_', at most 64.
  @visibleForTesting
  static String cleanId(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return cleaned.length > _maxIdChars
        ? cleaned.substring(0, _maxIdChars)
        : cleaned;
  }

  Future<String> _child() async {
    String? id;
    try {
      id = await _activeProfileId();
    } catch (_) {
      id = null;
    }
    final cleaned = id == null ? '' : cleanId(id);
    return cleaned.isEmpty ? _familyBucket : cleaned;
  }

  Future<Set<String>> _load({String? child}) async {
    final bucket = child ?? await _child();
    final prefs = await SharedPreferences.getInstance();
    final keys = (prefs.getStringList('$keyPrefix$bucket') ?? const []).toSet();
    if (prefs.getBool('$_seededPrefix$bucket') != true) {
      keys.addAll(_carriedOver(prefs));
      await prefs.setStringList('$keyPrefix$bucket', keys.toList());
      await prefs.setBool('$_seededPrefix$bucket', true);
    }
    return keys;
  }

  /// Before this count existed the app counted stories *made*, once for the
  /// whole device. Every child on the device starts from that number so
  /// nobody loses something they already had.
  Set<String> _carriedOver(SharedPreferences prefs) {
    try {
      final raw = prefs.getString('user_progress');
      if (raw == null) return const {};
      final made = (jsonDecode(raw) as Map)['storiesCreated'];
      if (made is! int || made <= 0) return const {};
      final n = made > maxCarriedOver ? maxCarriedOver : made;
      return {for (var i = 1; i <= n; i++) '$_carriedOverKey$i'};
    } catch (_) {
      return const {};
    }
  }

  Future<void> _store(String child, Set<String> keys) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('$keyPrefix$child', keys.toList());
  }

  Future<void> _syncChild(String child) async {
    try {
      // No account yet means nothing to copy to; never create one from here.
      final userId = await _userId();
      if (userId == null || userId.isEmpty) return;
      final local = await _load(child: child);
      final headers = await _authHeaders();
      final client = _client ?? http.Client();
      final uri = Uri.parse(
        '${_baseUrl ?? Environment.backendUrl}/users/$userId/stories-finished',
      );
      final profileId = child == _familyBucket ? '' : child;
      final merged = {...local};

      final all = local.toList();
      var start = 0;
      do {
        final end = (start + _maxKeysPerRequest).clamp(0, all.length);
        final response = await client
            .post(
              uri,
              headers: headers,
              body: jsonEncode({
                'child_profile_id': profileId,
                'story_keys': all.sublist(start, end),
              }),
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) return;
        final body = jsonDecode(response.body);
        if (body is Map && body['story_keys'] is List) {
          for (final key in body['story_keys'] as List) {
            if (key is String && key.isNotEmpty) merged.add(key);
          }
        }
        start = end;
      } while (start < all.length);

      if (merged.length != local.length) await _store(child, merged);
    } catch (e) {
      debugPrint('ReadingProgressService sync skipped: $e');
    }
  }
}
