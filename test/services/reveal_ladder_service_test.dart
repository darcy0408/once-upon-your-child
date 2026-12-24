import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/services/reading_progress_service.dart';
import 'package:story_weaver_app/services/reveal_ladder_service.dart';

RevealProgress _progress(
  int finished, {
  int carriedOver = 0,
  Set<RevealItem> seen = const {},
  bool showEverything = false,
}) =>
    RevealProgress(
      finished: finished,
      carriedOver: carriedOver,
      seen: seen,
      showEverything: showEverything,
    );

ReadingProgressService _reading({String? profile}) => ReadingProgressService(
      userId: () async => null,
      authHeaders: () async => const {},
      activeProfileId: () async => profile,
    );

void main() {
  group('the ladder', () {
    test('nothing extra is there before the first story is finished', () {
      for (final age in [4, 7, 10]) {
        final state = _progress(0).forAge(age);
        expect(state.shown, isEmpty, reason: 'age $age');
        expect(state.fresh, isNull, reason: 'age $age');
      }
    });

    test('each finished story brings exactly one new thing', () {
      for (final age in [4, 7, 10]) {
        final ladder = RevealLadderService.ladderFor(age);
        for (var n = 1; n <= ladder.length; n++) {
          final state = _progress(n).forAge(age);
          expect(state.shown, ladder.take(n).toSet(), reason: 'age $age');
          expect(state.fresh, ladder[n - 1], reason: 'age $age, story $n');
        }
      }
    });

    test('Superhero comes first and the length picker second', () {
      expect(_progress(1).forAge(7).shown, {RevealItem.superhero});
      expect(
        _progress(2).forAge(7).shown,
        {RevealItem.superhero, RevealItem.storyLength},
      );
    });

    test('only ages 6 to 8 are ever offered limericks', () {
      expect(RevealLadderService.ladderFor(7), contains(RevealItem.limerick));
      for (final age in [4, 10]) {
        expect(
          RevealLadderService.ladderFor(age),
          isNot(contains(RevealItem.limerick)),
        );
      }
    });

    test('the under-sixes have no length picker to earn', () {
      expect(
        RevealLadderService.ladderFor(4),
        isNot(contains(RevealItem.storyLength)),
      );
    });

    test('once the list runs out nothing more happens', () {
      final ladder = RevealLadderService.ladderFor(7);
      final seen = ladder.toSet();
      final state = _progress(40, seen: seen).forAge(7);
      expect(state.shown, seen);
      expect(state.fresh, isNull);
    });
  });

  group('who skips the ladder', () {
    test('thirteen and over have everything from the first visit', () {
      final state = _progress(0).forAge(13);
      for (final item in RevealItem.values) {
        expect(state.shows(item), isTrue);
      }
      expect(state.fresh, isNull);
    });

    test('a twelve-year-old still earns things', () {
      expect(_progress(0).forAge(12).shows(RevealItem.pickAPath), isFalse);
    });

    test('the parent switch shows everything at any age', () {
      final state = _progress(0, showEverything: true).forAge(5);
      for (final item in RevealItem.values) {
        expect(state.shows(item), isTrue);
      }
      expect(state.fresh, isNull);
    });
  });

  group('what bounces', () {
    test('a thing the child has tried stops bouncing', () {
      final state =
          _progress(1, seen: {RevealItem.superhero}).forAge(7);
      expect(state.shows(RevealItem.superhero), isTrue);
      expect(state.fresh, isNull);
    });

    test('only the newest untried thing bounces', () {
      expect(_progress(3).forAge(7).fresh, RevealItem.pickAPath);
    });

    test('things carried over from before the count are not called new', () {
      final state = _progress(3, carriedOver: 3).forAge(7);
      expect(state.shown.length, 3);
      expect(state.fresh, isNull);
    });

    test('the first story read after carrying over does bounce', () {
      final state = _progress(4, carriedOver: 3).forAge(7);
      expect(state.fresh, RevealItem.whatHappensNext);
    });
  });

  group('while the numbers load', () {
    test('a young child sees only the starting things', () {
      final state = RevealLadderService.stateWhileLoading(null, 7);
      expect(state.shows(RevealItem.superhero), isFalse);
    });

    test('a teen already sees everything', () {
      final state = RevealLadderService.stateWhileLoading(null, 14);
      expect(state.shows(RevealItem.limerick), isTrue);
    });
  });

  group('saved on the device', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('finishing stories moves a child up the ladder', () async {
      final reading = _reading(profile: 'mia');
      final service = RevealLadderService(progress: reading);

      expect((await service.load()).forAge(7).shown, isEmpty);

      await reading.markFinished('story-a');
      final state = (await service.load()).forAge(7);
      expect(state.shown, {RevealItem.superhero});
      expect(state.fresh, RevealItem.superhero);
    });

    test('trying the new thing is remembered', () async {
      final reading = _reading(profile: 'mia');
      final service = RevealLadderService(progress: reading);
      await reading.markFinished('story-a');

      await service.markSeen(RevealItem.superhero);

      expect((await service.load()).forAge(7).fresh, isNull);
    });

    test('each child has their own place on the ladder', () async {
      final mia = _reading(profile: 'mia');
      await mia.markFinished('story-a');
      await mia.markFinished('story-b');
      await RevealLadderService(progress: mia).markSeen(RevealItem.superhero);

      final sam = RevealLadderService(progress: _reading(profile: 'sam'));
      final state = (await sam.load()).forAge(7);
      expect(state.shown, isEmpty);
    });

    test('stories made before the count existed are carried over quietly',
        () async {
      SharedPreferences.setMockInitialValues({
        'user_progress': jsonEncode({'storiesCreated': 5}),
      });
      final service = RevealLadderService(progress: _reading(profile: 'mia'));

      final progress = await service.load();

      expect(progress.finished, 5);
      expect(progress.carriedOver, 5);
      expect(progress.forAge(7).shown.length, 5);
      expect(progress.forAge(7).fresh, isNull);
    });

    test('the parent switch is saved', () async {
      expect(await RevealLadderService.showEverything(), isFalse);

      await RevealLadderService.setShowEverything(true);

      expect(await RevealLadderService.showEverything(), isTrue);
      final service = RevealLadderService(progress: _reading());
      expect((await service.load()).showEverything, isTrue);
    });
  });
}
