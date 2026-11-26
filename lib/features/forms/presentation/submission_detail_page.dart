import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/cache_fallback.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/network/file_urls.dart';
import '../../../core/network/session.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/string_formatter.dart';
import '../../../core/widgets/attachment_view.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../models/field_behaviour.dart';
import '../models/history_row.dart';
import '../models/question.dart';
import '../models/rating_scale.dart';
import '../models/submission_detail.dart';
import '../models/transition.dart';
import 'form_fill_page.dart';

/// What the user filled in before a transition runs. [rating] is only ever
/// set for an approval.
class TransitionInput {
  const TransitionInput({this.comment, this.rating});

  final String? comment;
  final int? rating;
}

/// A modal prompt for a transition (section 12.4's "comment sheet"): the
/// comment, plus the mandatory compliance rating when the action is an
/// approval. Returns null if cancelled. Only shown for actions that need
/// something — a plain Submit stays a single tap.
Future<TransitionInput?> askTransitionInput(
  BuildContext context,
  Transition action,
) => showDialog<TransitionInput>(
  context: context,
  builder: (_) => _TransitionPrompt(action: action),
);

class _TransitionPrompt extends StatefulWidget {
  const _TransitionPrompt({required this.action});

  final Transition action;

  @override
  State<_TransitionPrompt> createState() => _TransitionPromptState();
}

/// Colour and icon for an action: approve green, reject red, rework /
/// return orange, anything else navy.
(Color, IconData) _actionTone(BuildContext context, Transition action) {
  final name = action.action.toLowerCase();
  if (action.requiresRating || name.contains('approv')) {
    return (AppColors.green, Icons.verified_rounded);
  }
  if (name.contains('reject')) return (AppColors.red, Icons.block_rounded);
  if (name.contains('rework') ||
      name.contains('return') ||
      name.contains('back')) {
    return (AppColors.ratingOrange, Icons.replay_rounded);
  }
  return (context.colors.navy3, Icons.send_rounded);
}

/// Each rating level's colour, from red (1) through amber to green (5).
Color _ratingColor(int rating) => switch (rating) {
  1 => AppColors.red,
  2 => AppColors.ratingOrange,
  3 => AppColors.yellow,
  4 => AppColors.ratingLime,
  _ => AppColors.green,
};

