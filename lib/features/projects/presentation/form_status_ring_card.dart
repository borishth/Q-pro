import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/silk_theme.dart';
import '../project_forms.dart';
import 'project_overview_page.dart';

/// Colours for the three form groups, shared by every chart of them.
/// Checked together for colour-blind separation; each always appears with
/// a label and a number beside it.
const formStatusAvailableColor = AppColors.formAccent;
// Orange, not the theme's blue accent: blue would sit too close to the
// sky-blue Approval colour.
const formStatusInProgressColor = AppColors.statusInProgress;
const formStatusApprovalColor = AppColors.sky;

// ---------------- FORM STATUS RING CARD ----------------
//
// The form-status overview. On first show one controller drives the whole
// card: the ring sweeps from zero to the real split, the numbers count up
// from 0, and each legend bar grows to its share, so everything arrives
// together. Screen readers get the final values straight away.

class FormStatusRingCard extends StatefulWidget {
  const FormStatusRingCard({
    super.key,
    required this.stats,
    this.projectCount,
    this.activeCount,
    this.onOpen,
    this.range = StatsRange.all,
    this.onRangeChanged,
    this.silk = false,
  });

  final ProjectFormStats stats;

  /// Draw the card in the login screen's Silk Ribbon look (frosted white,
  /// navy Montserrat), for screens laid on [SilkBackground].
  final bool silk;

  /// Set on the home screen (all projects): the header reads "Across n
  /// projects" and the footer shows the project count. Left null on a
  /// single project's overview, where the footer shows open work instead.
  final int? projectCount;
  final int? activeCount;

  /// When set, the ring opens the full forms list (null) and each legend
  /// row opens its own tab.
  final void Function(FormListStatus? tab)? onOpen;

  /// The period [stats] covers, shown in the header chip.
  final StatsRange range;

  /// When set, the chip opens a menu of periods; the parent refilters and
  /// passes new [stats] and [range], and the ring sweeps in again.
  final ValueChanged<StatsRange>? onRangeChanged;

  @override
  State<FormStatusRingCard> createState() => _FormStatusRingCardState();
}

