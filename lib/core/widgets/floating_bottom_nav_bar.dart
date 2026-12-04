import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../theme/app_colors.dart';
import '../theme/silk_theme.dart';
import 'scale_button.dart';

/// Floating frosted-glass pill nav bar. Purely presentational — the caller
/// decides what each tap means via [onTap]; use with `Scaffold(extendBody:
/// true)` so page content scrolls behind it instead of being pushed up.
class FloatingBottomNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  /// Optional live count badge per item index — the caller owns the
  /// listenable, so this widget stays presentational. A count of 0 hides
  /// the badge.
  final Map<int, ValueListenable<int>> badges;

  /// Optional fixed count per item index, always shown (0 included). For
  /// tab-style use, where every option's count matters.
  final Map<int, int> counts;

  /// Badge fill. Red for alerts (default); the app's orange for plain counts.
  final Color badgeColor;

  /// The buttons to show. Defaults to the dashboard's four destinations.
  final List<FloatingNavItem> items;

  /// Show a small caption under every unselected icon. For bars where
  /// nothing may be selected yet (pass a [currentIndex] of -1), so the
  /// options are readable without tapping each one.
  final bool showLabels;

  /// Fill of the current item's capsule in light mode. Defaults to
  /// [AppColors.navCapsule].
  final Color? capsuleColor;

  /// Draw the bar in the login screen's Silk Ribbon look (frosted white,
  /// light-blue hairline, navy capsule, Montserrat), for screens laid on
  /// [SilkBackground]. Overrides [capsuleColor] and ignores dark mode.
  final bool silk;

  const FloatingBottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.badges = const {},
    this.counts = const {},
    this.badgeColor = AppColors.red,
    this.items = dashboardNavItems,
    this.showLabels = false,
    this.capsuleColor,
    this.silk = false,
  });

  /// Home, Services (the project list), Chatboard, Drafts. (Analytics and
  /// Calendar live on the home screen — Analytics as a section, Calendar as
  /// a Your Workspace tile — so they have no tab.)
  static const dashboardNavItems = [
    FloatingNavItem(
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Home',
    ),
    FloatingNavItem(
      icon: Icons.apartment_outlined,
      activeIcon: Icons.apartment_rounded,
      label: 'Services',
    ),
    FloatingNavItem(
      icon: Icons.send_outlined,
      activeIcon: Icons.send_rounded,
      svgAsset: 'assets/images/paper-plane.svg',
      label: 'Chatboard',
    ),
    FloatingNavItem(
      icon: Icons.pending_actions_outlined,
      activeIcon: Icons.pending_actions_rounded,
      label: 'Drafts',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark && !silk;
    final capsule = silk
        ? SilkColors.navy
        : dark
        ? AppColors.white
        : (capsuleColor ?? AppColors.navCapsule);
    final onCapsule = dark ? const Color(0xFF0F172A) : AppColors.white;
    final idle = silk
        ? SilkColors.muted
        : dark
        ? const Color(0xFF94A3B8)
        : AppColors.navIcon;

    return Container(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          height: 64,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(36),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                decoration: silk
                    // The login inputs' frosted white, a touch more see-
                    // through so the page shows under the blur.
                    ? BoxDecoration(
                        color: AppColors.white.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(36),
                        border: Border.all(color: SilkColors.hairline),
                        boxShadow: SilkColors.surfaceShadow,
                      )
                    : BoxDecoration(
                        // Frosted white glass; dark capsule for the current
                        // item.
                        color: dark
                            ? AppColors.white.withValues(alpha: 0.08)
                            : AppColors.white.withValues(alpha: 0.32),
                        borderRadius: BorderRadius.circular(36),
                        border: Border.all(
                          color: AppColors.white.withValues(
                            alpha: dark ? 0.14 : 0.50,
                          ),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(items.length, (index) {
                    final isSelected = index == currentIndex;
                    // Unselected with captions on: icon above a small label.
                    final stacked = showLabels && !isSelected;
                    final item = items[index];

                    final count = counts[index];
                    // The current item takes the room its label needs; the
                    // others keep their icon's width. Flexible: on a narrow
                    // phone the current label clips instead of overflowing
                    // the pill. With captions on, all items share the room.
                    final Widget button = Semantics(
                      button: true,
                      selected: isSelected,
                      label: count == null
                          ? item.label
                          : '${item.label}, $count',
                      excludeSemantics: true,
                      child: ScaleButton(
                        onTap: () => onTap(index),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: AnimatedScale(
                                  scale: isSelected ? 1.0 : 0.3,
                                  duration: const Duration(milliseconds: 400),
                                  curve: const _ClampedCurve(
                                    Cubic(0.34, 1.56, 0.64, 1.0),
                                  ),
                                  child: AnimatedOpacity(
                                    opacity: isSelected ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 400),
                                    curve: Curves.easeOut,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: capsule,
                                        borderRadius: BorderRadius.circular(30),
                                        boxShadow: [
                                          BoxShadow(
                                            color:
                                                (silk
                                                        ? SilkColors.navy
                                                        : const Color(
                                                            0xFF0F172A,
                                                          ))
                                                    .withValues(
                                                      alpha: silk ? 0.28 : 0.20,
                                                    ),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: stacked ? 10 : 14,
                                  vertical: stacked ? 2 : 8,
                                ),
                                child: Flex(
                                  direction: stacked
                                      ? Axis.vertical
                                      : Axis.horizontal,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 250,
                                          ),
                                          transitionBuilder:
                                              (child, animation) =>
                                                  ScaleTransition(
                                                    scale: animation,
                                                    child: child,
                                                  ),
                                          child: _NavIcon(
                                            key: ValueKey(
                                              '${item.label}_$isSelected',
                                            ),
                                            item: item,
                                            selected: isSelected,
                                            color: isSelected
                                                ? onCapsule
                                                : idle,
                                          ),
                                        ),
                                        if (badges[index] != null)
                                          Positioned(
                                            right: -6,
                                            top: -5,
                                            child: _CountBadge(
                                              count: badges[index]!,
                                              color: badgeColor,
                                            ),
                                          ),
                                        if (count != null)
                                          Positioned(
                                            right: -8,
                                            top: -6,
                                            child: _BadgePill(
                                              value: count,
                                              color: badgeColor,
                                            ),
                                          ),
                                      ],
                                    ),
                                    Flexible(
                                      child: AnimatedOpacity(
                                        duration: const Duration(
                                          milliseconds: 300,
                                        ),
                                        curve: Curves.ease,
                                        opacity: isSelected || stacked
                                            ? 1.0
                                            : 0.0,
                                        child: ClipRect(
                                          child: AnimatedAlign(
                                            duration: const Duration(
                                              milliseconds: 450,
                                            ),
                                            curve: const _ClampedCurve(
                                              Cubic(0.34, 1.56, 0.64, 1.0),
                                            ),
                                            alignment: stacked
                                                ? Alignment.center
                                                : Alignment.centerLeft,
                                            widthFactor: isSelected || stacked
                                                ? 1.0
                                                : 0.0,
                                            child: Padding(
                                              padding: stacked
                                                  ? const EdgeInsets.only(
                                                      top: 3,
                                                    )
                                                  : const EdgeInsets.only(
                                                      left: 6.0,
                                                    ),
                                              child: Text(
                                                item.label,
                                                maxLines: 1,
                                                softWrap: false,
                                                overflow: TextOverflow.clip,
                                                style: context.text.bodyLarge!
                                                    .copyWith(
                                                      fontFamily: silk
                                                          ? 'Montserrat'
                                                          : null,
                                                      fontSize: stacked
                                                          ? 10
                                                          : 13,
                                                      fontWeight:
                                                          stacked || silk
                                                          ? FontWeight.w700
                                                          : FontWeight.w800,
                                                      color: stacked
                                                          ? idle
                                                          : onCapsule,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                    return isSelected || showLabels
                        ? Flexible(child: button)
                        : button;
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An item's 22 px icon: its SVG when it has one, else the Material icon.
class _NavIcon extends StatelessWidget {
  const _NavIcon({
    super.key,
    required this.item,
    required this.selected,
    required this.color,
  });

  final FloatingNavItem item;
  final bool selected;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final svg = item.svgAsset;
    if (svg != null) {
      return SvgPicture.asset(
        svg,
        width: 22,
        height: 22,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
    }
    return Icon(selected ? item.activeIcon : item.icon, color: color, size: 22);
  }
}

/// Small red count pill that rides on a nav icon's top-right corner.
class _CountBadge extends StatelessWidget {
  final ValueListenable<int> count;
  final Color color;

  const _CountBadge({required this.count, required this.color});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: count,
      builder: (context, value, _) {
        if (value == 0) return const SizedBox.shrink();
        return _BadgePill(value: value, color: color);
      },
    );
  }
}

/// The badge itself: a small count pill with a white ring.
class _BadgePill extends StatelessWidget {
  final int value;
  final Color color;

  const _BadgePill({required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      constraints: const BoxConstraints(minWidth: 16),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.white, width: 1.5),
      ),
      child: Text(
        value > 99 ? '99+' : '$value',
        textAlign: TextAlign.center,
        style: context.text.labelSmall!.copyWith(
          fontWeight: FontWeight.w800,
          color: AppColors.white,
        ),
      ),
    );
  }
}

class _ClampedCurve extends Curve {
  final Curve curve;
  const _ClampedCurve(this.curve);

  @override
  double transformInternal(double t) {
    return curve.transform(t).clamp(0.0, 1.0);
  }
}

/// One button on [FloatingBottomNavBar].
class FloatingNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  /// An SVG drawn instead of [icon]/[activeIcon] (tinted to the item's
  /// colour), for icons that aren't in Material's set.
  final String? svgAsset;

  const FloatingNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.svgAsset,
  });
}
