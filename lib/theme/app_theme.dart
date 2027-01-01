import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'age_band_theme.dart';

class AppColors {
  // 🎨 Magical Purple Theme - Emotion First Design
  // Primary purple for CTAs and magical elements
  static const primary = Color(0xFF6A1B9A); // High-saturation purple
  static const primaryLight = Color(0xFF9C4DCC); // Lighter purple for hover
  static const primaryDark = Color(0xFF4A148C); // Darker purple for depth

  // Gradient background colors (deep purple — darker, more magical)
  static const gradientStart = Color(0xFF120226); // Deep midnight purple
  static const gradientMid = Color(0xFF2A0A4E); // Dark purple
  static const gradientEnd = Color(0xFF1A1040); // Deep indigo

  /// Placeholder / hint text on the dark app background.
  ///
  /// Measured against [gradientStart] (#120226): `Colors.white24` is 2.03:1,
  /// `white30` 2.55:1 and `white38` 3.44:1 — all below the 4.5:1 WCAG AA floor
  /// for body text, and all three were in use for hint text a user has to read
  /// in order to know what a field wants. `Colors.white70` measures 9.63:1
  /// while still reading as clearly secondary next to the white input text.
  ///
  /// Use this for hints and captions on the dark background; use
  /// `AgeBandThemeData.textOnDark` for primary copy and `onCard` inside an
  /// AppCard.
  static const hintOnDark = Colors.white70;

  /// Soft lilac ink for dark backgrounds, where pure white is not wanted.
  static const lilacOnDark = Color(0xFFEBD9F7);

  /// Deep purple for surfaces that do not follow a band's card colour.
  /// Nothing in the app opens on a white or cream surface.
  static const deepSurface = Color(0xFF2A1450);

  // Accent colors
  static const gold = Color(0xFFFFD54F); // Gold for selections/highlights
  static const goldLight = Color(0xFFFFE082); // Light gold for glows
  static const cream = Color(0xFFFFF8E1); // Cream for pill buttons

  // Book "open hardback" frame (MT-099, Direction B). The leather rim +
  // warm body that surround a StoryBookPage leaf so the reader feels like an
  // open book instead of a card floating on the purple background. Per-band
  // leather tones are resolved in OpenBookFrame; these are the defaults.
  static const bookBodyCream = Color(0xFFFAF1DE); // Matte cream behind a light leaf
  static const bookBodyWalnut = Color(0xFF2E2118); // Warm body behind a dark leaf
  static const bookCoverLeather = Color(0xFF5A3B22); // Classic brown hardback
  static const bookCoverLeatherLight = Color(0xFF7A5538); // Lit edge of the cover

  // Semantic colors
  static const surface = Color(0xFFB2DFDB); // Light teal surface (contrasts with lavender background)
  static const error = Color(0xFFD32F2F);
  static const warning = Color(0xFFFFA000);
  static const success = Color(0xFF388E3C);
  // Darker status fills for SnackBars and filled buttons that carry light
  // text. Each is at least 6.5:1 against white; the brighter three above
  // are not (warning is 2.0:1, success 4.1:1).
  static const errorDeep = Color(0xFFB71C1C);
  static const warningDeep = Color(0xFF8A4B00);
  static const successDeep = Color(0xFF1B5E20);

  // Text colors (ensuring 4.5:1 contrast)
  static const textDark = Color(0xFF333333); // Dark gray for light backgrounds
  static const textLight = Color(0xFFFFFFFF); // White for dark backgrounds
  static const textDisabled = Color(0xFFCCCCCC); // Light gray for disabled

  // Companion/Character colors
  static const dragonOrange = Color(0xFFFF6F00); // Fire dragon
  static const owlBlue = Color(0xFF1A237E); // Night owl
  static const catPurple = Color(0xFF6A1B9A); // Purple cat
  static const dogBrown = Color(0xFF5D4037); // Brown dog

  // Legacy colors (for gradual migration)
  static const secondary = primary;
  static const secondaryLight = primaryLight; // Alias for backward compatibility
  static const purple = primary; // Alias for explicit usage
  static const accent = gold;
}

class AppSpacing {
  static const xs = 8.0; // Minimum spacing between elements
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 32.0;
  static const xxl = 48.0;
}

// Accessibility touch target sizes
class AppTouchTargets {
  static const minSize = 64.0; // WCAG AAA minimum (64x64px)
  static const comfortable = 72.0; // More comfortable for kids
  static const large = 88.0; // Extra large for primary actions
}

// Border radius for consistent rounding
class AppRadius {
  static const sm = 8.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 32.0; // Added missing xl radius
  static const pill = 1000.0; // Full pill shape
}

