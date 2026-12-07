// A Pick a Path story saves itself to the library as it is read, counts as a
// finished story at the end, and can be picked up again where it stopped.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/pick_a_path_adventure_screen.dart';
import 'package:story_weaver_app/services/api_service_manager.dart';
import 'package:story_weaver_app/services/app_tts_service.dart';
import 'package:story_weaver_app/services/interactive_story_service.dart';
import 'package:story_weaver_app/services/reading_progress_service.dart';

import '../helpers/pick_a_path_test_helpers.dart';

class _SilentTts extends AppTtsService {
  _SilentTts() : super.forTesting();

  @override
  Future<void> init({List<String> warmUpPhrases = const []}) async {}

  @override
  void markInteracted() {}

  @override
  Future<void> speak(
    String text, {
    String? voiceId,
    bool awaitCompletion = false,
    double rateScale = 0.85,
  }) async {}

  @override
  Future<void> stop() async {}
}

const _opening = 'Opening scene in the golden forest.';
const _middle = 'You cross the creaking rope bridge.';
const _ending = 'Closing scene at the dragon den.';

Map<String, dynamic> _fullStory({
  required bool completed,
  required List<String> pages,
}) =>
    {
      'id': 'story_001',
      'title': 'The Enchanted Adventure',
      'theme': 'Magic',
      'is_completed': completed,
      'length': 'long',
      'created_at': '2026-11-02T10:00:00',
      'segments': [
        for (var i = 0; i < pages.length; i++)
          {
            'id': 'segment_00${i + 1}',
            'segment_number': i + 1,
            'content': pages[i],
            'choices': [],
          },
      ],
    };

/// Serves a story that ends on the second page, or (with [resume]) one that
/// is reopened part-way through.
void _serve({
  bool endsOnSecondPage = true,
  Map<String, dynamic>? fullStory,
  Map<String, dynamic>? resume,
  List<String>? requests,
}) {
  final client = MockClient((request) async {
    final path = request.url.path;
    requests?.add('${request.method} $path');
    if (path.contains('/auth/anonymous')) {
      return http.Response(jsonEncode({'token': 'mock', 'user_id': 'u1'}), 200);
    }
    if (request.method == 'GET' && path.endsWith('/resume')) {
      return resume == null
          ? http.Response('{}', 404)
          : http.Response(jsonEncode(resume), 200);
    }
    if (request.method == 'GET' && path.endsWith('/interactive-story/story_001')) {
      return fullStory == null
          ? http.Response('{}', 404)
          : http.Response(jsonEncode(fullStory), 200);
    }
    if (request.method == 'GET') return http.Response('{}', 404);
    if (path.contains('generate-interactive-story')) {
      return http.Response(
        jsonEncode(PickAPathTestHelpers.createStartStoryResponseJson(
          content: _opening,
        )),
        200,
      );
    }
    return http.Response(
      jsonEncode(PickAPathTestHelpers.createContinueStoryResponseJson(
        content: endsOnSecondPage ? _ending : _middle,
        isCompleted: endsOnSecondPage,
      )),
      200,
    );
  });
  InteractiveStoryService.setTestClient(client);
  ApiServiceManager.setTestClient(client);
}

