import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/theme/app_colors.dart';

/// Splits a heading such as "A. DETAILS OF WORKS" into its letter and the
/// rest ("A", "DETAILS OF WORKS"). The letter is typed into the heading text
/// by whoever built the form, so this only reads it back. Headings without
/// one, such as "General", return a null letter and the title unchanged.
(String?, String) splitGroupTitle(String title) {
  final m = RegExp(r'^\s*([A-Za-z0-9]{1,3})\s*[.)\-:]\s+(\S.*)$')
      .firstMatch(title);
  if (m == null) return (null, title.trim());
  return (m.group(1)!.toUpperCase(), m.group(2)!.trim());
}

/// One entry in the section dropdown, with the progress it shows.
class SectionOption {
  const SectionOption({
    required this.id,
    required this.title,
    required this.answered,
    required this.total,
    required this.requiredOpen,
    required this.skipped,
  });

  final String id;

  /// The heading exactly as the form defines it, e.g. "A. DETAILS OF WORKS".
  final String title;
  final int answered;
  final int total;
  final int requiredOpen;

  /// Unanswered questions the user has stepped past on purpose.
  final int skipped;

  bool get complete => total > 0 && answered == total;

  /// Nothing left that the user has not either answered or waved past.
  /// [complete] takes precedence: a section finished off after being
  /// skipped reads as done, not as skipped.
  bool get skippedThrough =>
      !complete && total > 0 && answered + skipped == total;
}

/// The "Section A ▾" button for the top-right of the form header. Opens a
/// menu listing only the form's sections; choosing one shows that section.
class FormSectionPicker extends StatelessWidget {
  const FormSectionPicker({
    super.key,
    required this.sections,
    required this.selectedId,
    required this.onSelected,
  });

  final List<SectionOption> sections;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final selected = sections.firstWhere(
      (s) => s.id == selectedId,
      orElse: () => sections.first,
    );
    final (letter, name) = splitGroupTitle(selected.title);

    return PopupMenuButton<String>(
      tooltip: 'Choose section',
      initialValue: selected.id,
      onSelected: onSelected,
      position: PopupMenuPosition.under,
      offset: const Offset(0, AppSpacing.sm),
      constraints: const BoxConstraints(minWidth: 260, maxWidth: 320),
      color: context.colors.card,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: context.colors.border),
      ),
      itemBuilder: (_) => [
        for (final s in sections)
          PopupMenuItem<String>(
            value: s.id,
            padding: EdgeInsets.zero,
            child: _SectionRow(option: s, selected: s.id == selected.id),
          ),
      ],
      child: Semantics(
        button: true,
        label:
            'Section: ${letter != null ? '$letter. ' : ''}$name. '
            'Choose section',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: AppColors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.white.withValues(alpha: 0.2)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                letter != null ? 'Section $letter' : 'Sections',
                style: context.text.labelLarge!.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.white,
                ),
              ),
              const Icon(
                Icons.arrow_drop_down_rounded,
                color: AppColors.white,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionRow extends StatelessWidget {
  const _SectionRow({required this.option, required this.selected});

  final SectionOption option;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (letter, name) = splitGroupTitle(option.title);

    return Container(
      color: selected ? colors.light : null,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: option.complete
                  ? AppColors.green
                  : option.skippedThrough
                  ? colors.muted
                  : colors.navy,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Center(
              child: option.complete
                  ? const Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: AppColors.white,
                    )
                  : option.skippedThrough
                  ? const Icon(
                      Icons.redo_rounded,
                      size: 16,
                      color: AppColors.white,
                    )
                  : letter != null
                  ? Text(
                      letter,
                      style: context.mono.labelLarge!.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.white,
                      ),
                    )
                  : const Icon(
                      Icons.layers_outlined,
                      size: 16,
                      color: AppColors.white,
                    ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: colors.text,
                  ),
                ),
                Text(
                  option.requiredOpen > 0
                      ? '${option.answered} of ${option.total} · '
                            '${option.requiredOpen} required left'
                      : option.skipped > 0
                      ? '${option.answered} of ${option.total} · '
                            '${option.skipped} skipped'
                      : '${option.answered} of ${option.total} answered',
                  style: context.text.bodySmall!.copyWith(
                    color: option.requiredOpen > 0
                        ? AppColors.yellow
                        : colors.muted,
                  ),
                ),
              ],
            ),
          ),
          if (selected) ...[
            const SizedBox(width: AppSpacing.sm),
            Icon(Icons.check_circle_rounded, size: 18, color: colors.orange),
          ],
        ],
      ),
    );
  }
}

/// The title above a section's questions, naming the section on show so
/// the small dropdown in the header is never the only clue.
class FormSectionHeader extends StatelessWidget {
  const FormSectionHeader({
    super.key,
    required this.title,
    required this.position,
    required this.count,
    this.onSkipSection,
    this.skippedCount = 0,
  });

