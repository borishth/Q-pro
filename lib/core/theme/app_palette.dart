import 'package:material_ui/material_ui.dart';

/// Every colour that changes between light and dark mode, registered on
/// both [ThemeData]s as a theme extension. Widgets read it with
/// `context.colors` (see `app_theme.dart`), so they repaint automatically
/// when the phone switches mode.
///
///            Background  Container  Bars     Accent   Text
///   Light    F5F6F8      FFFFFF     435971   5274B9   2D3440
///   Dark     0F172A      1E293B     020617   38BDF8   E2E8F0
///
/// Field names follow the original design tokens: [orange] is the accent
/// and [navy] the dark bar surface.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.navy,
    required this.navy2,
    required this.navy3,
    required this.ink,
    required this.orange,
    required this.orange2,
    required this.onAccent,
    required this.slate,
    required this.light,
    required this.card,
    required this.background,
    required this.text,
    required this.muted,
    required this.border,
    required this.heading,
    required this.subtle,
    required this.tagGreenBg,
    required this.tagYellowBg,
    required this.tagRedBg,
    required this.warningText,
    required this.headerSurface,
    required this.headerAccentText,
    required this.badgeSurface,
    required this.badgeBorder,
    required this.gradientNavy,
    required this.shadow,
    required this.onboardingTop,
    required this.onboardingBottom,
  });

  /// Dark bar / header surface (app bar, page headers, snackbars).
  final Color navy;
  final Color navy2;
  final Color navy3;

  /// Strong ink for headings, key numbers and icons on a card or the page.
  final Color ink;

  /// The accent.
  final Color orange;

  /// The accent, pressed / emphasised.
  final Color orange2;

  /// Text and icons drawn on the accent.
  final Color onAccent;

  /// Secondary icons, chevrons, mono labels.
  final Color slate;

  /// Page background.
  final Color light;

  /// Container / card / sheet fill.
  final Color card;

  /// Gradient end on the sign-in screen.
  final Color background;

  /// Body text.
  final Color text;

  /// Secondary text.
  final Color muted;

  /// Card, input and divider borders.
  final Color border;

  /// Darkest heading text.
  final Color heading;

  /// Secondary text on the home screen.
  final Color subtle;

  final Color tagGreenBg;
  final Color tagYellowBg;
  final Color tagRedBg;

  /// Warning text on a light surface (amber dark enough to read).
  final Color warningText;

  /// The home screen's header panel.
  final Color headerSurface;

  /// Small caps greeting on [headerSurface].
  final Color headerAccentText;

  /// Soft accent-tinted badge (the welcome card's "ENTERPRISE QC" pill).
  final Color badgeSurface;
  final Color badgeBorder;

  /// Avatar / drawer hero gradient.
  final List<Color> gradientNavy;

  /// Colour of the soft card shadow.
  final Color shadow;

  /// The welcome screen's background gradient, top to bottom.
  final Color onboardingTop;
  final Color onboardingBottom;

  static const light_ = AppPalette(
    navy: Color(0xFF435971),
    navy2: Color(0xFF4D6886),
    navy3: Color(0xFF58779B),
    ink: Color(0xFF3E536C),
    orange: Color(0xFF5274B9),
    orange2: Color(0xFF4665A5),
    onAccent: Color(0xFFFFFFFF),
    slate: Color(0xFF8B9AAD),
    light: Color(0xFFF5F6F8),
    card: Color(0xFFFFFFFF),
    background: Color(0xFFEEF0F3),
    text: Color(0xFF2D3440),
    muted: Color(0xFF6B7C93),
    border: Color(0xFFE0E4EA),
    heading: Color(0xFF273240),
    subtle: Color(0xFF64748B),
    tagGreenBg: Color(0xFFEDF4EF),
    tagYellowBg: Color(0xFFF7F3E9),
    tagRedBg: Color(0xFFF8EEEE),
    warningText: Color(0xFF966332),
    headerSurface: Color(0xFFDCE0DE),
    headerAccentText: Color(0xFF815746),
    badgeSurface: Color(0xFFEFF6FF),
    badgeBorder: Color(0xFFDBEAFE),
    gradientNavy: [Color(0xFF58779B), Color(0xFF435971)],
    shadow: Color(0x14000000),
    onboardingTop: Color(0xFF16305F),
    onboardingBottom: Color(0xFF0B1B3A),
  );

  static const dark_ = AppPalette(
    navy: Color(0xFF020617),
    navy2: Color(0xFF0B1222),
    navy3: Color(0xFF1E293B),
    ink: Color(0xFFF1F5F9),
    orange: Color(0xFF38BDF8),
    orange2: Color(0xFF0EA5E9),
    onAccent: Color(0xFF0F172A),
    slate: Color(0xFF8494A9),
    light: Color(0xFF0F172A),
    card: Color(0xFF1E293B),
    background: Color(0xFF0F172A),
    text: Color(0xFFE2E8F0),
    muted: Color(0xFF94A3B8),
    border: Color(0xFF334155),
    heading: Color(0xFFF1F5F9),
    subtle: Color(0xFF94A3B8),
    tagGreenBg: Color(0xFF0F2E22),
    tagYellowBg: Color(0xFF33290C),
    tagRedBg: Color(0xFF3A1618),
    warningText: Color(0xFFF59E0B),
    headerSurface: Color(0xFF1E293B),
    headerAccentText: Color(0xFFFDBA74),
    badgeSurface: Color(0xFF1E3A5F),
    badgeBorder: Color(0xFF1E40AF),
    gradientNavy: [Color(0xFF334155), Color(0xFF1E293B)],
    shadow: Color(0x40000000),
    onboardingTop: Color(0xFF0F172A),
    onboardingBottom: Color(0xFF020617),
  );

  /// The soft card shadow.
  List<BoxShadow> get softShadow => [
    // A tight contact shadow plus a wide, faint ambient one: reads as
    // gentle lift instead of a grey band under the card.
    BoxShadow(
      color: shadow.withValues(alpha: shadow.a * 0.5),
      blurRadius: 2,
      offset: const Offset(0, 1),
    ),
    BoxShadow(
      color: shadow.withValues(alpha: shadow.a * 0.7),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
  ];

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(AppPalette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      navy: l(navy, other.navy),
      navy2: l(navy2, other.navy2),
      navy3: l(navy3, other.navy3),
      ink: l(ink, other.ink),
      orange: l(orange, other.orange),
      orange2: l(orange2, other.orange2),
      onAccent: l(onAccent, other.onAccent),
      slate: l(slate, other.slate),
      light: l(light, other.light),
      card: l(card, other.card),
      background: l(background, other.background),
      text: l(text, other.text),
      muted: l(muted, other.muted),
      border: l(border, other.border),
      heading: l(heading, other.heading),
      subtle: l(subtle, other.subtle),
      tagGreenBg: l(tagGreenBg, other.tagGreenBg),
      tagYellowBg: l(tagYellowBg, other.tagYellowBg),
      tagRedBg: l(tagRedBg, other.tagRedBg),
      warningText: l(warningText, other.warningText),
      headerSurface: l(headerSurface, other.headerSurface),
      headerAccentText: l(headerAccentText, other.headerAccentText),
      badgeSurface: l(badgeSurface, other.badgeSurface),
      badgeBorder: l(badgeBorder, other.badgeBorder),
      gradientNavy: [
        l(gradientNavy[0], other.gradientNavy[0]),
        l(gradientNavy[1], other.gradientNavy[1]),
      ],
      shadow: l(shadow, other.shadow),
      onboardingTop: l(onboardingTop, other.onboardingTop),
      onboardingBottom: l(onboardingBottom, other.onboardingBottom),
    );
  }
}
