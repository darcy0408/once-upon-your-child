import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/services/local_data_eraser.dart';
import 'package:story_weaver_app/services/reading_progress_service.dart';

/// A stand-in for the account copy: remembers keys per child, like the server.
class _Account {
  final Map<String, List<String>> byChild = {};
  int posts = 0;
  bool down = false;

  MockClient get client => MockClient((request) async {
        if (down) return http.Response('nope', 503);
        posts++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final child = body['child_profile_id'] as String;
        final kept = byChild.putIfAbsent(child, () => []);
        for (final key in (body['story_keys'] as List).cast<String>()) {
          if (!kept.contains(key)) kept.add(key);
        }
        return http.Response(
          jsonEncode({
            'child_profile_id': child,
            'stories_finished_count': kept.length,
            'story_keys': kept,
          }),
          200,
        );
      });
}

ReadingProgressService _service({
  _Account? account,
  String? profile,
  String? userId = 'user-1',
}) =>
    ReadingProgressService(
      client: (account ?? _Account()).client,
      userId: () async => userId,
      authHeaders: () async => const {'Content-Type': 'application/json'},
      activeProfileId: () async => profile,
      baseUrl: 'http://test',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a story read twice counts once', () async {
    final service = _service();

    await service.markFinished('story-a');
    await service.markFinished('story-a');
    final count = await service.markFinished('story-b');

    expect(count, 2);
    expect(await service.finishedCount(), 2);
  });

  test('each child has their own count', () async {
    final account = _Account();
    final ana = _service(account: account, profile: 'ana');
    final ben = _service(account: account, profile: 'ben');

    await ana.markFinished('s1');
    await ana.markFinished('s2');
    await ben.markFinished('s1');

    expect(await ana.finishedCount(), 2);
    expect(await ben.finishedCount(), 1);
  });

  test('a new device gets the count back from the account', () async {
    final account = _Account();
    await _service(account: account, profile: 'ana').markFinished('s1');
    await _service(account: account, profile: 'ana').sync();

    // New phone: nothing on the device.
    SharedPreferences.setMockInitialValues({});
    final onNewPhone = _service(account: account, profile: 'ana');

    expect(await onNewPhone.finishedCount(), 0);
    expect(await onNewPhone.sync(), 1);
    expect(await onNewPhone.finishedCount(), 1);
  });

  test('works with the account unreachable, and catches up later', () async {
    final account = _Account()..down = true;
    final service = _service(account: account);

    expect(await service.markFinished('s1'), 1);
    expect(await service.markFinished('s2'), 2);
    expect(account.byChild, isEmpty);

    account.down = false;
    await service.sync();

    expect(account.byChild['']!.toSet(), {'s1', 's2'});
  });

  test('no account yet means no request is made', () async {
    final account = _Account();
    final service = _service(account: account, userId: null);

    expect(await service.markFinished('s1'), 1);
    await service.sync();

    expect(account.posts, 0);
  });

  test('stories made before the count existed are carried over', () async {
    SharedPreferences.setMockInitialValues({
      'user_progress': jsonEncode({'storiesCreated': 4}),
    });
    final ana = _service(profile: 'ana');
    final ben = _service(profile: 'ben');

    expect(await ana.finishedCount(), 4);
    expect(await ben.finishedCount(), 4);
    expect(await ana.markFinished('new-one'), 5);
    // Carried over once, not every time the count is read.
    expect(await ana.finishedCount(), 5);
  });

  test('the carry-over is capped', () async {
    SharedPreferences.setMockInitialValues({
      'user_progress': jsonEncode({'storiesCreated': 900}),
    });

    expect(
      await _service().finishedCount(),
      ReadingProgressService.maxCarriedOver,
    );
  });

  test('ids are made safe for the server', () {
    expect(ReadingProgressService.cleanId(' a b/c '), 'a_b_c');
    expect(ReadingProgressService.cleanId('x' * 80).length, 64);
  });

  test("deleting the family's data clears the counts", () async {
    final service = _service(profile: 'ana');
    await service.markFinished('s1');
    final prefs = await SharedPreferences.getInstance();

    await LocalDataEraser.clearPrefsKeys(prefs);

    expect(
      prefs.getKeys().where(
            (k) => k.startsWith(ReadingProgressService.keyPrefix),
          ),
      isEmpty,
    );
  });
}