class _FormStatusRingCardState extends State<FormStatusRingCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AppMotion.chartReveal,
  )..forward();

  /// Ring and counters: a smooth decelerating sweep.
  late final Animation<double> _sweep = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.0, 0.85, curve: AppMotion.chartCurve),
  );

  /// Legend bars follow slightly behind the ring.
  late final Animation<double> _bars = CurvedAnimation(
    parent: _c,
    curve: const Interval(0.25, 1.0, curve: AppMotion.chartCurve),
  );

  VoidCallback? _open(FormListStatus? tab) {
    final open = widget.onOpen;
    return open == null ? null : () => open(tab);
  }

  @override
  void didUpdateWidget(FormStatusRingCard old) {
    super.didUpdateWidget(old);
    if (old.range != widget.range) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stats;
    final rate = s.total == 0 ? 0.0 : s.completed / s.total;
    final ratePct = (rate * 100).round();

    return _LookScope(
      silk: widget.silk,
      child: Builder(builder: (context) => _build(context, s, rate, ratePct)),
    );
  }

  Widget _build(
    BuildContext context,
    ProjectFormStats s,
    double rate,
    int ratePct,
  ) {
    final look = _Look.of(context);
    return _RingSurface(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Card header.
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Form status',
                      style: look.font(
                        context.text.titleSmall!.copyWith(color: look.heading),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.projectCount != null
                          ? 'Across ${widget.projectCount} projects'
                          : 'Every form in this project',
                      style: look.font(
                        context.text.labelLarge!.copyWith(
                          color: look.muted,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _RangeChip(range: widget.range, onChanged: widget.onRangeChanged),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Semantics(
                container: true,
                label:
                    '${widget.range == StatsRange.all ? 'Total' : 'Active'} Forms, ${s.total}',
                button: widget.onOpen != null,
                excludeSemantics: true,
                child: _Tappable(
                  onTap: _open(null),
                  child: SizedBox(
                    width: 128,
                    height: 128,
                    child: AnimatedBuilder(
                      animation: _sweep,
                      builder: (context, _) => CustomPaint(
                        painter: _RingPainter(
                          track: look.track,
                          progress: _sweep.value,
                          stroke: 14,
                          parts: [
                            (s.available, formStatusAvailableColor),
                            (s.inProgress, formStatusInProgressColor),
                            (s.approval, formStatusApprovalColor),
                          ],
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${(s.total * _sweep.value).round()}',
                                style: look.font(
                                  context.text.displayMedium!.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: look.ink,
                                    letterSpacing: -1,
                                    height: 1.05,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.range == StatsRange.all
                                    ? 'TOTAL FORMS'
                                    : 'ACTIVE FORMS',
                                style: look.font(
                                  context.mono.labelSmall!.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: look.muted,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _LegendRow(
                      color: formStatusAvailableColor,
                      label: 'Available',
                      count: s.available,
                      total: s.total,
                      grow: _bars,
                      onTap: _open(FormListStatus.available),
                    ),
                    const SizedBox(height: AppSpacing.md + 2),
                    _LegendRow(
                      color: formStatusInProgressColor,
                      label: 'In Progress',
                      count: s.inProgress,
                      total: s.total,
                      grow: _bars,
                      onTap: _open(FormListStatus.inProgress),
                    ),
                    const SizedBox(height: AppSpacing.md + 2),
                    _LegendRow(
                      color: formStatusApprovalColor,
                      label: 'Approval',
                      count: s.approval,
                      total: s.total,
                      grow: _bars,
                      onTap: _open(FormListStatus.approval),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Divider(height: 1, thickness: 1, color: look.border),
          const SizedBox(height: AppSpacing.lg),
          // Footer: two key figures side by side.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: widget.projectCount != null
                      ? Semantics(
                          container: true,
                          label:
                              'Projects, ${widget.projectCount}, '
                              '${widget.activeCount ?? 0} active',
                          excludeSemantics: true,
                          child: _Kpi(
                            label: 'PROJECTS',
                            value: '${widget.projectCount}',
                            caption: '${widget.activeCount ?? 0} active',
                          ),
                        )
                      : Semantics(
                          container: true,
                          label: 'Open work, ${s.inProgress + s.approval}',
                          excludeSemantics: true,
                          child: _Kpi(
                            label: 'OPEN WORK',
                            value: '${s.inProgress + s.approval}',
                            caption:
                                '${s.inProgress} active · ${s.approval} review',
                          ),
                        ),
                ),
                VerticalDivider(
                  width: AppSpacing.xl,
                  thickness: 1,
                  color: look.border,
                ),
                Expanded(
                  child: Semantics(
                    container: true,
                    label: 'Completed, ${s.completed}, $ratePct%',
                    excludeSemantics: true,
                    child: AnimatedBuilder(
                      animation: _sweep,
                      builder: (context, _) => _Kpi(
                        label: 'COMPLETED',
                        value: '${(ratePct * _sweep.value).round()}%',
                        caption: '${s.completed} approved',
                        progress: rate * _sweep.value,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A key figure: small caps label, a big number, then a caption, with an
/// optional green progress bar under the number.
class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.label,
    required this.value,
    required this.caption,
    this.progress,
  });

  final String label;
  final String value;
  final String caption;

  /// 0-1; draws a thin completion bar when set.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final look = _Look.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: look.font(
            context.mono.labelMedium!.copyWith(
              fontWeight: FontWeight.w700,
              color: look.muted,
              letterSpacing: 1.2,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          value,
          style: look.font(
            context.text.headlineSmall!.copyWith(
              fontWeight: FontWeight.w800,
              color: look.ink,
              height: 1.1,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (progress != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: SizedBox(
              height: 4,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: look.track)),
                  FractionallySizedBox(
                    widthFactor: progress!.clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: const ColoredBox(color: AppColors.green),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
        Text(
          caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: look.font(
            context.text.labelLarge!.copyWith(
              color: look.muted,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

/// Swatch, label, count; then a thin bar showing the share, which grows
/// in with [grow].
class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.color,
    required this.label,
    required this.count,
    required this.total,
    required this.grow,
    this.onTap,
  });

  final VoidCallback? onTap;
  final Color color;
  final String label;
  final int count;
  final int total;
  final Animation<double> grow;

  @override
  Widget build(BuildContext context) {
    final share = total == 0 ? 0.0 : count / total;
    return Semantics(
      container: true,
      label: '$label, $count',
      button: onTap != null,
      excludeSemantics: true,
      child: _Tappable(onTap: onTap, child: _content(share)),
    );
  }

  Widget _content(double share) {
    return AnimatedBuilder(
      animation: grow,
      builder: (context, _) {
        final look = _Look.of(context);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: look.font(
                        context.text.bodySmall!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: look.text,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    '${(count * grow.value).round()}',
                    style: look.font(
                      context.text.bodyLarge!.copyWith(
                        fontWeight: FontWeight.w800,
                        color: look.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs + 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      child: SizedBox(
                        height: 5,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ColoredBox(color: look.track),
                            ),
                            FractionallySizedBox(
                              widthFactor: (share * grow.value).clamp(0.0, 1.0),
                              heightFactor: 1,
                              child: ColoredBox(color: color),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text(
                      '${(share * 100 * grow.value).round()}%',
                      textAlign: TextAlign.right,
                      textHeightBehavior: const TextHeightBehavior(
                        applyHeightToFirstAscent: false,
                        applyHeightToLastDescent: false,
                      ),
                      style: look.font(
                        context.mono.labelMedium!.copyWith(
                          color: look.muted,
                          fontWeight: FontWeight.w500,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A ring of [parts] (value, colour) drawn clockwise from 12 o'clock over a
/// pale track. [progress] 0→1 reveals it as one continuous sweep. Parts
/// have flat ends with a thin gap between them.
class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.parts,
    required this.track,
    required this.stroke,
    required this.progress,
  });

  final List<(int, Color)> parts;

  /// Colour of the empty ring behind the parts.
  final Color track;
  final double stroke;
  final double progress;

  static const _full = 6.283185307179586;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (size.shortestSide - stroke) / 2;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );
    canvas.drawArc(
      rect,
      0,
      _full,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );

    final visible = parts.where((p) => p.$1 > 0).toList();
    final total = visible.fold<int>(0, (a, p) => a + p.$1);
    if (total == 0 || progress <= 0) return;

    // Flat segment ends with a thin gap of track between parts, so even a
    // small share reads as a slim arc rather than a round blob.
    final multi = visible.length > 1;
    final gapAngle = multi ? 3 / radius : 0.0;
    const minSweep = 0.06; // keeps a tiny non-zero share visible
    final reveal = _full * progress; // how much of the circle is showing
    var start = -_full / 4;
    for (final (value, color) in visible) {
      final slot = _full * value / total;
      final slotStart = start + _full / 4; // 0-based position on the circle
      start += slot;
      if (color.a == 0) continue;
      final shown = (reveal - slotStart).clamp(0.0, slot);
      if (shown <= 0) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt
        ..color = color;
      final angle0 = slotStart - _full / 4;
      if (!multi) {
        canvas.drawArc(rect, angle0, shown, false, paint);
        continue;
      }
      final sweep = math.max(shown - gapAngle, minSweep);
      canvas.drawArc(rect, angle0 + gapAngle / 2, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.stroke != stroke || old.parts != parts;
}

/// The period chip in the card header ("ALL TIME ▾"). With [onChanged] it
/// opens a menu of periods, the current one ticked; without, it's a label.
class _RangeChip extends StatelessWidget {
  const _RangeChip({required this.range, required this.onChanged});

  final StatsRange range;
  final ValueChanged<StatsRange>? onChanged;

  @override
  Widget build(BuildContext context) {
    final look = _Look.of(context);
    final chip = Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs,
        onChanged == null ? 9 : 5,
        AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: look.chipFill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: look.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            range.label.toUpperCase(),
            style: look.font(
              context.mono.labelSmall!.copyWith(
                fontWeight: FontWeight.w700,
                color: look.ink,
                letterSpacing: 1,
              ),
            ),
          ),
          if (onChanged != null)
            Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: look.ink),
        ],
      ),
    );
    final change = onChanged;
    if (change == null) return chip;

    return PopupMenuButton<StatsRange>(
      tooltip: 'Time period',
      initialValue: range,
      onSelected: change,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: look.silk ? AppColors.white : context.colors.card,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: look.border),
      ),
      itemBuilder: (context) => [
        for (final r in StatsRange.values)
          PopupMenuItem(
            value: r,
            height: 40,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    r.label,
                    style: look.font(
                      context.text.bodyMedium!.copyWith(
                        fontWeight: r == range
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: r == range ? look.ink : look.text,
                      ),
                    ),
                  ),
                ),
                if (r == range)
                  Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: look.silk ? SilkColors.navy : context.colors.orange2,
                  ),
              ],
            ),
          ),
      ],
      child: chip,
    );
  }
}

/// Adds a press effect and tap only when [onTap] is set.
class _Tappable extends StatelessWidget {
  const _Tappable({required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return child;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: child,
      ),
    );
  }
}

class _RingSurface extends StatelessWidget {
  const _RingSurface({required this.child, required this.padding});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: _Look.of(context).silk
          ? silkSurface(radius: AppRadius.lg)
          : BoxDecoration(
              color: context.colors.card,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: context.colors.border),
              boxShadow: context.colors.softShadow,
            ),
      child: child,
    );
  }
}

/// Which look the card's pieces draw in, set once by [FormStatusRingCard].
class _LookScope extends InheritedWidget {
  const _LookScope({required this.silk, required super.child});

  final bool silk;

  @override
  bool updateShouldNotify(_LookScope old) => old.silk != silk;
}

/// The card's colours and type, either the app theme's or the Silk Ribbon
/// look's. The three status colours are data colours and stay the same in
/// both.
class _Look {
  const _Look._(this.silk, this._p);

  factory _Look.of(BuildContext context) => _Look._(
    context.dependOnInheritedWidgetOfExactType<_LookScope>()?.silk ?? false,
    context.colors,
  );

  final bool silk;
  final AppPalette _p;

  Color get heading => silk ? SilkColors.navy : _p.heading;
  Color get ink => silk ? SilkColors.navy : _p.ink;
  Color get text => silk ? SilkColors.ink : _p.text;
  Color get muted => silk ? SilkColors.muted : _p.muted;
  Color get border => silk ? SilkColors.hairline : _p.border;
  Color get track => silk ? const Color(0xFFE8EFF8) : _p.light;
  Color get chipFill => silk ? AppColors.white : _p.light;

  /// In the silk look every label is Montserrat, as on the login screen,
  /// held to its bundled 500-700 weights.
  TextStyle font(TextStyle s) {
    if (!silk) return s;
    final w = s.fontWeight ?? FontWeight.w500;
    return s.copyWith(
      fontFamily: 'Montserrat',
      fontWeight: w.value > 700
          ? FontWeight.w700
          : w.value < 500
          ? FontWeight.w500
          : w,
    );
  }
}
