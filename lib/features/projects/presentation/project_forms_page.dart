import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/widgets/skeleton.dart';
import 'package:q_pro/core/widgets/app_card.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/floating_bottom_nav_bar.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/status_tag.dart';
import '../../forms/presentation/form_fill_page.dart';
import '../../forms/presentation/submission_detail_page.dart';
import '../models/project.dart';
import '../project_forms.dart';
import '../project_forms_source.dart';

// ---------------- PROJECT FORMS SCREEN ----------------

/// The accent every "this is a form, not a folder" element uses across the
/// app. Same value as the stage screen's form cards and the Dashboard's
/// Forms quick-action tile.
/// The three status tabs, in the dashboard nav bar's floating pill. Also
/// shown on the project overview.
const projectStatusNavItems = [
  FloatingNavItem(
    icon: Icons.note_add_outlined,
    activeIcon: Icons.note_add_rounded,
    label: 'Available',
  ),
  FloatingNavItem(
    icon: Icons.edit_note_outlined,
    activeIcon: Icons.edit_note_rounded,
    label: 'In Progress',
  ),
  FloatingNavItem(
    icon: Icons.fact_check_outlined,
    activeIcon: Icons.fact_check_rounded,
    label: 'Approval',
  ),
];

/// Every form in one project, from every folder and sub-folder, in a single
/// searchable list. Each card shows the folder path the form lives under,
/// so the tree is still visible without having to open it level by level.
class ProjectFormsPage extends StatefulWidget {
  final Project project;

  /// The status tab to open on.
  final FormListStatus initialTab;

  const ProjectFormsPage({
    super.key,
    required this.project,
    this.initialTab = FormListStatus.available,
  });

  @override
  State<ProjectFormsPage> createState() => _ProjectFormsPageState();
}

class _ProjectFormsPageState extends State<ProjectFormsPage> {
  bool isLoading = true;
  bool isShowingCachedData = false;
  String? errorMessage;
  List<ProjectFormEntry> entries = const [];

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  late FormListStatus _tab = widget.initialTab;
  Set<String> _stageFilter = {};

  @override
  void initState() {
    super.initState();
    fetchForms();
    OutboxSync.instance.lastSynced.addListener(_onDraftSynced);
  }

  @override
  void dispose() {
    OutboxSync.instance.lastSynced.removeListener(_onDraftSynced);
    _searchController.dispose();
    super.dispose();
  }

  /// A draft finished syncing: a form here may have moved tab.
  void _onDraftSynced() {
    if (mounted) fetchForms();
  }

  Future<void> fetchForms() async {
    try {
      final result = await loadProjectForms(widget.project);
      if (!mounted) return;
      setState(() {
        entries = result.entries;
        isShowingCachedData = result.fromCache;
        errorMessage = null;
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        errorMessage = describeError(e);
        isLoading = false;
      });
    }
  }

  // ---------- filtering ----------

  /// Entries matching the search box and the inspection-stage filter,
  /// before the tab is applied. Tab counts are taken from this list, so a
  /// count always equals what that tab will show.
  List<ProjectFormEntry> get _searched => [
    for (final e in entries)
      if (e.matches(_query) &&
          (_stageFilter.isEmpty ||
              _stageFilter.contains(e.form.inspectionStage)))
        e,
  ];

