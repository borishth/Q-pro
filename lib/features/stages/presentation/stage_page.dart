import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/widgets/skeleton.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../../forms/models/form_summary.dart';
import '../../forms/presentation/form_fill_page.dart';
import '../../forms/presentation/form_submissions_page.dart';
import '../models/hierarchy.dart';
import '../models/stage_dashboard.dart';
import 'stage_folder_card.dart';

// ---------------- STAGE SCREEN ----------------

/// The accent color every "this is a form, not a folder" element uses
/// across the app — matches the Dashboard's Forms quick-action tile.
const _formAccent = AppColors.formAccent;

/// One stage's own content (forms, if [canAccessOwnContent]) *and* its
/// sub-phases (if any) on the same screen — tapping a sub-phase recurses
/// into a fresh instance of this same page, matching how a real folder
/// tree is browsed one level at a time. Each form is its own expandable
/// card (see [_FormCard]) with separate "start a new one" / "view history"
/// actions, rather than one flat list mixing every form's submissions.
class StagePage extends StatefulWidget {
  final String stageId;
  final String stageName;
  final List<StageNode> children;

  /// The project this stage belongs to. Passed on to the fill screen so the
  /// project's question sets are offered.
  final String projectId;

  /// False for a `contextOnly` organisational node with no view permission
  /// of its own — still drillable for its reachable descendants' sake, but
  /// its own forms are skipped rather than fetched (which would just 403).
  final bool canAccessOwnContent;

  const StagePage({
    super.key,
    required this.stageId,
    required this.stageName,
    required this.projectId,
    this.children = const [],
    this.canAccessOwnContent = true,
  });

  @override
  State<StagePage> createState() => _StagePageState();
}

class _StagePageState extends State<StagePage> {
  bool isLoading = true;
  bool isShowingCachedData = false;
  String? errorMessage;
  StageDashboard? stage;

  @override
  void initState() {
    super.initState();
    if (widget.canAccessOwnContent) {
      fetchStage();
      OutboxSync.instance.lastSynced.addListener(_onDraftSynced);
    } else {
      isLoading = false;
    }
  }

  @override
  void dispose() {
    OutboxSync.instance.lastSynced.removeListener(_onDraftSynced);
    super.dispose();
  }

  /// A form on this stage just finished syncing: its counts and recent
  /// submissions have changed.
  void _onDraftSynced() {
    if (mounted &&
        OutboxSync.instance.lastSynced.value?.stage == widget.stageId) {
      fetchStage();
    }
  }

