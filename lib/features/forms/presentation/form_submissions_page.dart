import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/core/widgets/app_card.dart';
import 'package:q_pro/core/widgets/skeleton.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../models/submission_row.dart';
import 'submission_detail_page.dart';

// ---------------- FORM SUBMISSIONS (HISTORY) SCREEN ----------------

/// One form's own recent submissions on a stage — reached via the
/// history button on its [_FormCard] in [StagePage], rather than one
/// flat list mixing every form's submissions together.
class FormSubmissionsPage extends StatefulWidget {
  final String formId;
  final String formTitle;
  final String stageId;

  const FormSubmissionsPage({
    super.key,
    required this.formId,
    required this.formTitle,
    required this.stageId,
  });

  @override
  State<FormSubmissionsPage> createState() => _FormSubmissionsPageState();
}

class _FormSubmissionsPageState extends State<FormSubmissionsPage> {
  bool isLoading = true;
  String? errorMessage;
  List<SubmissionRow> rows = [];

  @override
  void initState() {
    super.initState();
    fetchRows();
  }

  Future<void> fetchRows() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await guard(
        context,
        () => infrive.getSubmissions(
          form: widget.formId,
          stage: widget.stageId,
          limit: 50,
        ),
      );
      if (!mounted) return;
      setState(() {
        rows = loaded;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) return;
      setState(() {
        errorMessage = describeError(error);
        isLoading = false;
      });
    }
  }

  void openSubmission(SubmissionRow row) {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => SubmissionDetailPage(submissionName: row.name),
          ),
        )
        .then((_) => fetchRows());
  }

  Widget buildRow(SubmissionRow row) {
    return AppCard(
      onTap: () => openSubmission(row),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      radius: AppRadius.md,
      child: Row(
        children: [
          Icon(Icons.description_outlined, color: context.colors.ink, size: 18),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.status,
                  style: context.text.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: context.colors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (row.submittedBy != null) row.submittedBy!,
                    if (row.modified != null) row.modified!,
                  ].join(' · '),
                  style: context.text.labelLarge!.copyWith(
                    color: context.colors.muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: context.colors.slate,
            size: 18,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
                  title: widget.formTitle,
                  breadcrumb: 'SUBMISSION HISTORY',
                  trailing: ScaleButton(
                    onTap: isLoading ? null : fetchRows,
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
              ],
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.medium,
              switchInCurve: AppMotion.curve,
              switchOutCurve: AppMotion.curve,
              child: isLoading
                  ? const SkeletonList(semanticLabel: 'Loading submissions')
                  : errorMessage != null
                  ? ErrorStateView(message: errorMessage!, onRetry: fetchRows)
                  : rows.isEmpty
                  ? EmptyStateView(
                      icon: Icons.description_outlined,
                      title: 'No submissions yet',
                      body: 'Submissions for this form will appear here.',
                      onRetry: fetchRows,
                    )
                  : RefreshIndicator(
                      color: context.colors.ink,
                      backgroundColor: context.colors.card,
                      onRefresh: fetchRows,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        children: [for (final row in rows) buildRow(row)],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