  /// Inspection stages present on this project's forms, in sequence order.
  List<String> get _availableStages {
    final steps = <String, int>{};
    for (final e in entries) {
      final stage = e.form.inspectionStage;
      if (stage == null || stage.isEmpty) continue;
      steps[stage] = e.form.inspectionStep ?? 999;
    }
    return steps.keys.toList()..sort((a, b) => steps[a]!.compareTo(steps[b]!));
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _stageFilter = {};
    });
  }

  // ---------- actions ----------

  /// Opens a screen, then reloads the list: filling, saving or submitting
  /// there can move the form to another tab.
  Future<void> _pushAndReload(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) fetchForms();
  }

  void _open(ProjectFormEntry entry) {
    // A draft started on this device: carry on where it was left.
    // A draft started here, or one whose submit is queued here: open the
    // phone's copy (the server doesn't have the latest of it yet).
    final draftId = entry.localDraftId ?? entry.submittingDraftId;
    if (draftId != null) {
      _pushAndReload(
        FormFillPage.resume(resumeLocalId: draftId, projectId: entry.projectId),
      );
      return;
    }
    final latest = entry.latest;
    if (entry.listStatus != FormListStatus.available && latest != null) {
      _pushAndReload(SubmissionDetailPage(submissionName: latest.name));
      return;
    }
    if (!entry.canFill) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You do not have permission to fill this form.'),
        ),
      );
      return;
    }
    _pushAndReload(
      FormFillPage(
        formId: entry.form.id,
        stageId: entry.stageId,
        formTitle: entry.form.title,
        projectId: entry.projectId,
      ),
    );
  }

  Future<void> _openFilterSheet() async {
    final picked = await showModalBottomSheet<Set<String>>(
      context: context,
      backgroundColor: context.colors.card,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (context) =>
          _StageFilterSheet(stages: _availableStages, selected: _stageFilter),
    );
    if (picked != null && mounted) setState(() => _stageFilter = picked);
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final code = project.projectCode.isNotEmpty
        ? project.projectCode
        : project.name;
    final searched = _searched;
    final counts = {
      for (final s in FormListStatus.values)
        s: searched.where((e) => e.listStatus == s).length,
    };
    final visible = searched.where((e) => e.listStatus == _tab).toList();

    return Scaffold(
      backgroundColor: context.colors.light,
      // The status pill floats over the list, like the dashboard's nav bar.
      extendBody: true,
      bottomNavigationBar: isLoading || errorMessage != null
          ? null
          : FloatingBottomNavBar(
              items: projectStatusNavItems,
              currentIndex: FormListStatus.values.indexOf(_tab),
              onTap: (i) => setState(() => _tab = FormListStatus.values[i]),
              counts: {
                for (final s in FormListStatus.values) s.index: counts[s]!,
              },
              badgeColor: AppColors.navBadge,
            ),
      body: Column(
        children: [
          Container(
            color: context.colors.navy,
            child: Column(
              children: [
                SizedBox(height: MediaQuery.of(context).padding.top + 8),
                AppNavBar(
                  title: project.projectName,
                  breadcrumb: isLoading
                      ? code.toUpperCase()
                      : '${code.toUpperCase()} · ${entries.length} FORMS',
                  trailing: ScaleButton(
                    onTap: isLoading ? null : fetchForms,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.white.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.refresh_rounded,
                        color: AppColors.white,
                        size: 20,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.lg,
                  ),
                  child: Row(
                    children: [
                      Expanded(child: _buildSearchField()),
                      const SizedBox(width: AppSpacing.sm),
                      _FilterButton(
                        activeCount: _stageFilter.length,
                        onTap: isLoading ? null : _openFilterSheet,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (isShowingCachedData) cachedDataBanner(context),
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.medium,
              switchInCurve: AppMotion.curve,
              switchOutCurve: AppMotion.curve,
              child: KeyedSubtree(
                key: ValueKey(isLoading),
                child: _buildBody(visible, searched.isEmpty),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Sits on the navy header, so it uses the header's translucent-white
  /// surface (same 0.12 white as the nav bar's round buttons) instead of
  /// the light input fill used on white cards.
  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      onChanged: (v) => setState(() => _query = v),
      textInputAction: TextInputAction.search,
      cursorColor: context.colors.orange,
      style: context.text.bodyLarge!.copyWith(color: AppColors.white),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Search form or folder',
        hintStyle: context.text.bodyLarge!.copyWith(
          color: AppColors.white.withValues(alpha: 0.55),
        ),
        filled: true,
        fillColor: AppColors.white.withValues(alpha: 0.12),
        contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 20,
          color: AppColors.white.withValues(alpha: 0.55),
        ),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: AppColors.white,
                ),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _query = '');
                },
              ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: context.colors.orange, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildBody(List<ProjectFormEntry> visible, bool nothingMatches) {
    if (isLoading) {
      return const SkeletonList(semanticLabel: 'Loading forms');
    }
    if (errorMessage != null) {
      return ErrorStateView(message: errorMessage!, onRetry: fetchForms);
    }

    final Widget content;
    if (entries.isEmpty) {
      content = EmptyStateView(
        icon: Icons.description_outlined,
        title: 'No forms in this project',
        body: 'Forms you have access to on any stage will appear here.',
        onRetry: fetchForms,
      );
    } else if (nothingMatches) {
      content = EmptyStateView(
        icon: Icons.search_off_rounded,
        title: 'No matching forms',
        body: 'Try a different search, or clear the filters.',
        onRetry: _clearFilters,
        retryLabel: 'Clear filters',
      );
    } else if (visible.isEmpty) {
      content = EmptyStateView(
        icon: Icons.inbox_outlined,
        title: 'Nothing in ${_tab.label}',
        body: 'Forms move here as their submissions change status.',
      );
    } else {
      content = ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          // Room for the floating status pill.
          AppSizes.floatingBarClearance + MediaQuery.of(context).padding.bottom,
        ),
        itemCount: visible.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(
                left: AppSpacing.xs,
                bottom: AppSpacing.sm,
              ),
              child: Text(
                '${_tab.label.toUpperCase()} (${visible.length})',
                style: context.text.labelLarge!.copyWith(
                  fontWeight: FontWeight.w700,
                  color: context.colors.muted,
                  letterSpacing: 1.0,
                ),
              ),
            );
          }
          final entry = visible[i - 1];
          return _ProjectFormCard(
            key: ValueKey(entry.key),
            entry: entry,
            onOpen: () => _open(entry),
          );
        },
      );
    }

    return RefreshIndicator(
      color: context.colors.ink,
      backgroundColor: context.colors.card,
      onRefresh: fetchForms,
      // Empty states are not scrollable on their own; wrap them so
      // pull-to-refresh still works.
      child: content is ListView
          ? content
          : LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: SizedBox(height: constraints.maxHeight, child: content),
              ),
            ),
    );
  }
}