  Future<void> fetchStage() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await infrive.getStage(widget.stageId);
      if (!mounted) return;
      setState(() {
        stage = loaded;
        isShowingCachedData = false;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }

      final cached = error is NetworkException
          ? await infrive.cachedStage(widget.stageId)
          : null;
      if (!mounted) return;
      if (cached != null) {
        setState(() {
          stage = cached;
          isShowingCachedData = true;
          isLoading = false;
        });
        return;
      }

      setState(() {
        errorMessage = describeError(error);
        isLoading = false;
      });
    }
  }

  void openSubStage(StageNode node) {
    if (!node.isReachable && node.children.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StagePage(
          stageId: node.id,
          stageName: node.name,
          projectId: widget.projectId,
          children: node.children,
          canAccessOwnContent: node.isReachable,
        ),
      ),
    );
  }

  void openForm(FormSummary form, bool canFill) {
    if (!canFill) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You do not have permission to fill this form.'),
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FormFillPage(
          formId: form.id,
          stageId: widget.stageId,
          formTitle: form.title,
          projectId: widget.projectId,
        ),
      ),
    );
  }

  void openFormHistory(FormSummary form) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FormSubmissionsPage(
          formId: form.id,
          formTitle: form.title,
          stageId: widget.stageId,
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Text(
      text,
      style: context.text.labelLarge!.copyWith(
        fontWeight: FontWeight.w700,
        color: context.colors.muted,
        letterSpacing: 1.0,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final current = stage;
    final formPerm = current?.of('Form');
    final submissionPerm = current?.of('Form Submission');
    final canViewForms = formPerm?.can('view') ?? false;
    final canViewHistory = submissionPerm?.can('view') ?? false;
    final List<FormSummary> activeForms = current != null
        ? current.forms.where((f) => f.isActive).toList()
        : const [];

    return Scaffold(
      backgroundColor: context.colors.light,
      body: Column(
        children: [
          Container(
            color: context.colors.navy,
            child: Column(
              children: [
                SizedBox(height: MediaQuery.of(context).padding.top + 8),
                AppNavBar(
                  title: 'Project Phases & Forms',
                  breadcrumb: widget.stageName.toUpperCase(),
                  trailing: widget.canAccessOwnContent
                      ? ScaleButton(
                          onTap: isLoading ? null : fetchStage,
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
                        )
                      : null,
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
              child: isLoading
                  ? const SkeletonList(semanticLabel: 'Loading forms')
                  : errorMessage != null
                  ? ErrorStateView(message: errorMessage!, onRetry: fetchStage)
                  : RefreshIndicator(
                      color: context.colors.ink,
                      backgroundColor: context.colors.card,
                      onRefresh: widget.canAccessOwnContent
                          ? fetchStage
                          : () async {},
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        children: [
                          if (!widget.canAccessOwnContent)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppSpacing.lg,
                              ),
                              child: Text(
                                "You don't have direct access to this stage — showing its sub-phases.",
                                style: context.text.bodySmall!.copyWith(
                                  color: context.colors.muted,
                                ),
                              ),
                            ),
                          if (widget.canAccessOwnContent) ...[
                            if (submissionPerm != null &&
                                submissionPerm.can('view') &&
                                (current?.submissionCounts.isNotEmpty ?? false))
                              Container(
                                margin: const EdgeInsets.only(
                                  bottom: AppSpacing.lg,
                                ),
                                padding: const EdgeInsets.all(AppSpacing.lg),
                                decoration: BoxDecoration(
                                  color: context.colors.card,
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.lg,
                                  ),
                                  border: Border.all(
                                    color: context.colors.border,
                                  ),
                                ),
                                child: Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    for (final entry
                                        in current!.submissionCounts.entries)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppSpacing.sm,
                                          vertical: AppSpacing.xs,
                                        ),
                                        decoration: BoxDecoration(
                                          color: context.colors.light,
                                          borderRadius: BorderRadius.circular(
                                            AppRadius.lg,
                                          ),
                                        ),
                                        child: Text(
                                          '${entry.key}: ${entry.value}',
                                          style: context.text.labelLarge!
                                              .copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: context.colors.text,
                                              ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            _sectionLabel('FORMS (${activeForms.length})'),
                            if (!canViewForms)
                              Text(
                                'You do not have access to forms on this stage.',
                                style: context.text.bodyMedium!.copyWith(
                                  color: context.colors.muted,
                                ),
                              )
                            else if (activeForms.isEmpty)
                              Text(
                                'No active forms on this stage.',
                                style: context.text.bodyMedium!.copyWith(
                                  color: context.colors.muted,
                                ),
                              )
                            else
                              for (final form in activeForms)
                                _FormCard(
                                  form: form,
                                  canFill:
                                      submissionPerm?.can('create') ?? false,
                                  canViewHistory: canViewHistory,
                                  onStart: () => openForm(
                                    form,
                                    submissionPerm?.can('create') ?? false,
                                  ),
                                  onHistory: () => openFormHistory(form),
                                ),
                          ],
                          if (widget.children.isNotEmpty) ...[
                            const SizedBox(height: AppSpacing.md),
                            _sectionLabel(
                              'SUB-PHASES (${widget.children.length})',
                            ),
                            for (final node in widget.children)
                              StageFolderCard(
                                node: node,
                                onTap: () => openSubStage(node),
                              ),
                          ],
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- EXPANDABLE FORM CARD ----------------

/// Collapsed: name + status. Expanded (tap to toggle): a history button
/// (this form's own past submissions) and a start button (fill a new one)
/// — kept apart instead of surfacing every submission inline on the stage
/// screen.
class _FormCard extends StatefulWidget {
  const _FormCard({
    required this.form,
    required this.canFill,
    required this.canViewHistory,
    required this.onStart,
    required this.onHistory,
  });

  final FormSummary form;
  final bool canFill;
  final bool canViewHistory;
  final VoidCallback onStart;
  final VoidCallback onHistory;

  @override
  State<_FormCard> createState() => _FormCardState();
}

class _FormCardState extends State<_FormCard> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final form = widget.form;

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      decoration: BoxDecoration(
        color: _formAccent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: _formAccent.withValues(alpha: 0.18)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => setState(() => _isExpanded = !_isExpanded),
            behavior: HitTestBehavior.opaque,
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _formAccent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: const Icon(
                    Icons.description_outlined,
                    color: _formAccent,
                    size: 18,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        form.title,
                        style: context.text.bodyMedium!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.colors.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        form.isActive ? 'Active' : form.status,
                        style: context.text.labelLarge!.copyWith(
                          color: context.colors.muted,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                AnimatedRotation(
                  turns: _isExpanded ? 0.5 : 0.0,
                  duration: AppMotion.medium,
                  curve: AppMotion.curve,
                  child: Icon(
                    Icons.keyboard_arrow_down,
                    color: context.colors.slate,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: Column(
                children: [
                  Divider(height: 1, color: context.colors.border),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (widget.canViewHistory) ...[
                        ScaleButton(
                          onTap: widget.onHistory,
                          scaleBound: 0.88,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: context.colors.card,
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                              border: Border.all(color: context.colors.border),
                            ),
                            child: Icon(
                              Icons.history_rounded,
                              size: 16,
                              color: context.colors.slate,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      ScaleButton(
                        onTap: widget.canFill ? widget.onStart : null,
                        scaleBound: 0.88,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: widget.canFill
                                ? _formAccent
                                : context.colors.slate.withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Icon(
                            widget.canFill
                                ? Icons.add_rounded
                                : Icons.lock_outline_rounded,
                            size: 16,
                            color: AppColors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            crossFadeState: _isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: AppMotion.medium,
            sizeCurve: AppMotion.curve,
          ),
        ],
      ),
    );
  }
}
