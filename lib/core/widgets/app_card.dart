import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// The app's standard card: container fill, 16 radius, hairline border and
/// a soft shadow, with 16 padding inside.
///
/// When [onTap] is set the card is tappable: a Material ripple spreads
/// from the touch point and the card presses in slightly, then springs
/// back, so every tappable card gives the same feedback.
class AppCard extends StatefulWidget {
  const AppCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.card),
    this.margin,
    this.color,
    this.borderColor,
    this.radius = AppRadius.lg,
    this.shadow,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;

  /// Fill; defaults to the palette's container colour.
  final Color? color;

  /// Border; defaults to the palette's border colour. Transparent hides it.
  final Color? borderColor;
  final double radius;

  /// Shadow; defaults to the palette's soft shadow.
  final List<BoxShadow>? shadow;

  /// Read out by screen readers in place of the card's text, when set.
  final String? semanticLabel;

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = BorderRadius.circular(widget.radius);

    Widget card = AnimatedScale(
      scale: _pressed ? 0.98 : 1,
      duration: AppMotion.fast,
      curve: AppMotion.curve,
      child: Container(
        margin: widget.margin,
        decoration: BoxDecoration(
          color: widget.color ?? colors.card,
          borderRadius: radius,
          border: Border.all(color: widget.borderColor ?? colors.border),
          boxShadow: widget.shadow ?? colors.softShadow,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: widget.onTap == null
                ? null
                : (pressed) => setState(() => _pressed = pressed),
            borderRadius: radius,
            child: Padding(padding: widget.padding, child: widget.child),
          ),
        ),
      ),
    );

    if (widget.semanticLabel != null) {
      card = Semantics(
        button: widget.onTap != null,
        label: widget.semanticLabel,
        excludeSemantics: true,
        child: card,
      );
    }
    return card;
  }
}
