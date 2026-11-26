import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_colors.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/core/widgets/skeleton.dart';

import '../../../core/storage/outbox_db.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/utils/string_formatter.dart';
import '../../../core/widgets/state_views.dart';
import '../../forms/presentation/form_fill_page.dart';

// ---------------- DRAFTS / SYNC STATUS SCREEN ----------------

class DraftsPage extends StatefulWidget {
  const DraftsPage({super.key, this.asTab = false});

  /// Shown as the home screen's Drafts tab, under its floating bar: no
  /// back button, and the list leaves room at the bottom for the bar.
  final bool asTab;

  @override
  State<DraftsPage> createState() => _DraftsPageState();
}

class _DraftsPageState extends State<DraftsPage> {
  bool isLoading = true;
  List<Map<String, dynamic>> drafts = [];
  Map<String, List<Map<String, dynamic>>> uploadsByDraft = {};

  /// The last failure of a draft's still-queued job and how many tries it
  /// has had — the reason behind the "Couldn't sync yet" banner.
  Map<String, ({String error, int attempts})> lastFailureByDraft = {};

  /// A draft the queue has finished with. It stays on this screen as a
  /// done receipt — otherwise it would just disappear the moment the
  /// connection came back, with nothing to confirm it went through — and
  /// is removed only when the user clears it.
  bool isSynced(Map<String, dynamic> draft) =>
      draft['synced_at'] != null && draft['state'] != 'attention';

  /// A drained draft that was submitted, not just saved — reopening it
  /// can't submit again, so its card offers View rather than Edit.
  bool isSubmitted(Map<String, dynamic> draft) =>
      isSynced(draft) && draft['state'] == OutboxDatabase.syncedState;

  @override
  void initState() {
    super.initState();
    OutboxSync.instance.pendingCount.addListener(_handleQueueChange);
    fetchDrafts();
  }

  @override
  void dispose() {
    OutboxSync.instance.pendingCount.removeListener(_handleQueueChange);
    super.dispose();
  }

  void _handleQueueChange() {
    if (mounted) fetchDrafts();
  }

  Future<void> fetchDrafts() async {
    setState(() => isLoading = true);
    final all = await OutboxDatabase.instance.getAllDrafts();
    final uploads = <String, List<Map<String, dynamic>>>{};
    final failures = <String, ({String error, int attempts})>{};
    for (final draft in all) {
      final localId = draft['local_id'] as String;
      final jobs = await OutboxDatabase.instance.jobsForDraft(localId);
      final uploadJobs = jobs.where((j) => j['kind'] == 'upload').toList();
      if (uploadJobs.isNotEmpty) uploads[localId] = uploadJobs;
      for (final job in jobs) {
        final error = job['last_error'] as String?;
        final attempts = job['attempts'] as int? ?? 0;
        if (error != null && error.isNotEmpty && attempts > 0) {
          failures[localId] = (error: error, attempts: attempts);
        }
      }
    }
    if (!mounted) return;
    setState(() {
      drafts = all;
      uploadsByDraft = uploads;
      lastFailureByDraft = failures;
      isLoading = false;
    });
  }

  Future<void> retry(String localId) async {
    await OutboxDatabase.instance.retryDraft(localId);
    OutboxSync.instance.wake();
    fetchDrafts();
  }

