import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/theme/app_colors.dart';

/// Decorative map tile for a project: a pastel gradient with a faint grid
/// and a pin. There is no real geo data behind it. The gradient is picked
/// by [index] so neighbouring projects look different, and the same
/// project gets the same tile on the list and on its overview.
class ProjectMapThumbnail extends StatelessWidget {
  const ProjectMapThumbnail({
    super.key,
    required this.index,
    this.height = 80,
    this.heroTag,
  });

  final int index;
  final double height;

  /// When set, the tile flies between screens that show the same project
  /// (the projects list and the project's overview).
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final gradient =
        AppColors.mapGradients[index.abs() % AppColors.mapGradients.length];
    final tile = Container(
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: CustomPaint(painter: _GridPainter(), size: Size.infinite),
          ),
          const Center(child: _MapPin()),
        ],
      ),
    );
    return heroTag == null ? tile : Hero(tag: heroTag!, child: tile);
  }
}

class _MapPin extends StatelessWidget {
  const _MapPin();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: context.colors.orange,
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.location_on, color: context.colors.onAccent, size: 12),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.mapArea
      ..strokeWidth = 1;
    const step = 20.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => false;
}
