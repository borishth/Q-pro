import 'package:material_ui/material_ui.dart';

import 'app_palette.dart';

export 'app_palette.dart';
export 'app_tokens.dart';

/// Colour tokens.
///
/// Colours that change between light and dark mode live in [AppPalette]
/// (one light and one dark instance, registered on the two ThemeData).
/// Widgets read those with `context.colors` so they follow the theme.
/// The static getters here mirror the active palette for the few places
/// that have no BuildContext (painters, top-level helpers, ThemeData).
///
/// The constants below are the same in every mode.
class AppColors {
  AppColors._();

  /// True while the phone is in dark mode. Kept in sync by `QCloneApp`.
  static bool isDark = false;

  static AppPalette get _p => isDark ? AppPalette.dark_ : AppPalette.light_;

  // ---- Mode-dependent (mirrors of the active AppPalette) ---------------
  static Color get navy => _p.navy;
  static Color get navy2 => _p.navy2;
  static Color get navy3 => _p.navy3;
  static Color get ink => _p.ink;
  static Color get orange => _p.orange;
  static Color get orange2 => _p.orange2;
  static Color get onAccent => _p.onAccent;
  static Color get slate => _p.slate;
  static Color get light => _p.light;
  static Color get card => _p.card;
  static Color get background => _p.background;
  static Color get text => _p.text;
  static Color get muted => _p.muted;
  static Color get border => _p.border;
  static Color get heading => _p.heading;
  static Color get subtle => _p.subtle;
  static Color get tagGreenBg => _p.tagGreenBg;
  static Color get tagYellowBg => _p.tagYellowBg;
  static Color get tagRedBg => _p.tagRedBg;
  static List<Color> get gradientNavy => _p.gradientNavy;
  static List<BoxShadow> get softShadow => _p.softShadow;

  // ---- Same in every mode ----------------------------------------------
  /// Pure white: text and icons on bars, photos and coloured fills.
  static const Color white = Color(0xFFFFFFFF);

  /// Pure black: primary buttons that stay black in every mode.
  static const Color black = Color(0xFF000000);

  // Status (the same across any palette).
  /// Success / approved.
  static const Color green = Color(0xFF3C845E);

  /// Warning / pending.
  static const Color yellow = Color(0xFFC29142);

  /// Error / rework.
  static const Color red = Color(0xFFB65B60);

  /// Info / neutral notices.
  static const Color info = Color(0xFF5274B9);

  /// Marks anything that is a form (icon chips, "start form" buttons).
  static const Color formAccent = Color(0xFF8064B3);

  /// Sky blue used for "approval" and informational highlights.
  static const Color sky = Color(0xFF4387A6);

  /// Filled rating star.
  static const Color star = Color(0xFFC99C4F);

  /// Rating scale steps between [red], [yellow] and [green].
  static const Color ratingOrange = Color(0xFFB87543);
  static const Color ratingLime = Color(0xFF77A13B);

  /// Form-status chart series.
  static const Color statusInProgress = Color(0xFFB87543);

  /// Pastel tiles behind the decorative project map thumbnail.
  static const List<List<Color>> mapGradients = [
    [Color(0xFFD4E3F7), Color(0xFFC0CEE5)],
    [Color(0xFFD4E8D4), Color(0xFFB8D4B8)],
    [Color(0xFFF7D4D4), Color(0xFFEEB8B8)],
    [Color(0xFFFEF3E8), Color(0xFFEED8B8)],
  ];

  /// Grid lines on the project map thumbnail.
  static const Color mapArea = Color(0x337388AA);

  // Floating bottom bars: kept as frosted glass, outside the palette.
  /// Orange count badges on the floating bars.
  static const Color navBadge = Color(0xFFDE7930);
  static const Color navCapsule = Color(0xFF323D4D);

  /// The current tab's capsule on the dashboard's bar (Figma "Bottom
  /// navigation").
  static const Color navCapsuleHome = Color(0xFF007AB8);
  static const Color navIcon = Color(0xFF56616F);
  static const Color navIconDark = Color(0xFF94A3B8);

  // Gradient icon-chip pairs (category accents for quick-action grids)
  static const List<Color> gradientOrange = [
    Color(0xFFFB923C),
    Color(0xFFF59E0B),
  ];
  static const List<Color> gradientEmerald = [
    Color(0xFF34D399),
    Color(0xFF42B2A6),
  ];
  static const List<Color> gradientBlue = [
    Color(0xFF7097CF),
    Color(0xFF71BECB),
  ];
  static const List<Color> gradientPurple = [
    Color(0xFF8587CE),
    Color(0xFFAA7AC4),
  ];

  /// Soft colored glow shadow for elevated cards/buttons on light
  /// backgrounds. Prefer the named tiers below over one-off numbers.
  static List<BoxShadow> glowShadow(
    Color color, {
    required double opacity,
    required double blur,
    required double offsetY,
  }) {
    return [
      BoxShadow(
        color: color.withValues(alpha: opacity),
        blurRadius: blur,
        offset: Offset(0, offsetY),
      ),
    ];
  }

  static List<BoxShadow> glowSubtle(Color color) =>
      glowShadow(color, opacity: 0.18, blur: 12, offsetY: 4);

  static List<BoxShadow> glowMedium(Color color) =>
      glowShadow(color, opacity: 0.28, blur: 20, offsetY: 8);

  static List<BoxShadow> glowStrong(Color color) =>
      glowShadow(color, opacity: 0.34, blur: 32, offsetY: 12);
}
