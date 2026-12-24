import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/models/generated_avatar.dart';
import 'package:story_weaver_app/models/wizard_data.dart';
import 'package:story_weaver_app/screens/wizard_steps/wizard_data_mapper.dart';
import 'package:story_weaver_app/services/local_data_eraser.dart';
import 'package:story_weaver_app/services/story_sequel_store.dart';

WizardData _wizard() => WizardData()
  ..characterName = 'Mira'
  ..characterAge = 8
  ..selectedArchetypeId = 'explorer'
  ..selectedScenario = 'enchanted_forest';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  const store = StorySequelStore();

  test('round-trips the server id and the choices', () async {
    await store.save(
      localStoryId: 'local-1',
      backendStoryId: 'server-1',
      wizardData: _wizard(),
    );

    final kept = await store.load('local-1');

    expect(kept!.backendStoryId, 'server-1');
    expect(kept.wizardData.characterName, 'Mira');
    expect(kept.wizardData.characterAge, 8);
  });

  test("the hero's picture comes back with the choices", () async {
    final avatar = GeneratedAvatar(
      id: 'avatar-1',
      imageBase64: 'assets/characters/girl_07.webp',
      seed: 'seed-1',
      style: 'pixar',
      attributes: const {'hair_style': 'braid'},
      generatedAt: DateTime.utc(2026, 11, 27),
    );
    await store.save(
      localStoryId: 'local-pic',
      backendStoryId: 'server-pic',
      wizardData: _wizard()..generatedAvatar = avatar,
    );

    final kept = await store.load('local-pic');

    expect(kept!.wizardData.generatedAvatar, isNotNull);
    expect(
      kept.wizardData.generatedAvatar!.toJson(),
      avatar.toJson(),
    );
  });

  test('nothing kept means nothing loaded', () async {
    expect(await store.load('never-saved'), isNull);
    expect(await store.load(''), isNull);
  });

  test('a damaged entry is ignored, not thrown', () async {
    SharedPreferences.setMockInitialValues({
      '${StorySequelStore.keyPrefix}bad-1': 'not json',
      '${StorySequelStore.keyPrefix}bad-2': '{"storyId": 5, "wizard": {}}',
    });

    expect(await store.load('bad-1'), isNull);
    expect(await store.load('bad-2'), isNull);
  });

  test('the kept choices never carry an earlier "what happens next"',
      () async {
    await store.save(
      localStoryId: 'local-2',
      backendStoryId: 'server-2',
      wizardData: _wizard()
        ..sequelOfStoryId = 'server-0'
        ..sequelOfTitle = 'An Older Story',
    );

    final kept = await store.load('local-2');

    expect(kept!.wizardData.sequelOfStoryId, isNull);
    expect(kept.wizardData.sequelOfTitle, isNull);
  });

  test("deleting the family's data sweeps the kept entries", () async {
    await store.save(
      localStoryId: 'local-3',
      backendStoryId: 'server-3',
      wizardData: _wizard(),
    );
    final prefs = await SharedPreferences.getInstance();

    await LocalDataEraser.clearPrefsKeys(prefs);

    expect(await store.load('local-3'), isNull);
  });

  group('story request', () {
    test('an ordinary story sends no earlier-story id', () {
      final request = WizardDataMapper.mapToStoryRequest(_wizard());

      expect(request.containsKey('previousStoryId'), isFalse);
    });

    test('"what happens next" sends the earlier story id', () {
      final request = WizardDataMapper.mapToStoryRequest(
        _wizard()..sequelOfStoryId = 'server-9',
      );

      expect(request['previousStoryId'], 'server-9');
    });

    test('clone keeps it, so the review step still knows', () {
      final clone = (_wizard()
            ..sequelOfStoryId = 'server-9'
            ..sequelOfTitle = 'The Brass Key')
          .clone();

      expect(clone.sequelOfStoryId, 'server-9');
      expect(clone.sequelOfTitle, 'The Brass Key');
    });
  });
}
