import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// A soft shimmer that sweeps across its [child]'s placeholder shapes while
/// content loads. Wrap [SkeletonBox]es (or a [SkeletonList]) in it.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.colors.border.withValues(alpha: 0.55);
    final highlight = context.colors.card;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) {
          final dx = (_c.value * 2 - 0.5) * bounds.width;
          return LinearGradient(
            colors: [base, highlight, base],
            stops: const [0.1, 0.3, 0.5],
            transform: _Slide(dx),
          ).createShader(bounds);
        },
        child: child,
      ),
    );
  }
}

class _Slide extends GradientTransform {
  const _Slide(this.dx);
  final double dx;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(dx, 0, 0);
}

/// One grey placeholder shape.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = AppRadius.sm,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.colors.border,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// A shimmering list of card-shaped placeholders, shown instead of a
/// spinner while a list screen loads, so the layout doesn't jump when the
/// real cards arrive.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.itemCount = 6, this.semanticLabel});

  final int itemCount;

  /// Announced to screen readers (e.g. "Loading projects").
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel ?? 'Loading',
      child: Shimmer(
        // A plain column (clipped, never scrolls): it is a placeholder, not
        // a list, so it never competes with the real list's scrolling.
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(AppSpacing.screen),
          child: Column(
            children: [
              for (var i = 0; i < itemCount; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.md),
                const _SkeletonCard(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.card),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.colors.border),
      ),
      child: const Row(
        children: [
          SkeletonBox(width: 44, height: 44, radius: AppRadius.md),
          SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(height: 14),
                SizedBox(height: AppSpacing.sm),
                FractionallySizedBox(
                  widthFactor: 0.6,
                  child: SkeletonBox(height: 10),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
