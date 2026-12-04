import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// The "Silk Ribbon (Light)" look from the login design (Figma "Q-Pro
/// Login"): a soft blue gradient with translucent ribbons, deep navy type
/// in Montserrat, and frosted white surfaces with a light-blue hairline.
///
/// Shared by the login screen and the dashboard's Home tab so the two stay
/// one visual family. A fixed palette, the same in light and dark mode.
class SilkColors {
  SilkColors._();

  static const bgTop = Color(0xFFE6F0FC);
  static const bgMiddle = Color(0xFFF6F9FE);
  static const bgBottom = Color(0xFFDDEAFA);

  /// Headings, primary buttons, icons.
  static const navy = Color(0xFF0B2A55);

  /// [navy] while pressed.
  static const navyPressed = Color(0xFF071D3D);

  /// Body text.
  static const ink = Color(0xFF1E2E4A);

  /// Secondary text, hints.
  static const muted = Color(0xFF4A5873);

  /// The hairline round a frosted surface.
  static const hairline = Color(0xFFDCE6F3);

  /// Tint of the soft shadow under a frosted surface.
  static const shadow = Color(0xFF5B7FB0);

  /// Fill of a frosted surface.
  static Color get surface => AppColors.white.withValues(alpha: 0.88);

  /// The soft blue lift under a frosted surface.
  static List<BoxShadow> get surfaceShadow => [
    BoxShadow(
      color: shadow.withValues(alpha: 0.14),
      blurRadius: 16,
      offset: const Offset(0, 6),
    ),
  ];
}

/// Montserrat, the design's typeface. Bundled weights: 500, 600, 700.
TextStyle silkText(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: 'Montserrat',
  fontSize: size,
  fontWeight: weight,
  color: color,
);

/// A frosted surface: translucent white, light-blue hairline, soft blue
/// shadow, as the login inputs are drawn.
BoxDecoration silkSurface({double radius = 12, BoxShape? shape}) =>
    BoxDecoration(
      color: SilkColors.surface,
      shape: shape ?? BoxShape.rectangle,
      borderRadius: shape == BoxShape.circle
          ? null
          : BorderRadius.circular(radius),
      border: Border.all(color: SilkColors.hairline),
      boxShadow: SilkColors.surfaceShadow,
    );

/// The page background: the vertical blue gradient with the design's
/// translucent silk ribbons over it. The ribbons are the design's own SVG
/// (drawn 396 x 850 from -4,-4 in a 390 x 844 frame); the slight blur the
/// design puts on them is applied here, since SVG filters don't render in
/// Flutter.
class SilkBackground extends StatelessWidget {
  const SilkBackground({super.key, required this.size});

  final Size size;

  static const designWidth = 390.0;
  static const designHeight = 844.0;

  /// From this shorter side on, the art is scaled evenly to cover instead
  /// of stretched to the frame.
  static const tabletBreakpoint = 600.0;

  @override
  Widget build(BuildContext context) {
    var sx = size.width / designWidth;
    var sy = size.height / designHeight;
    var dx = 0.0;
    var dy = 0.0;
    // A phone's shape is close to the design frame's, so the art is laid
    // out exactly as in the frame. A tablet's is not (and a sideways screen
    // even less): there the art is scaled evenly to cover the screen and
    // centred, so the ribbons keep their shape instead of being squashed.
    if (size.shortestSide >= tabletBreakpoint) {
      final scale = math.max(sx, sy);
      dx = (size.width - designWidth * scale) / 2;
      dy = (size.height - designHeight * scale) / 2;
      sx = sy = scale;
    }

    return IgnorePointer(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              SilkColors.bgTop,
              SilkColors.bgMiddle,
              SilkColors.bgBottom,
            ],
            stops: [0.0, 0.45, 1.0],
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: dx - 4 * sx,
              top: dy - 4 * sy,
              width: 396 * sx,
              height: 850 * sy,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
                child: SvgPicture.asset(
                  'assets/images/login/silk_ribbons.svg',
                  fit: BoxFit.fill,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [child] laid over the [SilkBackground], which stays fixed to the screen
/// while [child] scrolls. Opaque, so it can sit under a route on its own.
class SilkBackdrop extends StatelessWidget {
  const SilkBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        SilkBackground(size: MediaQuery.sizeOf(context)),
        child,
      ],
    );
  }
}

/// Puts every page route on the silk background, around whichever
/// platform transition [inner] draws.
///
/// Registered on the light theme's [PageTransitionsTheme], so each screen
/// pushed with a `MaterialPageRoute` (and the app's first route) gets the
/// background without its own code: the light theme's scaffold colour is
/// transparent, so the silk shows through any Scaffold that doesn't set a
/// background of its own. Screens with their own look (Welcome, the photo
/// viewer) keep it by painting an opaque background.
///
/// Wrapping the page inside the transition, not behind the Navigator,
/// keeps each route opaque: two pages crossing mid-transition never show
/// through each other.
class SilkPageTransitionsBuilder extends PageTransitionsBuilder {
  const SilkPageTransitionsBuilder(this.inner);

  final PageTransitionsBuilder inner;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return inner.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      SilkBackdrop(child: child),
    );
  }
}
