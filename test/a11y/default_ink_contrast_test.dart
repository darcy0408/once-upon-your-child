// Text with no explicit colour takes the theme's ink: light on the dark app
// surfaces, dark again inside `AppTheme.onLightSurface`.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';
import 'package:story_weaver_app/theme/app_theme.dart';

double _contrast(Color foreground, Color background) {
  final a = Color.alphaBlend(foreground, background).computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  for (final band in AgeBand.values) {
    for (final flavor in PaletteFlavor.values) {
      testWidgets('default ink is readable: ${band.name} ${flavor.name}',
          (tester) async {
        final palette = themeForBand(band, flavor: flavor);
        final theme = AppTheme.light(ageBand: palette);

        expect(
          _contrast(theme.textTheme.bodyMedium!.color!, palette.darkSurface),
          greaterThanOrEqualTo(4.5),
        );

        // Every band's card is dark, with strong ink.
        expect(palette.hasDarkCard, isTrue);
        expect(
          _contrast(palette.onCard, palette.cardColor),
          greaterThanOrEqualTo(7),
        );

        // The parchment reader page opts back into dark ink.
        final light = AppTheme.onLightSurface(theme, palette);
        expect(
          _contrast(
              light.textTheme.bodyMedium!.color!, const Color(0xFFFFF8E7)),
          greaterThanOrEqualTo(4.5),
        );
      });
    }
  }
}
