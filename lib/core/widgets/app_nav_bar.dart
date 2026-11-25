import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../theme/app_colors.dart';
import 'scale_button.dart';

/// Reusable navy header bar (ported from the ConstructionHub design
/// system): a circular back button, a title + small mono breadcrumb line,
/// and an optional trailing action. Used in place of a plain [AppBar] on
/// screens restyled to match that design — [onBack] defaults to
/// [Navigator.pop] since this app navigates with [Navigator], not a router.
class AppNavBar extends StatelessWidget {
  const AppNavBar({
    super.key,
    required this.title,
    this.breadcrumb,
    this.onBack,
    this.trailing,
    this.backgroundColor,
    this.showBack = true,
  });

  final String title;
  final String? breadcrumb;
  final VoidCallback? onBack;
  final Widget? trailing;
  final Color? backgroundColor;

  /// False on a screen that is a tab of the home screen's bottom bar:
  /// there is nothing behind it to go back to.
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: backgroundColor ?? context.colors.navy,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Row(
        children: [
          if (showBack) ...[
            ScaleButton(
              onTap: onBack ?? () => Navigator.of(context).pop(),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.white.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.chevron_left_rounded,
                  color: AppColors.white,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.white,
                    letterSpacing: 0.01,
                  ),
                ),
                if (breadcrumb != null)
                  Text(
                    breadcrumb!,
                    style: context.mono.labelLarge!.copyWith(
                      color: AppColors.white.withValues(alpha: 0.55),
                      fontWeight: FontWeight.w400,
                    ),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
