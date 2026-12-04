import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart' show NetworkException;
import 'package:q_pro/core/widgets/app_card.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/cache_fallback.dart';
import '../../../core/network/session.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/silk_theme.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/status_tag.dart';
import '../../projects/models/project.dart';
import '../../projects/project_forms.dart';
import '../../projects/project_forms_source.dart';
import '../../projects/presentation/form_status_ring_card.dart';
import '../../projects/presentation/project_overview_page.dart';
import '../../projects/presentation/projects_page.dart';

// ---------------- HOME: PROJECT ANALYTICS ----------------
//
// The dashboard's analytics block: one summary across every project, then
// one card per project. The counts come from the same loader and the same
// grouping as each project's overview and forms list, so the numbers on
// home always agree with what you see after tapping in.

/// Bar and legend colours for the three form groups. Checked for
/// colour-blind separation as a set; the labels and counts beside them
/// carry the meaning, so colour is never the only cue.
const _availableColor = formStatusAvailableColor;
const _inProgressColor = formStatusInProgressColor;
const _approvalColor = formStatusApprovalColor;

typedef ProjectFormsLoader = Future<ProjectFormsLoad> Function(Project project);

/// Lets the dashboard's pull-to-refresh reload the analytics and wait for
/// it, without reaching into the widget's state.
class HomeAnalyticsController {
  Future<void> Function()? _reload;

  /// Reloads the analytics if they're on screen; otherwise does nothing.
  Future<void> reload() => _reload?.call() ?? Future<void>.value();
}

class HomeProjectAnalytics extends StatefulWidget {
  const HomeProjectAnalytics({
    super.key,
    this.projects,
    this.loadForms = loadProjectForms,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.xl,
      AppSpacing.lg,
      0,
    ),
    this.clock = DateTime.now,
    this.controller,
    this.reloadWhen,
  });

  final HomeAnalyticsController? controller;

  /// Something that, when it fires, means fresher data is on the device
  /// (an offline download finishing, say) — the analytics reload.
  final Listenable? reloadWhen;

  /// "Now" for the time filter; tests pass a fixed date.
  final DateTime Function() clock;

  /// Space around the section. The dashboard places it inside its header
  /// box, which already has side padding, so it passes a smaller value.
  final EdgeInsets padding;

  /// Defaults to the signed-in user's projects, from the server or the last
  /// cached list when offline.
  final List<Project>? projects;
  final ProjectFormsLoader loadForms;

  @override
  State<HomeProjectAnalytics> createState() => _HomeProjectAnalyticsState();
}

class _HomeProjectAnalyticsState extends State<HomeProjectAnalytics> {
  late List<Project> projects;
  Map<String, ProjectFormStats>? stats;

  /// Every project's forms, kept so the time filter can recount them.
  List<ProjectFormEntry> allEntries = const [];

  /// The period the ring card covers. By Project stays all time.
  StatsRange range = StatsRange.all;
  String? error;

  /// Some of what's shown came from this device's saved copy.
  bool fromCache = false;

  bool _wasOnline = isOnline.value;
  Future<void>? _loading;

  @override
  void initState() {
    super.initState();
    widget.controller?._reload = load;
    isOnline.addListener(_onConnectivityChanged);
    widget.reloadWhen?.addListener(_onFresherData);
    load();
  }

  @override
  void dispose() {
    if (widget.controller?._reload == load) widget.controller?._reload = null;
    isOnline.removeListener(_onConnectivityChanged);
    widget.reloadWhen?.removeListener(_onFresherData);
    super.dispose();
  }

  /// Back online: what's on screen may be a saved copy, so fetch it fresh
  /// without the user having to find the Retry button.
  void _onConnectivityChanged() {
    final online = isOnline.value;
    if (online && !_wasOnline) unawaited(load());
    _wasOnline = online;
  }

  void _onFresherData() => unawaited(load());

  Future<Fetched<List<Project>>> _loadProjects() async {
    if (widget.projects != null) return Fetched(widget.projects!);
    return liveOrCached(infrive.listProjects, infrive.cachedProjects);
  }

  /// One load at a time: a reconnect and a pull-to-refresh landing
  /// together share the pass in flight.
  Future<void> load() =>
      _loading ??= _load().whenComplete(() => _loading = null);

