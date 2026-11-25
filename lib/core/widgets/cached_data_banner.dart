import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../theme/app_colors.dart';

/// Shown above a list screen's body when it's displaying the last cached
/// response instead of a fresh one (offline, or the live fetch failed).
///
/// Deliberately quiet: saved data is still useful data, and the global
/// offline banner in `main.dart` already carries the louder warning. This
/// one only answers "why might this look out of date?", so it sits on the
/// neutral surface rather than the amber it used to use — which matched
/// nothing else in the app and read as a warning about the data itself.
Widget cachedDataBanner(BuildContext context) => Container(
  width: double.infinity,
  color: context.colors.light,
  padding: const EdgeInsets.symmetric(
    vertical: AppSpacing.md,
    horizontal: AppSpacing.lg,
  ),
  child: Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(Icons.history_rounded, size: 16, color: context.colors.slate),
      const SizedBox(width: AppSpacing.sm),
      Flexible(
        child: Text(
          'Saved from your last visit — pull to refresh.',
          style: context.text.bodySmall!.copyWith(height: 1.5),
        ),
      ),
    ],
  ),
);
