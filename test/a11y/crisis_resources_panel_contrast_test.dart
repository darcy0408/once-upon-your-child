// The crisis helpline panel must be readable whatever it sits on, including the
// parchment "The End" page: it paints its own opaque background with light ink.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';
import 'package:story_weaver_app/theme/app_theme.dart';
import 'package:story_weaver_app/widgets/crisis_resources_panel.dart';

double _contrast(Color foreground, Color background) {
  final a = Color.alphaBlend(foreground, background).computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  const parents = {
    'parchment': Color(0xFFFFF8E7),
    'dark': Color(0xFF070B14),
  };

  for (final parent in parents.entries) {
    for (final band in [AgeBand.adolescent, AgeBand.adult]) {
      testWidgets('helplines readable: ${band.name} on ${parent.key}',
          (tester) async {
        final palette = themeForBand(band, flavor: PaletteFlavor.neutral);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light(ageBand: palette),
          home: Scaffold(
            backgroundColor: parent.value,
            body: const SingleChildScrollView(child: CrisisResourcesPanel()),
          ),
        ));

        final panel = find.byType(CrisisResourcesPanel);
        final background = tester
            .widget<Material>(find
                .descendant(of: panel, matching: find.byType(Material))
                .first)
            .color!;
        expect(background.a, 1.0);

        final texts = find.descendant(of: panel, matching: find.byType(Text));
        expect(texts, findsWidgets);
        for (final element in texts.evaluate()) {
          final text = element.widget as Text;
          final color =
              DefaultTextStyle.of(element).style.merge(text.style).color!;
          // Phone numbers and links sit inside an InkWell.
          final tappable =
              element.findAncestorWidgetOfExactType<InkWell>() != null;
          expect(
            _contrast(color, background),
            greaterThanOrEqualTo(tappable ? 7 : 4.5),
            reason: text.data,
          );
        }
      });
    }
  }
}