// ---------------- FILTER BUTTON ----------------

class _FilterButton extends StatelessWidget {
  const _FilterButton({required this.activeCount, required this.onTap});

  final int activeCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final active = activeCount > 0;
    return Semantics(
      button: true,
      label: active
          ? 'Filter by inspection stage, $activeCount selected'
          : 'Filter by inspection stage',
      excludeSemantics: true,
      child: ScaleButton(
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: active
                    ? context.colors.orange
                    : AppColors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: const Icon(
                Icons.tune_rounded,
                color: AppColors.white,
                size: 20,
              ),
            ),
            if (active)
              Positioned(
                right: -5,
                top: -5,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 16),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.red,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(color: AppColors.white, width: 1.5),
                  ),
                  child: Text(
                    '$activeCount',
                    textAlign: TextAlign.center,
                    style: context.text.labelSmall!.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------- FILTER SHEET ----------------

class _StageFilterSheet extends StatefulWidget {
  const _StageFilterSheet({required this.stages, required this.selected});

  final List<String> stages;
  final Set<String> selected;

  @override
  State<_StageFilterSheet> createState() => _StageFilterSheetState();
}

class _StageFilterSheetState extends State<_StageFilterSheet> {
  late final Set<String> _picked = {...widget.selected};

  /// The form fill screen's multi-select row, so picking a filter looks
  /// like picking any other option in the app.
  Widget _optionRow(String label) {
    final selected = _picked.contains(label);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: GestureDetector(
        onTap: () => setState(
          () => selected ? _picked.remove(label) : _picked.add(label),
        ),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: selected
                ? context.colors.orange
                : context.colors.orange.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected ? context.colors.orange : context.colors.border,
              width: selected ? 1.8 : 1.0,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: context.colors.orange.withValues(alpha: 0.25),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : [],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: context.text.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? context.colors.onAccent
                      : context.colors.text,
                ),
              ),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: selected
                    ? context.colors.onAccent
                    : context.colors.slate,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Inspection stage',
              style: context.text.titleMedium!.copyWith(
                color: context.colors.text,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Show only forms at these stages.',
              style: context.text.bodySmall!.copyWith(height: 1.5),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (widget.stages.isEmpty)
              Text(
                "This project's forms don't have inspection stages.",
                style: context.text.bodyMedium!.copyWith(
                  color: context.colors.muted,
                ),
              )
            else
              for (final s in widget.stages) _optionRow(s),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.lg,
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(<String>{}),
                    child: const Text('Clear'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(_picked),
                    child: const Text('Apply'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- FORM CARD ----------------

/// Drawn as a paper inspection sheet: a folded top-right corner, a mono
/// "FORM · category" header, and the details laid out as labelled fill-in
/// fields on dotted lines. Tapping the card starts, continues or opens the
/// submission.
class _ProjectFormCard extends StatelessWidget {
  const _ProjectFormCard({
    super.key,
    required this.entry,
    required this.onOpen,
  });

  final ProjectFormEntry entry;
  final VoidCallback onOpen;

  static TagType _tagType(String status) => switch (status) {
    'Approved' => TagType.green,
    'Rework' || 'Rejected' => TagType.red,
    _ => TagType.yellow,
  };

  @override
  Widget build(BuildContext context) {
    final form = entry.form;
    final latest = entry.latest;
    final header = [
      'FORM',
      if (form.category != null) form.category!.toUpperCase(),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AppCard(
        onTap: onOpen,
        padding: EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg - 1),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.xl + AppSpacing.sm,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      header,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.mono.labelMedium!.copyWith(
                        color: context.colors.muted,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            form.title,
                            style: context.text.bodyLarge!.copyWith(
                              fontWeight: FontWeight.w700,
                              color: context.colors.text,
                            ),
                          ),
                        ),
                        if (entry.isSubmitting) ...[
                          const SizedBox(width: AppSpacing.sm),
                          const StatusTag(
                            label: 'SUBMITTING',
                            type: TagType.yellow,
                          ),
                        ] else if (latest != null) ...[
                          const SizedBox(width: AppSpacing.sm),
                          StatusTag(
                            label: latest.status.toUpperCase(),
                            type: _tagType(latest.status),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _FormField(label: 'LOCATION', value: entry.path),
                    if (form.inspectionLabel != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _FormField(label: 'STAGE', value: form.inspectionLabel!),
                    ],
                  ],
                ),
              ),
              const Positioned(top: 0, right: 0, child: _FoldedCorner()),
            ],
          ),
        ),
      ),
    );
  }
}