  final String title;

  /// 1-based position of this section among [count].
  final int position;
  final int count;

  /// Steps past every unanswered question in this section at once. Null on
  /// a form that can only be read, and once there is nothing left to skip.
  final VoidCallback? onSkipSection;

  /// How many of this section's questions the user has stepped past.
  final int skippedCount;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.xs,
        bottom: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SECTION $position OF $count',
                  style: context.mono.labelLarge!.copyWith(
                    color: context.colors.muted,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  style: context.text.titleMedium!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.colors.text,
                  ),
                ),
              ],
            ),
          ),
          // The count takes the button's place once the whole section has
          // been waved past: there is nothing left to skip, and the badge
          // is the reminder that this section is still owed answers.
          if (skippedCount > 0)
            Container(
              margin: const EdgeInsets.only(left: AppSpacing.sm),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: 3,
              ),
              decoration: BoxDecoration(
                color: AppColors.yellow.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: AppColors.yellow.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.redo_rounded,
                    size: 12,
                    color: AppColors.yellow,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '$skippedCount SKIPPED',
                    style: context.mono.labelSmall!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.yellow,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          if (onSkipSection != null)
            TextButton(
              onPressed: onSkipSection,
              style: TextButton.styleFrom(
                foregroundColor: context.colors.muted,
                textStyle: context.text.bodySmall!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Skip section'),
            ),
        ],
      ),
    );
  }
}

/// Sits under a skipped section's heading, offering the way back. It lives
/// in the page rather than in a snackbar on purpose: a skip belongs to one
/// section, so the offer waits in that section instead of following the
/// user into the next one and covering its questions.
class SectionSkipBanner extends StatelessWidget {
  const SectionSkipBanner({
    super.key,
    required this.count,
    required this.onUndo,
    required this.onDismiss,
  });

  /// Questions of this section still skipped and unanswered.
  final int count;
  final VoidCallback onUndo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, 2, 4, 2),
      decoration: BoxDecoration(
        color: AppColors.yellow.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.yellow.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.redo_rounded, size: 16, color: AppColors.yellow),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              count == 1
                  ? 'You skipped 1 question here.'
                  : 'You skipped $count questions here.',
              style: context.text.bodySmall!.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.text,
              ),
            ),
          ),
          TextButton(
            onPressed: onUndo,
            style: TextButton.styleFrom(
              foregroundColor: context.colors.orange,
              textStyle: context.text.bodySmall!.copyWith(
                fontWeight: FontWeight.w700,
              ),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('Undo'),
          ),
          IconButton(
            onPressed: onDismiss,
            tooltip: 'Dismiss',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            color: context.colors.muted,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

/// "Previous" / "Next" under a section's questions, each naming the section
/// it goes to. A side with nowhere to go is left empty.
class SectionNavButtons extends StatelessWidget {
  const SectionNavButtons({
    super.key,
    required this.previousTitle,
    required this.nextTitle,
    required this.onPrevious,
    required this.onNext,
  });

  final String? previousTitle;
  final String? nextTitle;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: previousTitle == null
                ? const SizedBox.shrink()
                : _NavButton(
                    label: 'Previous',
                    title: previousTitle!,
                    onTap: onPrevious,
                    forward: false,
                  ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: nextTitle == null
                ? const SizedBox.shrink()
                : _NavButton(
                    label: 'Next',
                    title: nextTitle!,
                    onTap: onNext,
                    forward: true,
                  ),
          ),
        ],
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.label,
    required this.title,
    required this.onTap,
    required this.forward,
  });

  final String label;
  final String title;
  final VoidCallback onTap;
  final bool forward;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (_, name) = splitGroupTitle(title);
    final (letter, _) = splitGroupTitle(title);
    final arrow = Icon(
      forward ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
      color: forward ? colors.orange : colors.muted,
    );

    return Semantics(
      button: true,
      label: '$label section: $title',
      excludeSemantics: true,
      child: Material(
        color: forward ? colors.orange.withValues(alpha: 0.08) : colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(
            color: forward
                ? colors.orange.withValues(alpha: 0.35)
                : colors.border,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.sm + 2,
            ),
            child: Row(
              children: [
                if (!forward) arrow,
                Expanded(
                  child: Column(
                    crossAxisAlignment: forward
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    children: [
                      Text(
                        letter != null ? '$label · $letter' : label,
                        style: context.text.labelLarge!.copyWith(
                          fontWeight: FontWeight.w700,
                          color: forward ? colors.orange : colors.muted,
                        ),
                      ),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: forward ? TextAlign.end : TextAlign.start,
                        style: context.text.bodySmall!.copyWith(
                          color: colors.text,
                        ),
                      ),
                    ],
                  ),
                ),
                if (forward) arrow,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
