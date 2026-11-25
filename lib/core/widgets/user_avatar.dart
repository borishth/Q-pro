import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../theme/app_colors.dart';

/// A circular gradient avatar showing up to two initials — the dashboard
/// header, sticky mini-header, and Profile screen all use the same one.
class UserAvatar extends StatelessWidget {
  final double radius;
  final String initials;

  const UserAvatar({super.key, required this.radius, required this.initials});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: radius * 2,
      height: radius * 2,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: context.colors.gradientNavy),
        boxShadow: AppColors.glowMedium(context.colors.navy),
      ),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: context.text.bodyLarge!.copyWith(
          fontSize: radius * 0.7,
          fontWeight: FontWeight.w800,
          color: AppColors.white,
        ),
      ),
    );
  }
}
