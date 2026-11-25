import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

enum AppButtonVariant {
  /// Filled with the accent: the main action on a screen.
  primary,

  /// Outlined: the secondary action beside a primary one.
  secondary,

  /// Filled red: destructive actions (log out, delete).
  danger,
}

/// The app's standard button: 52 tall, radius 12, full width by default.
///
/// While [loading] is true the label cross-fades to a spinner and taps are
/// ignored, so a submit can't be sent twice.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon = false,
    this.variant = AppButtonVariant.primary,
    this.loading = false,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// Puts [icon] after the label (e.g. "Next →") instead of before it.
  final bool trailingIcon;
  final AppButtonVariant variant;
  final bool loading;

  /// Stretch to the available width.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (Color bg, Color fg) = switch (variant) {
      AppButtonVariant.primary => (colors.orange, colors.onAccent),
      AppButtonVariant.secondary => (colors.card, colors.ink),
      AppButtonVariant.danger => (AppColors.red, AppColors.white),
    };

    final content = AnimatedSwitcher(
      duration: AppMotion.fast,
      switchInCurve: AppMotion.curve,
      switchOutCurve: AppMotion.curve,
      child: loading
          ? SizedBox(
              key: const ValueKey('loading'),
              height: 20,
              width: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          : Row(
              key: const ValueKey('label'),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null && !trailingIcon) ...[
                  Icon(icon, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (icon != null && trailingIcon) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Icon(icon, size: 18),
                ],
              ],
            ),
    );

    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, AppSizes.button)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) && !loading
            ? bg.withValues(alpha: 0.45)
            : bg,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) && !loading
            ? fg.withValues(alpha: 0.7)
            : fg,
      ),
      side: variant == AppButtonVariant.secondary
          ? WidgetStatePropertyAll(BorderSide(color: colors.border, width: 1.5))
          : null,
      textStyle: WidgetStatePropertyAll(context.text.titleSmall),
    );

    final button = variant == AppButtonVariant.secondary
        ? OutlinedButton(
            onPressed: loading ? null : onPressed,
            style: style,
            child: content,
          )
        : FilledButton(
            onPressed: loading ? null : onPressed,
            style: style,
            child: content,
          );

    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}