/// One fill-in field: a small mono label, then the value written on a
/// dotted line.
class _FormField extends StatelessWidget {
  const _FormField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: context.mono.labelMedium!.copyWith(
              color: context.colors.muted,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
            ),
          ),
        ),
        Expanded(
          child: CustomPaint(
            painter: _DottedLinePainter(color: context.colors.border),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                value,
                style: context.text.bodySmall!.copyWith(
                  color: context.colors.text,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DottedLinePainter extends CustomPainter {
  const _DottedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    final y = size.height - 0.6;
    for (double x = 0; x < size.width; x += 5) {
      canvas.drawLine(Offset(x, y), Offset(x + 1.5, y), paint);
    }
  }

  @override
  bool shouldRepaint(_DottedLinePainter old) => old.color != color;
}

/// A dog-eared top-right corner: the page behind shows through, and the
/// folded flap sits on top with a soft shadow.
class _FoldedCorner extends StatelessWidget {
  const _FoldedCorner();

  static const _size = 22.0;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(_size, _size),
      painter: _FoldedCornerPainter(
        // Matches the list screen's background so the corner looks cut.
        behind: context.colors.light,
        flap: Color.lerp(context.colors.card, context.colors.border, 0.6)!,
        edge: context.colors.border,
      ),
    );
  }
}

class _FoldedCornerPainter extends CustomPainter {
  const _FoldedCornerPainter({
    required this.behind,
    required this.flap,
    required this.edge,
  });

  final Color behind;
  final Color flap;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    // The torn-off corner, filled with the screen behind the card.
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(w, 0)
        ..lineTo(w, w)
        ..close(),
      Paint()..color = behind,
    );
    // The flap folded down over the page.
    final flapPath = Path()
      ..moveTo(0, 0)
      ..lineTo(w, w)
      ..lineTo(0, w)
      ..close();
    canvas.drawShadow(flapPath, Colors.black, 1.5, false);
    canvas.drawPath(flapPath, Paint()..color = flap);
    canvas.drawPath(
      flapPath,
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_FoldedCornerPainter old) =>
      old.behind != behind || old.flap != flap || old.edge != edge;
}