  Future<void> _load() async {
    try {
      final loaded = await _loadProjects();
      final all = await Future.wait([
        for (final p in loaded.value) widget.loadForms(p),
      ]);
      if (!mounted) return;
      setState(() {
        projects = loaded.value;
        error = null;
        fromCache = loaded.fromCache || all.any((l) => l.fromCache);
        allEntries = [for (final l in all) ...l.entries];
        stats = {
          for (var i = 0; i < projects.length; i++)
            projects[i].name: ProjectFormStats.of(all[i].entries),
        };
      });
    } on NetworkException {
      // Offline with nothing saved yet. Keep whatever is already showing.
      if (mounted && stats == null) {
        setState(
          () => error =
              "You're offline. Analytics will show once this "
              'phone has been online.',
        );
      }
    } catch (_) {
      if (mounted && stats == null) {
        setState(() => error = "Couldn't load project analytics.");
      }
    }
  }

  List<ProjectFormEntry> get _inRange =>
      entriesIn(allEntries, range, widget.clock());

  void _openProject(Project p) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ProjectOverviewPage(project: p, index: projects.indexOf(p)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Analytics',
                  style: context.text.titleMedium!.copyWith(
                    fontWeight: FontWeight.w800,
                    color: context.colors.heading,
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'See all projects',
                excludeSemantics: true,
                child: ScaleButton(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ProjectsPage()),
                  ),
                  child: Text(
                    'See all',
                    style: context.text.bodySmall!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: context.colors.orange2,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (fromCache && stats != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Icon(
                  Icons.history_rounded,
                  size: 14,
                  color: context.colors.muted,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'Saved from your last visit',
                    style: context.text.bodySmall!.copyWith(
                      color: context.colors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          if (error != null)
            _ErrorCard(message: error!, onRetry: load)
          else if (stats == null)
            const _LoadingCard()
          else ...[
            FormStatusRingCard(
              silk: true,
              stats: ProjectFormStats.of(_inRange),
              range: range,
              onRangeChanged: (r) => setState(() => range = r),
              projectCount: projects.length,
              activeCount: projects.where((p) => p.isActive).length,
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                const Expanded(child: _SectionCaption('BY PROJECT')),
                Text(
                  '${projects.length} ${projects.length == 1 ? 'project' : 'projects'}',
                  style: context.mono.labelMedium!.copyWith(
                    color: context.colors.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final p in projects) ...[
              _ProjectCard(
                project: p,
                stats: stats![p.name]!,
                onTap: () => _openProject(p),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
          ],
        ],
      ),
    );
  }
}

class _SectionCaption extends StatelessWidget {
  const _SectionCaption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    // The login form's field-label style, as on the rest of Home.
    style: silkText(
      12.5,
      FontWeight.w700,
      SilkColors.navy,
    ).copyWith(letterSpacing: 0.5),
  );
}

// ---------------- PER PROJECT ----------------

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.stats,
    required this.onTap,
  });

  final Project project;
  final ProjectFormStats stats;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final percent = stats.total == 0
        ? 0
        : (stats.completed / stats.total * 100).round();
    final title = project.projectName.isNotEmpty
        ? project.projectName
        : project.name;
    final location = project.location ?? '';

    return Semantics(
      button: true,
      label:
          '$title, ${stats.total} forms, ${stats.available} available, '
          '${stats.inProgress} in progress, ${stats.approval} in approval',
      excludeSemantics: true,
      child: _Surface(
        onTap: onTap,
        padding: const EdgeInsets.all(AppSpacing.card),
        // Flatter than the analytics card above it: tighter corners and a
        // light contact shadow.
        radius: AppRadius.md,
        shadow: [
          BoxShadow(
            color: context.colors.heading.withValues(alpha: 0.05),
            blurRadius: 3,
            offset: const Offset(0, 2),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: project icon, name, code + location, status.
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: context.colors.light,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Icon(
                    Icons.apartment_rounded,
                    size: 20,
                    color: context.colors.orange,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.titleSmall!.copyWith(
                                color: context.colors.heading,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          StatusTag(
                            label:
                                (project.status.isNotEmpty
                                        ? project.status
                                        : (project.isActive
                                              ? 'Active'
                                              : 'Inactive'))
                                    .toUpperCase(),
                            type: project.isActive
                                ? TagType.green
                                : TagType.red,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      _MetaLine(code: project.projectCode, location: location),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Divider(height: 1, color: context.colors.border),
            const SizedBox(height: AppSpacing.md),
            // Progress: forms total and share completed, then the bar.
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${stats.total} ${stats.total == 1 ? 'form' : 'forms'}',
                    style: context.text.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w600,
                      color: context.colors.text,
                    ),
                  ),
                ),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$percent%',
                        style: context.text.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w800,
                          color: context.colors.orange,
                        ),
                      ),
                      TextSpan(
                        text: ' complete',
                        style: context.text.bodySmall!.copyWith(
                          color: context.colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            _SegmentedBar(stats: stats, height: 10),
            const SizedBox(height: AppSpacing.md),
            // What the bar is made of: one column per status, so each
            // project's split can be read at a glance.
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _Count(
                    color: _availableColor,
                    value: stats.available,
                    label: 'Available',
                  ),
                ),
                Expanded(
                  child: _Count(
                    color: _inProgressColor,
                    value: stats.inProgress,
                    label: 'In progress',
                  ),
                ),
                Expanded(
                  child: _Count(
                    color: _approvalColor,
                    value: stats.approval,
                    label: 'Approval',
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: context.colors.slate,
                  size: 20,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "PRJ-0001 · 📍 Guwahati, Assam" under a project's name.
class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.code, required this.location});

  final String code;
  final String location;

  @override
  Widget build(BuildContext context) {
    final style = context.mono.labelLarge!.copyWith(
      color: context.colors.muted,
      fontWeight: FontWeight.w500,
    );
    return Row(
      children: [
        if (code.isNotEmpty)
          Flexible(
            child: Text(
              code,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        if (code.isNotEmpty && location.isNotEmpty) Text('  ·  ', style: style),
        if (location.isNotEmpty) ...[
          Icon(
            Icons.location_on_outlined,
            size: 12,
            color: context.colors.muted,
          ),
          const SizedBox(width: 2),
          Flexible(
            child: Text(
              location,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ],
    );
  }
}

/// One column of a project's split: a coloured dot and the status name,
/// then its count in bold.
class _Count extends StatelessWidget {
  const _Count({required this.color, required this.value, required this.label});

  final Color color;
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelLarge!.copyWith(
                  fontWeight: FontWeight.w400,
                  color: context.isDark
                      ? AppColors.navIconDark
                      : AppColors.navIcon,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Text(
            '$value',
            // Each count in its status colour, matching its dot and bar.
            style: context.text.titleSmall!.copyWith(
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------- SHARED ----------------

/// Available / In Progress / Approval as one bar, each part sized by its
/// share, with a 2px gap between parts and rounded outer ends.
class _SegmentedBar extends StatelessWidget {
  const _SegmentedBar({required this.stats, required this.height});

  final ProjectFormStats stats;
  final double height;

  @override
  Widget build(BuildContext context) {
    final parts = [
      (stats.available, _availableColor),
      (stats.inProgress, _inProgressColor),
      (stats.approval, _approvalColor),
    ].where((p) => p.$1 > 0).toList();

    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: parts.isEmpty
            ? ColoredBox(color: context.colors.light)
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: AppMotion.chartReveal,
                curve: AppMotion.chartCurve,
                builder: (context, t, _) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < parts.length; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        flex: (parts[i].$1 * 1000 * t).round().clamp(
                          1,
                          1 << 30,
                        ),
                        child: ColoredBox(color: parts[i].$2),
                      ),
                    ],
                    // Grows the bar in from the left on first show.
                    if (t < 1)
                      Expanded(
                        flex: (stats.total * 1000 * (1 - t)).round().clamp(
                          1,
                          1 << 30,
                        ),
                        child: ColoredBox(color: context.colors.light),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Surface extends StatelessWidget {
  const _Surface({
    required this.child,
    required this.padding,
    this.onTap,
    this.radius = AppRadius.lg,
    this.shadow,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;

  /// Defaults to the palette's soft shadow.
  final List<BoxShadow>? shadow;

  /// Makes the whole card tappable (ripple + press).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Frosted, like every surface on the Home tab's silk background.
    return AppCard(
      onTap: onTap,
      padding: padding,
      radius: radius,
      color: SilkColors.surface,
      borderColor: SilkColors.hairline,
      shadow: shadow ?? SilkColors.surfaceShadow,
      child: child,
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    return _Surface(
      padding: EdgeInsets.all(AppSpacing.xl),
      child: Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: context.colors.orange,
          ),
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return _Surface(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: AppColors.red),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: context.text.bodyMedium!.copyWith(
                color: context.colors.text,
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
