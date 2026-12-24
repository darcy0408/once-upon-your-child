import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/age_band_theme.dart';
import 'reading_progress_service.dart';

/// The things a child earns by reading, one per finished story.
///
/// Until it is earned an item is simply not on the screen: there are no
/// padlocks, so a child never sees something they cannot have.
enum RevealItem {
  superhero,
  storyLength,
  pickAPath,
  whatHappensNext,
  rhymeTime,
  limerick,
}

/// What one child has earned so far, without regard to age.
@immutable
class RevealProgress {
  const RevealProgress({
    required this.finished,
    required this.carriedOver,
    required this.seen,
    required this.showEverything,
  });

  /// Nothing is hidden. Used while the real numbers load and when they
  /// cannot be read, so a failure never takes anything away from a child.
  static const RevealProgress open = RevealProgress(
    finished: 0,
    carriedOver: 0,
    seen: <RevealItem>{},
    showEverything: true,
  );

  /// Stories this child has read to the end.
  final int finished;

  /// How many of those were carried over from before the count existed.
  /// Things earned by these are never announced as new.
  final int carriedOver;

  /// New things the child has already tried, so they stop bouncing.
  final Set<RevealItem> seen;

  /// The parent switch: show everything now.
  final bool showEverything;

  RevealState forAge(int age) => RevealLadderService.stateFor(this, age);
}

/// What to show a child of one age right now.
@immutable
class RevealState {
  const RevealState({
    required this.everything,
    required this.shown,
    required this.fresh,
  });

  static const RevealState all = RevealState(
    everything: true,
    shown: <RevealItem>{},
    fresh: null,
  );

  final bool everything;
  final Set<RevealItem> shown;

  /// The newest thing earned and not yet tried: the one that bounces.
  final RevealItem? fresh;

  bool shows(RevealItem item) => everything || shown.contains(item);

  bool isFresh(RevealItem item) => fresh == item;
}

class RevealLadderService {
  RevealLadderService({ReadingProgressService? progress})
      : _progress = progress ?? ReadingProgressService();

  /// From this age up everything is there from the first visit.
  static const int everythingFromAge = 13;

  static const String showEverythingKey = 'reveal_show_everything';

  /// Prefs keys start with this; swept by LocalDataEraser.
  static const String seenKeyPrefix = 'reveal_seen_';

  final ReadingProgressService _progress;

  /// What appears, in order, for a child of [age]. The item at index `i`
  /// appears once `i + 1` stories are finished. Items an age never has
  /// (Limerick outside 6-8, the length picker under 6) are left out, so every
  /// finished story brings exactly one new thing until the list runs out.
  static List<RevealItem> ladderFor(int age) {
    switch (ageBandFromAge(age)) {
      case AgeBand.sprout:
        return const [
          RevealItem.superhero,
          RevealItem.rhymeTime,
          RevealItem.pickAPath,
          RevealItem.whatHappensNext,
        ];
      case AgeBand.explorer:
        return const [
          RevealItem.superhero,
          RevealItem.storyLength,
          RevealItem.pickAPath,
          RevealItem.whatHappensNext,
          RevealItem.rhymeTime,
          RevealItem.limerick,
        ];
      case AgeBand.adventurer:
      case AgeBand.creator:
      case AgeBand.adolescent:
      case AgeBand.adult:
        return const [
          RevealItem.superhero,
          RevealItem.storyLength,
          RevealItem.pickAPath,
          RevealItem.whatHappensNext,
          RevealItem.rhymeTime,
        ];
    }
  }

  static RevealState stateFor(RevealProgress progress, int age) {
    if (progress.showEverything || age >= everythingFromAge) {
      return RevealState.all;
    }
    final ladder = ladderFor(age);
    final shown = <RevealItem>{};
    RevealItem? fresh;
    for (var i = 0; i < ladder.length; i++) {
      final needed = i + 1;
      if (progress.finished < needed) break;
      shown.add(ladder[i]);
      final earnedByReading = needed > progress.carriedOver;
      if (earnedByReading && !progress.seen.contains(ladder[i])) {
        fresh = ladder[i];
      }
    }
    return RevealState(everything: false, shown: shown, fresh: fresh);
  }

  /// For the moment before [load] returns: under-13s see only what is there
  /// from the start, so nothing flashes up and then disappears.
  static RevealState stateWhileLoading(RevealProgress? progress, int age) {
    if (progress != null) return stateFor(progress, age);
    if (age >= everythingFromAge) return RevealState.all;
    return const RevealState(
      everything: false,
      shown: <RevealItem>{},
      fresh: null,
    );
  }

  /// Never throws: if anything cannot be read, nothing is hidden.
  Future<RevealProgress> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final reading = await _progress.snapshot();
      final seen = <RevealItem>{};
      for (final name
          in prefs.getStringList('$seenKeyPrefix${reading.child}') ??
              const <String>[]) {
        for (final item in RevealItem.values) {
          if (item.name == name) seen.add(item);
        }
      }
      return RevealProgress(
        finished: reading.finished,
        carriedOver: reading.carriedOver,
        seen: seen,
        showEverything: prefs.getBool(showEverythingKey) ?? false,
      );
    } catch (e) {
      debugPrint('RevealLadderService.load failed: $e');
      return RevealProgress.open;
    }
  }

  /// The child tried [item], so it stops bouncing.
  Future<void> markSeen(RevealItem item) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$seenKeyPrefix${(await _progress.snapshot()).child}';
      final seen = (prefs.getStringList(key) ?? const <String>[]).toSet();
      if (seen.add(item.name)) await prefs.setStringList(key, seen.toList());
    } catch (e) {
      debugPrint('RevealLadderService.markSeen failed: $e');
    }
  }

  static Future<bool> showEverything() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(showEverythingKey) ?? false;
  }

  static Future<void> setShowEverything(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showEverythingKey, value);
  }
}
