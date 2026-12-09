import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:story_weaver_app/widgets/new_reveal_bounce.dart';

const _tag = ValueKey('new_reveal_tag');
const _box = ValueKey('box');

Widget _subject({required bool active, bool reduceMotion = false}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(
        body: Center(
          child: NewRevealBounce(
            active: active,
            child: const SizedBox(key: _box, width: 100, height: 40),
          ),
        ),
      ),
    ),
  );
}

/// How far the box strays from where it rests over one full bounce.
Future<double> _travel(WidgetTester tester) async {
  final rest = tester.getTopLeft(find.byKey(_box)).dy;
  var most = 0.0;
  for (var i = 0; i < 28; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    final moved = (tester.getTopLeft(find.byKey(_box)).dy - rest).abs();
    if (moved > most) most = moved;
  }
  return most;
}

void main() {
  testWidgets('something new is tagged and bounces', (tester) async {
    await tester.pumpWidget(_subject(active: true));

    expect(find.byKey(_tag), findsOneWidget);
    expect(await _travel(tester), greaterThan(4));
  });

  testWidgets('it comes back to rest between bounces', (tester) async {
    await tester.pumpWidget(_subject(active: true));
    final rest = tester.getTopLeft(find.byKey(_box)).dy;

    await tester.pump(const Duration(milliseconds: 1000));

    expect(tester.getTopLeft(find.byKey(_box)).dy, rest);
  });

  testWidgets('with reduced motion the tag stays and nothing moves',
      (tester) async {
    await tester.pumpWidget(_subject(active: true, reduceMotion: true));

    expect(find.byKey(_tag), findsOneWidget);
    expect(await _travel(tester), 0);
  });

  testWidgets('something that is not new is left alone', (tester) async {
    await tester.pumpWidget(_subject(active: false));

    expect(find.byKey(_tag), findsNothing);
    expect(await _travel(tester), 0);
  });
}