Future<void> _pump(
  WidgetTester tester, {
  required Future<void> Function(AdventureProgress) saveProgress,
  String? existingStoryId,
}) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  await tester.pumpWidget(
    MaterialApp(
      home: PickAPathAdventureScreen(
        userId: 'test_user',
        character: PickAPathTestHelpers.createTestCharacter(),
        theme: 'Magic',
        length: 'short',
        existingStoryId: existingStoryId,
        saveProgress: saveProgress,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppTtsService.instance = _SilentTts();
  });

  tearDown(() {
    InteractiveStoryService.setTestClient(null);
    ApiServiceManager.setTestClient(null);
    AppTtsService.instance = null;
  });

  testWidgets('every page is saved with the story read so far',
      (tester) async {
    _serve();
    final saves = <AdventureProgress>[];
    await _pump(tester, saveProgress: (p) async => saves.add(p));

    expect(saves, hasLength(1));
    expect(saves.single.storyText, _opening);
    expect(saves.single.isCompleted, isFalse);
    expect(saves.single.storyId, 'story_001');

    await tester.tap(find.textContaining('Choice 1').first);
    await tester.pumpAndSettle();

    expect(saves.last.storyText, '$_opening\n\n$_ending');
    expect(saves.last.isCompleted, isTrue);
    expect(saves.last.segmentNumber, 2);
  });

  testWidgets('a finished story is saved without being asked',
      (tester) async {
    _serve();
    await _pump(tester, saveProgress: (_) async {});

    await tester.tap(find.textContaining('Choice 1').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Saved to your library'), findsOneWidget);
    expect(find.text('Save to Library'), findsNothing);
  });

  testWidgets('a finished story counts as one this child finished',
      (tester) async {
    // A child whose count has already been set up, with nothing finished.
    SharedPreferences.setMockInitialValues({
      'finished_stories_seeded_family': true,
    });
    _serve();
    await _pump(tester, saveProgress: (_) async {});
    expect(await ReadingProgressService().finishedCount(), 0);

    await tester.tap(find.textContaining('Choice 1').first);
    await tester.pumpAndSettle();

    expect(await ReadingProgressService().finishedCount(), 1);
  });

  testWidgets('when the save fails a button offers to try again',
      (tester) async {
    _serve();
    var working = false;
    final saves = <AdventureProgress>[];
    await _pump(tester, saveProgress: (p) async {
      if (!working) throw StateError('storage is full');
      saves.add(p);
    });

    await tester.tap(find.textContaining('Choice 1').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Saved to your library'), findsNothing);
    expect(find.text('Save to Library'), findsOneWidget);

    working = true;
    await tester.tap(find.text('Save to Library'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Saved to your library'), findsOneWidget);
    expect(saves.single.storyText, '$_opening\n\n$_ending');
  });

  testWidgets('a half-read story opens on the page it stopped at',
      (tester) async {
    final requests = <String>[];
    _serve(
      requests: requests,
      fullStory: _fullStory(completed: false, pages: [_opening, _middle]),
      resume: PickAPathTestHelpers.createContinueStoryResponseJson(
        content: _middle,
      ),
    );
    final saves = <AdventureProgress>[];
    await _pump(
      tester,
      existingStoryId: 'story_001',
      saveProgress: (p) async => saves.add(p),
    );

    expect(find.text(_middle), findsOneWidget);
    expect(find.text('The Enchanted Adventure'), findsOneWidget);
    expect(find.textContaining('Choice 1'), findsWidgets);
    expect(
      requests.where((r) => r.contains('generate-interactive-story')),
      isEmpty,
      reason: 'reopening must not start (and pay for) a new story',
    );
    // The library keeps everything read so far, under the original date.
    expect(saves.last.storyText, '$_opening\n\n$_middle');
    expect(saves.last.title, 'The Enchanted Adventure');
    expect(saves.last.createdAt, DateTime.parse('2026-11-02T10:00:00'));
    expect(saves.last.length, 'long', reason: 'the length it began with');
  });

  testWidgets('carrying on a reopened story keeps the earlier pages',
      (tester) async {
    _serve(
      fullStory: _fullStory(completed: false, pages: [_opening, _middle]),
      resume: PickAPathTestHelpers.createContinueStoryResponseJson(
        content: _middle,
      ),
    );
    final saves = <AdventureProgress>[];
    await _pump(
      tester,
      existingStoryId: 'story_001',
      saveProgress: (p) async => saves.add(p),
    );

    await tester.tap(find.textContaining('Choice 1').first);
    await tester.pumpAndSettle();

    expect(saves.last.storyText, '$_opening\n\n$_middle\n\n$_ending');
    expect(saves.last.isCompleted, isTrue);
  });

  testWidgets(
      'a story that was already finished gets its text back and opens in '
      'the reader', (tester) async {
    _serve(fullStory: _fullStory(completed: true, pages: [_opening, _ending]));
    final saves = <AdventureProgress>[];

    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: PickAPathAdventureScreen(
          userId: '',
          character: PickAPathTestHelpers.createTestCharacter(),
          theme: 'Magic',
          existingStoryId: 'story_001',
          saveProgress: (p) async => saves.add(p),
          finishedStoryReader: (title, text) =>
              Scaffold(body: Text('READER: $title\n$text')),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(saves.single.isCompleted, isTrue);
    expect(saves.single.storyText, '$_opening\n\n$_ending');
    expect(
      find.text('READER: The Enchanted Adventure\n$_opening\n\n$_ending'),
      findsOneWidget,
    );
    expect(find.byType(PickAPathAdventureScreen), findsNothing);
  });
}