// Gradients
class AppGradients {
  // Main magical background gradient (vertical)
  static const magicalBackground = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      AppColors.gradientStart, // Lavender
      AppColors.gradientMid, // Medium lavender
      AppColors.gradientEnd, // Teal
    ],
    stops: [0.0, 0.5, 1.0],
  );

  // Gold shimmer for selected items
  static const goldShimmer = LinearGradient(
    colors: [
      AppColors.gold,
      AppColors.goldLight,
      AppColors.gold,
    ],
    stops: [0.0, 0.5, 1.0],
  );

  // Purple glow for CTAs
  static const purpleGlow = LinearGradient(
    colors: [
      AppColors.primaryLight,
      AppColors.primary,
      AppColors.primaryDark,
    ],
    stops: [0.0, 0.5, 1.0],
  );
}

/// Text styles specifically for storybook content
/// Uses Merriweather serif font for enhanced readability and magical aesthetic
class AppTextStyles {
  // Story title style - bold, large serif for chapter/story titles
  static TextStyle storyTitle = GoogleFonts.merriweather(
    fontSize: 28,
    fontWeight: FontWeight.bold,
    color: const Color(0xFF2C3E50),
    height: 1.3,
  );

  // Story body text - comfortable reading size with generous line spacing
  static TextStyle storyBody = GoogleFonts.merriweather(
    fontSize: 20,
    fontWeight: FontWeight.normal,
    color: const Color(0xFF2C3E50),
    height: 1.8, // Generous line spacing for readability
    letterSpacing: 0.3,
  );

  // Large story body - for better readability or user preference
  static TextStyle storyBodyLarge = GoogleFonts.merriweather(
    fontSize: 22,
    fontWeight: FontWeight.normal,
    color: const Color(0xFF2C3E50),
    height: 1.8,
    letterSpacing: 0.3,
  );

  // Drop cap style - decorative first letter (optional)
  static TextStyle dropCap = GoogleFonts.merriweather(
    fontSize: 56,
    fontWeight: FontWeight.bold,
    color: AppColors.primary,
    height: 0.9,
  );

  // Story metadata - author, date, etc.
  static TextStyle storyMeta = GoogleFonts.merriweather(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    color: const Color(0xFF6B7280),
    fontStyle: FontStyle.italic,
  );
}

