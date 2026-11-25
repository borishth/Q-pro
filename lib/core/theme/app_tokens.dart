import 'package:flutter/animation.dart';

/// Spacing scale. Everything is built on 8-pt steps (8 / 16 / 24 / 32);
/// [xs] and [md] are the two half-steps allowed for tight inline gaps
/// (icon-to-label, chip padding). Use these instead of raw numbers.
class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Padding around a screen's content.
  static const double screen = lg;

  /// Padding inside a card.
  static const double card = lg;
}

/// Corner radii.
class AppRadius {
  AppRadius._();

  /// Small chips, icon tiles, badges.
  static const double sm = 8;

  /// Buttons, inputs, list rows inside a card.
  static const double md = 12;

  /// Cards, sheets, dialogs.
  static const double lg = 16;

  /// Large showcase cards (the welcome screen's swipeable cards).
  static const double hero = 28;

  /// Large hero surfaces (the home header's bottom curve).
  static const double xl = 32;

  /// Fully rounded capsule.
  static const double pill = 999;
}

/// Fixed component sizes.
class AppSizes {
  AppSizes._();

  /// Height of every full-size button.
  static const double button = 52;

  /// Compact square icon buttons in headers and rows.
  static const double iconButton = 36;

  /// Space a scrolling screen leaves at its end so the last item can scroll
  /// clear of the floating bottom bar (bar 64 + margin 12 + breathing room).
  /// Add the device's bottom safe-area inset on top.
  static const double floatingBarClearance = 104;
}

/// Motion. Every state-change animation uses one of these durations
/// (200-350 ms) with [curve], so the app moves at one consistent pace.
class AppMotion {
  AppMotion._();

  static const Duration fast = Duration(milliseconds: 200);
  static const Duration medium = Duration(milliseconds: 250);
  static const Duration slow = Duration(milliseconds: 350);

  /// The standard curve for state changes.
  static const Curve curve = Curves.easeInOut;

  /// Chart reveals (rings and bars drawing in, numbers counting up from 0).
  /// Deliberately slower than state changes so the count is easy to follow.
  static const Duration chartReveal = Duration(milliseconds: 1600);

  /// Starts quick and settles gently onto the final value, like a counter.
  static const Curve chartCurve = Curves.easeOutCubic;
}
