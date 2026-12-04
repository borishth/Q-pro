import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'silk_theme.dart';

/// The app's two themes, light and dark, built from the same recipe so
/// every component looks the same in both. `QCloneApp` passes them to
/// MaterialApp with `ThemeMode.system`, so the phone's setting picks one.
class AppTheme {
  AppTheme._();

  /// The app's two typefaces, bundled in assets/fonts (see pubspec.yaml).
  /// One family name per typeface, so `copyWith(fontWeight: ...)` always
  /// picks the matching weight file.
  static const fontSans = 'Sora';
  static const fontMono = 'IBMPlexMono';

  static final ThemeData light = _build(AppPalette.light_, Brightness.light);
  static final ThemeData dark = _build(AppPalette.dark_, Brightness.dark);

  /// Type scale (Sora). Screens pick a role from `context.text` and only
  /// override colour or weight, never the size:
  ///
  ///   display  32 / 30 / 26   big hero numbers, sign-in title
  ///   headline 24 / 22        screen titles, user name
  ///   title    20 / 18 / 15   card and section titles
  ///   body     14 / 13 / 12   paragraphs, list rows, captions (add
  ///                           height 1.5 for multi-line captions)
  ///   label    11 / 10 / 9    tags, chips, small caps labels
  static TextTheme _textTheme(AppPalette p) {
    // Every Figma text style sets a 1.3 line height.
    TextStyle s(double size, FontWeight w, Color c, {double height = 1.3}) =>
        TextStyle(
          fontFamily: fontSans,
          fontSize: size,
          fontWeight: w,
          color: c,
          height: height,
        );
    final base = TextTheme(
      displayLarge: s(32, FontWeight.w800, p.heading),
      displayMedium: s(30, FontWeight.w800, p.heading),
      displaySmall: s(26, FontWeight.w800, p.heading),
      headlineMedium: s(24, FontWeight.w800, p.heading),
      headlineSmall: s(22, FontWeight.w700, p.heading),
      titleLarge: s(20, FontWeight.w700, p.heading),
      titleMedium: s(18, FontWeight.w700, p.heading),
      titleSmall: s(15, FontWeight.w700, p.text),
      bodyLarge: s(14, FontWeight.w400, p.text),
      bodyMedium: s(13, FontWeight.w400, p.text),
      bodySmall: s(12, FontWeight.w400, p.muted),
      labelLarge: s(11, FontWeight.w600, p.text),
      labelMedium: s(10, FontWeight.w600, p.muted),
      labelSmall: s(9, FontWeight.w600, p.muted),
    );
    return base;
  }

