import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../theme/app_colors.dart';

/// Status tag pill (ported from the ConstructionHub design system): a small
/// dot + label, e.g. "IN PROGRESS" / "PAUSED" / "CRITICAL".
enum TagType { green, yellow, red }

class StatusTag extends StatelessWidget {
  const StatusTag({super.key, required this.label, required this.type});

  final String label;
  final TagType type;

  Color _bg(BuildContext context) => switch (type) {
    TagType.green => context.colors.tagGreenBg,
    TagType.yellow => context.colors.tagYellowBg,
    TagType.red => context.colors.tagRedBg,
  };

  Color _fg(BuildContext context) => switch (type) {
    TagType.green => AppColors.green,
    TagType.yellow => context.colors.warningText,
    TagType.red => AppColors.red,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: _bg(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: _fg(context).withValues(alpha: 0.16),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.only(right: AppSpacing.sm),
            decoration: BoxDecoration(
              color: _fg(context),
              shape: BoxShape.circle,
            ),
          ),
          Text(
            label,
            style: context.mono.labelMedium!.copyWith(
              fontWeight: FontWeight.w600,
              color: _fg(context),
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