  /// Reopens a draft in the form screen. A submitted one opens read only
  /// — hence the card's View label — so this is the handler for both.
  Future<void> edit(String localId) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FormFillPage.resume(resumeLocalId: localId),
      ),
    );
    fetchDrafts();
  }

  /// Removes an already-synced draft's local record. Nothing is queued
  /// against it and the server already has it, so there's nothing to
  /// warn about — unlike [discard], which throws away unsent work.
  Future<void> clear(String localId) async {
    await OutboxDatabase.instance.deleteDraftAndJobs(localId);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Removed from drafts.')));
    fetchDrafts();
  }

  Future<void> clearAllSynced() async {
    final removed = await OutboxDatabase.instance.clearSyncedDrafts();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed == 1
              ? '1 synced draft cleared.'
              : '$removed synced drafts cleared.',
        ),
      ),
    );
    fetchDrafts();
  }

  /// After a conflict: for the questions changed on both sides, send this
  /// phone's answers anyway. Everything else is merged as usual.
  Future<void> keepMine(String localId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keep your version?'),
        content: const Text(
          'For the questions changed on both sides, your answers will '
          'replace the ones someone else saved on the server. Their other '
          'changes are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Keep mine'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await OutboxDatabase.instance.keepMineAfterConflict(localId);
    OutboxSync.instance.wake();
    fetchDrafts();
  }

  /// After a conflict: for the questions changed on both sides, take the
  /// server's answers. The rest of this phone's changes are kept, and the
  /// draft carries on — a queued submit included.
  Future<void> useTheirs(String localId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Use the server version?'),
        content: const Text(
          'For the questions changed on both sides, the answers saved on '
          'the server are kept and yours are dropped. Your other changes '
          'still go through.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Use theirs'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await OutboxDatabase.instance.resolveConflictWithTheirs(localId);
    OutboxSync.instance.wake();
    fetchDrafts();
  }

  Future<void> discard(String localId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard draft?'),
        content: const Text(
          "This removes it and anything still queued for it. Can't be undone.",
        ),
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
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await OutboxDatabase.instance.deleteDraftAndJobs(localId);
    fetchDrafts();
  }

  Widget buildDraftTile(Map<String, dynamic> draft) {
    final state = draft['state'] as String;
    final localId = draft['local_id'] as String;
    final error = draft['error'] as String?;
    final updatedAt = draft['updated_at'] as int;
    final syncedAt = draft['synced_at'] as int?;
    final synced = isSynced(draft);
    final submitted = isSubmitted(draft);
    // Only a draft still waiting to sync has a failure worth showing.
    final conflict = state == OutboxDatabase.conflictState;
    final failure = state != 'attention' && !conflict && !synced
        ? lastFailureByDraft[localId]
        : null;

    final (label, color, icon) = switch (state) {
      'attention' => ('Needs attention', AppColors.red, Icons.error_outline),
      OutboxDatabase.conflictState => (
        'Changed on server',
        AppColors.orange2,
        Icons.call_split_rounded,
      ),
      _ when submitted => ('Submitted', AppColors.green, Icons.check_circle),
      _ when synced => ('Synced', AppColors.green, Icons.check_circle),
      'syncing' => ('Uploading', AppColors.info, Icons.cloud_upload_outlined),
      _ => ('Waiting to upload', AppColors.yellow, Icons.schedule),
    };

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    draft['form'] as String,
                    style: context.text.titleSmall,
                  ),
                ),
                Chip(
                  avatar: Icon(icon, size: 18, color: color),
                  label: Text(label),
                  backgroundColor: color.withValues(alpha: 0.15),
                  labelStyle: context.text.labelLarge!.copyWith(color: color),
                  side: BorderSide.none,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              synced && syncedAt != null
                  ? '$label ${relativeTime(syncedAt)}'
                  : relativeTime(updatedAt),
              style: context.text.bodyMedium!.copyWith(
                color: context.colors.muted,
              ),
            ),
            if (failure != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                failure.attempts == 1
                    ? 'Last try failed: ${failure.error}'
                    : 'Last try failed (${failure.attempts} tries): '
                          '${failure.error}',
                style: context.text.bodyMedium!.copyWith(
                  color: AppColors.yellow,
                ),
              ),
            ],
            if (error != null && error.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                error,
                style: context.text.bodyMedium!.copyWith(color: AppColors.red),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => edit(localId),
                  child: Text(submitted ? 'View' : 'Edit'),
                ),
                if (conflict) ...[
                  FilledButton.tonal(
                    onPressed: () => keepMine(localId),
                    child: const Text('Keep mine'),
                  ),
                  OutlinedButton(
                    onPressed: () => useTheirs(localId),
                    child: const Text('Use theirs'),
                  ),
                ] else if (state == 'attention')
                  FilledButton.tonal(
                    onPressed: () => retry(localId),
                    child: const Text('Retry'),
                  )
                else if (failure != null)
                  FilledButton.tonal(
                    onPressed: () => OutboxSync.instance.wake(),
                    child: const Text('Retry now'),
                  ),
                if (conflict)
                  const SizedBox.shrink()
                else if (synced)
                  OutlinedButton.icon(
                    onPressed: () => clear(localId),
                    icon: const Icon(Icons.clear, size: 18),
                    label: const Text('Clear'),
                  )
                else
                  OutlinedButton(
                    onPressed: () => discard(localId),
                    child: const Text('Discard'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSynced = drafts.any(isSynced);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.asTab,
        title: const Text('Drafts'),
        actions: [
          if (hasSynced)
            IconButton(
              tooltip: 'Clear synced',
              onPressed: isLoading ? null : clearAllSynced,
              icon: const Icon(Icons.playlist_remove),
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: isLoading ? null : fetchDrafts,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: AppMotion.medium,
        switchInCurve: AppMotion.curve,
        switchOutCurve: AppMotion.curve,
        child: isLoading
            ? const SkeletonList(semanticLabel: 'Loading drafts')
            : drafts.isEmpty
            ? const EmptyStateView(
                icon: Icons.cloud_done_outlined,
                title: 'Nothing queued',
                body:
                    'Drafts you save without a connection wait here '
                    'until they sync.',
              )
            : ListView.builder(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  widget.asTab
                      ? AppSizes.floatingBarClearance +
                            MediaQuery.of(context).padding.bottom
                      : AppSpacing.lg,
                ),
                itemCount: drafts.length,
                itemBuilder: (context, index) => buildDraftTile(drafts[index]),
              ),
      ),
    );
  }
}