class _TransitionPromptState extends State<_TransitionPrompt> {
  final controller = TextEditingController();
  int? rating;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// Both requirements are enforced server-side too; disabling the button
  /// just saves a round trip to be told so.
  bool get canConfirm {
    if (widget.action.requiresRating && rating == null) return false;
    if (widget.action.requiresComment && controller.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  void confirm() {
    final text = controller.text.trim();
    Navigator.of(
      context,
    ).pop(TransitionInput(comment: text.isEmpty ? null : text, rating: rating));
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final (tone, icon) = _actionTone(context, action);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: context.colors.card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          boxShadow: [
            BoxShadow(
              color: context.colors.navy.withValues(alpha: 0.18),
              blurRadius: 32,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: action icon, title, close.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Icon(icon, color: tone, size: 24),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          action.action,
                          style: context.text.titleMedium!.copyWith(
                            fontWeight: FontWeight.w800,
                            color: context.colors.ink,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          action.requiresRating
                              ? 'Rate the work and leave a note for the record.'
                              : 'Add a note the submitter will see.',
                          style: context.text.bodySmall!.copyWith(
                            color: context.colors.muted,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: 'Close',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      customBorder: const CircleBorder(),
                      child: Padding(
                        padding: EdgeInsets.all(AppSpacing.xs),
                        child: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: context.colors.slate,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              if (action.requiresRating) ...[
                const _FieldLabel('COMPLIANCE RATING', required: true),
                const SizedBox(height: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.md,
                  ),
                  decoration: BoxDecoration(
                    color: context.colors.light,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: context.colors.border),
                  ),
                  child: Column(
                    children: [
                      _RatingPicker(
                        rating: rating,
                        onChanged: (value) => setState(() => rating = value),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _RatingMeaning(rating: rating),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              _FieldLabel('COMMENT', required: action.requiresComment),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: controller,
                // Approvals open on the stars, so don't steal focus to the
                // keyboard and bury them.
                autofocus: !action.requiresRating,
                minLines: 3,
                maxLines: 5,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                // Keeps the confirm button in step with a required comment.
                onChanged: (_) => setState(() {}),
                style: context.text.bodyLarge!.copyWith(
                  color: context.colors.text,
                ),
                decoration: InputDecoration(
                  hintText: action.requiresComment
                      ? 'Explain what needs to change…'
                      : 'Add a note (optional)…',
                  hintStyle: context.text.bodyMedium!.copyWith(
                    color: context.colors.slate,
                  ),
                  counterStyle: context.mono.labelMedium!.copyWith(
                    color: context.colors.slate,
                    fontWeight: FontWeight.w400,
                  ),
                  contentPadding: const EdgeInsets.all(AppSpacing.lg),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: _PromptButton(
                      label: 'Cancel',
                      background: context.colors.light,
                      foreground: context.colors.muted,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    flex: 2,
                    child: _PromptButton(
                      label: action.action,
                      icon: icon,
                      background: tone,
                      foreground: AppColors.white,
                      onTap: canConfirm ? confirm : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mono caps field label with a Required / Optional tag.
class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text, {required this.required});

  final String text;
  final bool required;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          text,
          style: context.mono.labelLarge!.copyWith(
            fontWeight: FontWeight.w700,
            color: context.colors.muted,
            letterSpacing: 1.3,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: 2,
          ),
          decoration: BoxDecoration(
            color: required ? context.colors.tagRedBg : context.colors.light,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(
            required ? 'Required' : 'Optional',
            style: context.text.labelMedium!.copyWith(
              fontWeight: FontWeight.w700,
              color: required ? AppColors.red : context.colors.slate,
            ),
          ),
        ),
      ],
    );
  }
}

/// The chosen level's meaning in a tinted pill, or a hint before any star
/// is picked. Same height either way, so the layout doesn't jump.
class _RatingMeaning extends StatelessWidget {
  const _RatingMeaning({required this.rating});

  final int? rating;

  @override
  Widget build(BuildContext context) {
    final r = rating;
    return AnimatedSwitcher(
      duration: AppMotion.fast,
      child: r == null
          ? SizedBox(
              key: const ValueKey(0),
              height: 28,
              child: Center(
                child: Text(
                  'Tap a star to rate this submission.',
                  style: context.text.bodySmall!.copyWith(
                    color: context.colors.muted,
                  ),
                ),
              ),
            )
          : Container(
              key: ValueKey(r),
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              decoration: BoxDecoration(
                color: _ratingColor(r).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$r/5',
                    style: context.mono.labelLarge!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: _ratingColor(r),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      ratingLabel(r) ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall!.copyWith(
                        fontWeight: FontWeight.w700,
                        color: context.colors.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Rounded dialog button; greyed out and inert while [onTap] is null.
class _PromptButton extends StatelessWidget {
  const _PromptButton({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final Color background;
  final Color foreground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: ScaleButton(
        onTap: onTap,
        child: AnimatedOpacity(
          duration: AppMotion.fast,
          opacity: enabled ? 1 : 0.45,
          child: Container(
            height: AppSizes.button,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(AppRadius.md),
              boxShadow: enabled && foreground == AppColors.white
                  ? AppColors.glowSubtle(background)
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: foreground),
                  const SizedBox(width: AppSpacing.sm),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyLarge!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The 1-5 star picker. Tapping a star selects it (it pops a little and
/// every star up to it takes that level's colour); there is no way back to
/// "unrated" because an approval cannot be sent without one.
class _RatingPicker extends StatelessWidget {
  const _RatingPicker({required this.rating, required this.onChanged});

  final int? rating;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = rating ?? 0;
    final color = selected == 0 ? context.colors.slate : _ratingColor(selected);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var star = minRating; star <= maxRating; star++)
          Tooltip(
            message: ratingScale[star] ?? '',
            child: Semantics(
              button: true,
              selected: selected == star,
              label: '$star star${star == 1 ? '' : 's'}',
              excludeSemantics: true,
              child: InkResponse(
                onTap: () => onChanged(star),
                radius: 26,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                  ),
                  child: AnimatedScale(
                    scale: selected == star ? 1.18 : 1,
                    duration: AppMotion.medium,
                    curve: AppMotion.curve,
                    child: AnimatedSwitcher(
                      duration: AppMotion.fast,
                      child: Icon(
                        selected >= star
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        key: ValueKey(selected >= star),
                        size: 38,
                        color: selected >= star
                            ? color
                            : context.colors.slate.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------- SUBMISSION DETAIL SCREEN ----------------

class SubmissionDetailPage extends StatefulWidget {
  final String submissionName;

  const SubmissionDetailPage({super.key, required this.submissionName});

  @override
  State<SubmissionDetailPage> createState() => _SubmissionDetailPageState();
}

class _SubmissionDetailPageState extends State<SubmissionDetailPage> {
  bool isLoading = true;
  bool isActing = false;

  /// Showing the copy saved on this phone, not the server's latest.
  bool isShowingCachedData = false;
  String? errorMessage;
  SubmissionDetail? submission;

  @override
  void initState() {
    super.initState();
    isOnline.addListener(_handleConnectivityChange);
    fetchSubmission();
  }

  @override
  void dispose() {
    isOnline.removeListener(_handleConnectivityChange);
    super.dispose();
  }

  void _handleConnectivityChange() {
    if (mounted) setState(() {});
  }

  Future<void> fetchSubmission() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await liveOrCached(
        () => infrive.getSubmission(widget.submissionName),
        () => infrive.cachedSubmission(widget.submissionName),
      );

      if (!mounted) return;

      setState(() {
        submission = loaded.value;
        isShowingCachedData = loaded.fromCache;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }

      setState(() {
        errorMessage = describeError(error);
        isLoading = false;
      });
    }
  }

  /// Opens [current] for editing, then reloads: a resubmit there changes
  /// its status and the actions on offer here.
  Future<void> openEditor(SubmissionDetail current) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FormFillPage.editSubmission(
          editSubmissionName: current.name,
          projectId: current.project.isEmpty ? null : current.project,
        ),
      ),
    );
    if (mounted) fetchSubmission();
  }

  Future<void> runTransition(Transition action) async {
    final current = submission;
    if (current == null) return;

    String? comment;
    int? rating;
    if (action.requiresComment || action.requiresRating) {
      final input = await askTransitionInput(context, action);
      if (input == null || !mounted) return;
      comment = input.comment;
      rating = input.rating;
    }

    setState(() => isActing = true);

    try {
      final updated = action.permissionAction == 'submit'
          ? await infrive.submit(current.name, comment: comment)
          : await infrive.transition(
              current.name,
              action.action,
              comment: comment,
              rating: rating,
            );

      if (!mounted) return;

      setState(() {
        submission = updated;
        isActing = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }

      setState(() => isActing = false);

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(describeError(error))));
    }
  }

  Future<void> deleteSubmission() async {
    final current = submission;
    if (current == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete submission?'),
        content: const Text("This can't be undone."),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await infrive.deleteSubmission(current.name);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(describeError(error))));
    }
  }

  Color? _toneColor(String permissionAction) {
    final scheme = Theme.of(context).colorScheme;
    switch (permissionAction) {
      case 'reject':
        return scheme.error;
      case 'approve':
        return scheme.primary;
      default:
        return null;
    }
  }

  /// A heading row such as "A. DETAILS OF WORKS": it has no answer, it just
  /// introduces the answers under it.
  Widget buildSectionHeading(Question question) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: context.colors.navy,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Text(
          question.label.trim(),
          style: context.text.titleSmall!.copyWith(
            fontWeight: FontWeight.w700,
            color: AppColors.white,
          ),
        ),
      ),
    );
  }

  Widget buildAnswerRow(Question question, dynamic value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question.label,
            style: context.text.bodyLarge!.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          buildAnswerValue(question, value),
        ],
      ),
    );
  }

  /// [child] with the note written against that file under it, if any.
  Widget _withComment(Widget child, String comment, double maxWidth) {
    if (comment.isEmpty) return child;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        child,
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Text(
            comment,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall!.copyWith(
              color: context.colors.muted,
            ),
          ),
        ),
      ],
    );
  }

  /// Attachment answers are shown as the thing itself — an approver
  /// deciding on a site photo needs to see the photo, not its URL. Every
  /// other type stays plain text.
  Widget buildAnswerValue(Question question, dynamic value) {
    switch (question.type) {
      case 'image':
      case 'signature':
        final items = fileAnswerItems(value);
        if (items.isEmpty) return const Text('—');
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              _withComment(AttachmentImage(url: item.url), item.comment, 110),
          ],
        );

      case 'file':
        // A File question often holds site photos: show those as pictures
        // and keep the file row for documents.
        final items = fileAnswerItems(value);
        if (items.isEmpty) return const Text('—');
        return LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                _withComment(
                  AttachmentTile(url: item.url, rowWidth: constraints.maxWidth),
                  item.comment,
                  constraints.maxWidth,
                ),
            ],
          ),
        );

      default:
        return Text(formatAnswer(value));
    }
  }

  Widget buildHistoryRow(HistoryRow row) {
    final subtitleParts = [
      if (row.comment != null && row.comment!.isNotEmpty) row.comment!,
      row.by,
      row.time,
    ].where((s) => s.isNotEmpty).join(' · ');

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.history, size: 20),
      title: Text(
        row.role != null && row.role!.isNotEmpty
            ? '${row.action} · ${row.role}'
            : row.action,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (row.rating > 0)
            _HistoryRating(rating: row.rating, remark: row.ratingRemark),
          Text(subtitleParts),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = submission;

    return Scaffold(
      appBar: AppBar(
        title: Text(current?.form.title ?? widget.submissionName),
        actions: [
          if (current != null &&
              current.editable &&
              current.permissions.can('delete'))
            IconButton(
              tooltip: 'Delete',
              onPressed: deleteSubmission,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
          ? ErrorStateView(message: errorMessage!, onRetry: fetchSubmission)
          : current == null
          ? const SizedBox.shrink()
          : RefreshIndicator(
              onRefresh: fetchSubmission,
              child: ListView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                children: [
                  if (isShowingCachedData)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: cachedDataBanner(context),
                      ),
                    ),
                  Row(
                    children: [
                      Chip(label: Text(current.status)),
                      const SizedBox(width: AppSpacing.sm),
                      if (!current.editable && current.transitions.isEmpty)
                        Expanded(
                          child: Text(
                            current.currentRole != null &&
                                    current.currentRole!.isNotEmpty
                                ? 'Waiting on ${current.currentRole}'
                                : 'Waiting for action',
                            style: context.text.bodyLarge!.copyWith(
                              color: context.colors.muted,
                            ),
                          ),
                        ),
                    ],
                  ),
                  // The server says this user may still change it — a
                  // draft, or one sent back for rework. Editing goes
                  // through the fill screen, whose Submit resubmits this
                  // same submission instead of creating a new one.
                  if (current.editable) ...[
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => openEditor(current),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Edit answers'),
                      ),
                    ),
                  ],
                  const Divider(height: 28),
                  for (final question in current.form.questions)
                    if (() {
                      final behaviour = FieldBehaviour.parse(question.rule);
                      return !behaviour.hidden &&
                          (behaviour.dependsOn.isEmpty ||
                              dependsMet(behaviour.dependsOn, current.answers));
                    }())
                      question.isSection
                          ? buildSectionHeading(question)
                          : buildAnswerRow(
                              question,
                              current.answers[question.id],
                            ),
                  if (current.history.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text('History', style: context.text.titleMedium),
                    const SizedBox(height: AppSpacing.sm),
                    for (final row in current.history) buildHistoryRow(row),
                  ],
                ],
              ),
            ),
      bottomNavigationBar: current == null || current.transitions.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: !isOnline.value
                    ? const Text(
                        'Approvals need an internet connection.',
                        textAlign: TextAlign.center,
                      )
                    : isActing
                    ? const Center(
                        child: SizedBox(
                          height: 24,
                          width: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final t in current.transitions)
                            FilledButton(
                              style: _toneColor(t.permissionAction) != null
                                  ? FilledButton.styleFrom(
                                      backgroundColor: _toneColor(
                                        t.permissionAction,
                                      ),
                                    )
                                  : null,
                              onPressed: () => runTransition(t),
                              child: Text(t.action),
                            ),
                        ],
                      ),
              ),
            ),
    );
  }
}

/// The rating an approval carried. Shows the remark stored on the action
/// log rather than the local [ratingScale], so a reworded label never
/// rewrites what the approver actually saw.
class _HistoryRating extends StatelessWidget {
  const _HistoryRating({required this.rating, required this.remark});

  final int rating;
  final String? remark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = (remark != null && remark!.isNotEmpty)
        ? remark
        : ratingLabel(rating);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          for (var star = minRating; star <= maxRating; star++)
            Icon(
              rating >= star ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 14,
              color: rating >= star
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant,
            ),
          if (label != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
          ],
        ],
      ),
    );
  }
}
