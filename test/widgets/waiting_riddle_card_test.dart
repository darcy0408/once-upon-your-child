import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:story_weaver_app/data/waiting_riddles.dart';
import 'package:story_weaver_app/widgets/magical_loading_view.dart';
import 'package:story_weaver_app/widgets/waiting_riddle_card.dart';

void main() {
  const riddles = <WaitingRiddle>[
    WaitingRiddle('Question one?', 'Answer one!'),
    WaitingRiddle('Question two?', 'Answer two!'),
  ];

  Widget host(Widget child) => MaterialApp(
        home:
            Scaffold(body: SingleChildScrollView(child: Center(child: child))),
      );

  testWidgets('answer stays hidden until the child asks for it',
      (tester) async {
    await tester.pumpWidget(
        host(WaitingRiddleCard(riddles: riddles, random: Random(1))));

    expect(find.textContaining('Question'), findsOneWidget);
    expect(find.textContaining('Answer'), findsNothing);
    expect(find.text('Show the answer'), findsOneWidget);

    await tester.tap(find.text('Show the answer'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Answer'), findsOneWidget);
    expect(find.text('Another one!'), findsOneWidget);
  });

  testWidgets('moves to a different riddle and loops round the list',
      (tester) async {
    await tester.pumpWidget(
        host(WaitingRiddleCard(riddles: riddles, random: Random(1))));

    String shownQuestion() =>
        tester.widget<Text>(find.textContaining('Question')).data!;

    final first = shownQuestion();
    await tester.tap(find.text('Show the answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Another one!'));
    await tester.pumpAndSettle();

    final second = shownQuestion();
    expect(second, isNot(first));
    expect(find.textContaining('Answer'), findsNothing);

    await tester.tap(find.text('Show the answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Another one!'));
    await tester.pumpAndSettle();

    expect(shownQuestion(), first);
  });

  test('every shipped riddle has a question and an answer', () {
    expect(explorerWaitingRiddles, isNotEmpty);
    for (final riddle in explorerWaitingRiddles) {
      expect(riddle.question.trim(), endsWith('?'));
      expect(riddle.answer.trim(), isNotEmpty);
    }
    final questions = explorerWaitingRiddles.map((r) => r.question).toSet();
    expect(questions.length, explorerWaitingRiddles.length);
  });

  group('MagicalLoadingView', () {
    Future<void> pumpView(WidgetTester tester,
        {bool showRiddles = false, bool sprout = false}) async {
      await tester.pumpWidget(MediaQuery(
        data:
            const MediaQueryData(size: Size(360, 740), disableAnimations: true),
        child: host(MagicalLoadingView(
          status: 'Writing your adventure...',
          showRiddles: showRiddles,
          isSproutBand: sprout,
        )),
      ));
    }

    testWidgets('shows the riddle card only when asked', (tester) async {
      await pumpView(tester, showRiddles: true);
      expect(find.byType(WaitingRiddleCard), findsOneWidget);

      await pumpView(tester);
      expect(find.byType(WaitingRiddleCard), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('never shows riddles to the pre-reader band', (tester) async {
      await pumpView(tester, showRiddles: true, sprout: true);
      expect(find.byType(WaitingRiddleCard), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a timer alone never claims the story is almost ready',
        (tester) async {
      await pumpView(tester);

      bool almostReadyIsLit() {
        final label = tester.widget<Text>(find.text('Almost ready!'));
        return label.style?.fontWeight == FontWeight.bold;
      }

      await tester.pump(const Duration(seconds: 20));
      expect(almostReadyIsLit(), isFalse);
      final writing = tester.widget<Text>(find.text('Writing the story'));
      expect(writing.style?.fontWeight, FontWeight.bold);

      for (var i = 0; i < 13; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
      expect(almostReadyIsLit(), isFalse);
      expect(find.textContaining('almost there'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