  static ThemeData _build(AppPalette p, Brightness brightness) {
    final text = _textTheme(p);
    final radiusMd = BorderRadius.circular(AppRadius.md);
    final buttonShape = RoundedRectangleBorder(borderRadius: radiusMd);
    const buttonSize = Size(64, AppSizes.button);
    final buttonText = text.titleSmall!.copyWith(letterSpacing: 0.2);

    OutlineInputBorder inputBorder(Color c) => OutlineInputBorder(
      borderRadius: radiusMd,
      borderSide: BorderSide(color: c, width: 1.5),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      extensions: [
        p,
        AppMonoText(text.apply(fontFamily: fontMono)),
      ],
      fontFamily: fontSans,
      // Native-feeling page transitions: Zoom on Android, the iOS slide
      // (with swipe-back) on iPhone. In light mode every page sits on the
      // login's silk background (see SilkPageTransitionsBuilder).
      pageTransitionsTheme: brightness == Brightness.light
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: SilkPageTransitionsBuilder(
                  ZoomPageTransitionsBuilder(),
                ),
                TargetPlatform.iOS: SilkPageTransitionsBuilder(
                  CupertinoPageTransitionsBuilder(),
                ),
                TargetPlatform.macOS: SilkPageTransitionsBuilder(
                  CupertinoPageTransitionsBuilder(),
                ),
                TargetPlatform.linux: SilkPageTransitionsBuilder(
                  ZoomPageTransitionsBuilder(),
                ),
                TargetPlatform.windows: SilkPageTransitionsBuilder(
                  ZoomPageTransitionsBuilder(),
                ),
              },
            )
          : const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: ZoomPageTransitionsBuilder(),
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
              },
            ),
      colorScheme: ColorScheme.fromSeed(
        seedColor: p.orange,
        brightness: brightness,
        primary: p.orange,
        onPrimary: p.onAccent,
        secondary: p.navy,
        onSecondary: AppColors.white,
        surface: p.card,
        onSurface: p.text,
        onSurfaceVariant: p.muted,
        surfaceContainerLow: p.light,
        outline: p.border,
        outlineVariant: p.border,
        error: AppColors.red,
        onError: AppColors.white,
      ),
      // Light: transparent, so the silk background each route is wrapped
      // in shows through every Scaffold that doesn't paint its own.
      scaffoldBackgroundColor: brightness == Brightness.light
          ? Colors.transparent
          : p.light,
      canvasColor: p.light,
      cardColor: p.card,
      dividerColor: p.border,
      textTheme: text,
      appBarTheme: AppBarTheme(
        backgroundColor: p.navy,
        foregroundColor: AppColors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        titleTextStyle: text.titleSmall!.copyWith(color: AppColors.white),
        iconTheme: const IconThemeData(color: AppColors.white),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.orange,
          foregroundColor: p.onAccent,
          minimumSize: buttonSize,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.orange,
          foregroundColor: p.onAccent,
          minimumSize: buttonSize,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          minimumSize: buttonSize,
          side: BorderSide(color: p.border, width: 1.5),
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.orange,
          shape: buttonShape,
          textStyle: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.light,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        labelStyle: text.bodyLarge!.copyWith(color: p.muted),
        hintStyle: text.bodyLarge!.copyWith(color: p.muted),
        errorStyle: text.bodySmall!.copyWith(color: AppColors.red),
        border: inputBorder(p.border),
        enabledBorder: inputBorder(p.border),
        focusedBorder: inputBorder(p.orange),
        errorBorder: inputBorder(AppColors.red),
        focusedErrorBorder: inputBorder(AppColors.red),
      ),
      cardTheme: CardThemeData(
        color: p.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: p.border),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.light,
        side: BorderSide(color: p.border),
        labelStyle: text.labelLarge,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
      ),
      dividerTheme: DividerThemeData(color: p.border, space: 1),
      dialogTheme: DialogThemeData(
        backgroundColor: p.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: p.card),
      popupMenuTheme: PopupMenuThemeData(
        color: p.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.navy,
        contentTextStyle: text.bodyMedium!.copyWith(color: AppColors.white),
        actionTextColor: p.orange,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: radiusMd),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: p.orange),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? p.orange : p.card,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? p.orange.withValues(alpha: 0.4)
              : p.border,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? p.orange : p.card,
        ),
      ),
    );
  }
}

/// The IBM Plex Mono version of the type scale, for small caps labels,
/// breadcrumbs and codes. Read it with `context.mono`.
@immutable
class AppMonoText extends ThemeExtension<AppMonoText> {
  const AppMonoText(this.textTheme);

  final TextTheme textTheme;

  @override
  AppMonoText copyWith({TextTheme? textTheme}) =>
      AppMonoText(textTheme ?? this.textTheme);

  @override
  AppMonoText lerp(AppMonoText? other, double t) => other == null
      ? this
      : AppMonoText(TextTheme.lerp(textTheme, other.textTheme, t));
}

/// Shortcuts to the active theme from any widget.
extension AppThemeContext on BuildContext {
  /// The colour palette for the current mode. Falls back to the built-in
  /// palette for the current brightness under a Theme that lacks it.
  AppPalette get colors {
    final theme = Theme.of(this);
    return theme.extension<AppPalette>() ??
        (theme.brightness == Brightness.dark
            ? AppPalette.dark_
            : AppPalette.light_);
  }

  /// The Sora type scale. Falls back to the app's own scale under a Theme
  /// that isn't one of [AppTheme]'s (so sizes never silently change).
  TextTheme get text {
    final theme = Theme.of(this);
    if (theme.extension<AppPalette>() != null) return theme.textTheme;
    return (theme.brightness == Brightness.dark
            ? AppTheme.dark
            : AppTheme.light)
        .textTheme;
  }

  /// The IBM Plex Mono type scale.
  TextTheme get mono {
    final theme = Theme.of(this);
    return (theme.extension<AppMonoText>() ??
            (theme.brightness == Brightness.dark
                    ? AppTheme.dark
                    : AppTheme.light)
                .extension<AppMonoText>()!)
        .textTheme;
  }

  /// True when the dark theme is showing.
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}