class AppTheme {
  /// Build the light theme, optionally adapted for an age band.
  ///
  /// When [ageBand] is provided, colors, fonts, spacing, and radii are
  /// derived from the band data. When omitted, the Explorer band (current
  /// default look) is used, preserving full backward compatibility.
  static ThemeData light({
    Color? primaryColor,
    Color? accentColor,
    AgeBandThemeData? ageBand,
  }) {
    final band = ageBand ?? explorerTheme;
    final effectivePrimary = primaryColor ?? band.primary;
    final effectiveAccent = accentColor ?? band.accent;
    final surface = band.darkSurface;
    final ink = band.darkInk;
    final link = band.accentLight;

    final base = ThemeData.light();
    final colorScheme = ColorScheme.fromSeed(
      seedColor: effectiveAccent,
      brightness: Brightness.dark,
      primary: effectivePrimary,
      onPrimary: Colors.white,
      secondary: effectiveAccent,
      surface: surface,
      onSurface: ink,
    ).copyWith(
      onSurfaceVariant: ink,
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: surface,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surface,
      surfaceContainerHighest: surface,
      outline: ink.withValues(alpha: 0.6),
      outlineVariant: ink.withValues(alpha: 0.25),
    );
    // Every surface the theme paints is dark, so the default ink is the
    // band's on-dark ink. Without this, text with no explicit colour (typed
    // text in fields, dropdown values, picker labels, plain Text in sheets)
    // rendered near-black on the dark surfaces. Light surfaces opt back into
    // dark ink through [onLightSurface].
    final textTheme = band
        .buildUITextTheme(base.textTheme)
        .apply(bodyColor: ink, displayColor: ink);
    WidgetStateProperty<Color?> whenSelected(Color color) =>
        WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) &&
                  !states.contains(WidgetState.disabled)
              ? color
              : null,
        );
    return base.copyWith(
      scaffoldBackgroundColor: band.gradientStart,
      canvasColor: surface,
      colorScheme: colorScheme,
      textTheme: textTheme,
      iconTheme: IconThemeData(color: ink),
      dividerTheme: DividerThemeData(color: ink.withValues(alpha: 0.25)),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        iconColor: AppColors.gold,
        titleTextStyle:
            textTheme.titleLarge?.copyWith(color: AppColors.gold),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: ink),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        // Explicit, so a menu opened from a light card keeps its light ink.
        textStyle: textTheme.labelLarge?.copyWith(color: ink),
        labelTextStyle:
            WidgetStatePropertyAll(textTheme.labelLarge?.copyWith(color: ink)),
      ),
      sliderTheme: SliderThemeData(activeTrackColor: link, thumbColor: link),
      checkboxTheme: CheckboxThemeData(
        fillColor: whenSelected(link),
        checkColor: WidgetStatePropertyAll(surface),
      ),
      radioTheme: RadioThemeData(fillColor: whenSelected(link)),
      switchTheme: SwitchThemeData(
        thumbColor: whenSelected(surface),
        trackColor: whenSelected(link),
      ),
      textSelectionTheme: TextSelectionThemeData(cursorColor: ink),
      cardTheme: CardThemeData(
        color: band.cardColor,
        elevation: 4,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(band.cardRadiusBase)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: effectivePrimary,
          foregroundColor: Colors.white,
          padding: EdgeInsets.symmetric(
            horizontal: AppSpacing.lg * band.spacingScale,
            vertical: AppSpacing.sm * band.spacingScale,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(band.buttonRadiusBase),
          ),
          minimumSize: Size(0, band.touchTargetMin),
          textStyle: TextStyle(
            // A11Y-001: Sprout CTAs are forced to >=18pt bold so the button
            // text qualifies as WCAG "large text" (3:1 ratio) — Sprout's
            // #E65100 primary is 3.79:1, which passes for large text but
            // not for normal-size text.
            fontSize: band.band == AgeBand.sprout ? 18.0 : 16 * band.bodyScale,
            fontWeight: band.band == AgeBand.sprout
                ? FontWeight.bold
                : FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: link,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(foregroundColor: link),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        hintStyle: TextStyle(color: ink.withValues(alpha: 0.8)),
        labelStyle: TextStyle(color: ink),
        floatingLabelStyle: TextStyle(color: ink),
        contentPadding: EdgeInsets.symmetric(
          horizontal: AppSpacing.md * band.spacingScale,
          vertical: AppSpacing.sm * band.spacingScale,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(band.buttonRadiusBase),
          borderSide: BorderSide(color: ink.withValues(alpha: 0.5)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(band.buttonRadiusBase),
          borderSide: BorderSide(color: ink.withValues(alpha: 0.5)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(band.buttonRadiusBase),
          borderSide: BorderSide(color: link, width: 2),
        ),
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        backgroundColor: effectivePrimary,
        foregroundColor: band.textOnDark,
        titleTextStyle: TextStyle(
          fontSize: 20 * band.headingScale,
          fontWeight: FontWeight.bold,
          color: band.textOnDark,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: effectivePrimary,
        contentTextStyle: TextStyle(color: band.textOnDark),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(band.buttonRadiusBase),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: band.primaryLight,
      ),
      extensions: [band],
    );
  }

  /// [theme] adjusted for a subtree that sits on a light surface (the parchment
  /// reader page), where the app's on-dark component colours would disappear.
  static ThemeData onLightSurface(ThemeData theme, AgeBandThemeData band) {
    final scheme = ColorScheme.fromSeed(
      seedColor: band.accent,
      primary: band.primary,
      secondary: band.accent,
      surface: band.surface,
      error: AppColors.error,
    );
    return theme.copyWith(
      colorScheme: scheme,
      textTheme: theme.textTheme.apply(
        bodyColor: Colors.black87,
        displayColor: Colors.black87,
      ),
      iconTheme: const IconThemeData(color: Colors.black87),
      dividerTheme: const DividerThemeData(),
      sliderTheme: const SliderThemeData(),
      checkboxTheme: const CheckboxThemeData(),
      radioTheme: const RadioThemeData(),
      switchTheme: const SwitchThemeData(),
      textSelectionTheme: const TextSelectionThemeData(),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: band.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: const OutlinedButtonThemeData(),
      progressIndicatorTheme:
          ProgressIndicatorThemeData(color: band.primary),
    );
  }
}

/// The dark surface, and its ink, for anything that is not the scaffold.
extension DarkSurfaceInk on AgeBandThemeData {
  /// Whether the band's own card colour is dark.
  bool get hasDarkCard => cardColor.computeLuminance() < 0.2;

  /// The band's card colour where it is dark, else [AppColors.deepSurface].
  Color get darkSurface => hasDarkCard ? cardColor : AppColors.deepSurface;

  /// Ink for [darkSurface].
  Color get darkInk => hasDarkCard ? onCard : AppColors.lilacOnDark;
}

/// On-dark ink that is never pure white.
extension QuietOnDarkInk on AgeBandThemeData {
  Color get quietOnDark => textOnDark == const Color(0xFFFFFFFF)
      ? AppColors.lilacOnDark
      : textOnDark;
}
