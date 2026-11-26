import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart' show NetworkException;

import '../../core/network/cache_fallback.dart';
import '../../core/network/infrive_api.dart';
import '../../core/network/session.dart';
import '../../core/storage/outbox_db.dart';
import '../forms/models/submission_row.dart';
import '../stages/models/stage_dashboard.dart';
import 'models/project.dart';
import 'project_forms.dart';

/// A project's form list and whether any of it came from this device's
/// saved copy instead of the server.
typedef ProjectFormsLoad = ({List<ProjectFormEntry> entries, bool fromCache});

/// Every form in [project] with its latest submission, shared by the project
/// overview (for its counts), the project forms list and the home analytics.
///
/// Uses the same server calls as the stage screens: `hierarchy.get_hierarchy`
/// for the tree, `hierarchy.get_stage` for each reachable node's forms and
/// permissions, and the first row of `forms.get_submissions` (newest first)
/// for each form's latest submission.
///
/// Offline — or when a call can't get through — each of those falls back
/// to the copy saved on this device, one call at a time: a stage never
/// opened (or downloaded) is left out rather than failing the whole list,
/// and a form whose latest submission isn't saved counts as not started.
/// Only a tree that has never been saved at all is an error.
Future<ProjectFormsLoad> loadProjectForms(
  Project project, {
  InfriveApi? api,
}) async {
  final source = api ?? infrive;
  var fromCache = false;

  final hierarchy = await liveOrCached(
    () => source.getHierarchy(project.name),
    () => source.cachedHierarchy(project.name),
  );
  fromCache |= hierarchy.fromCache;

  final localDrafts = await OutboxDatabase.instance
      .inProgressDraftsByFormStage();
  final submittingDrafts = await OutboxDatabase.instance
      .submittingDraftsByFormStage();

  final entries = await collectProjectForms(
    localDrafts: localDrafts,
    submittingDrafts: submittingDrafts,
    project: project,
    nodes: hierarchy.value.nodes,
    loadStage: (node) async {
      try {
        final stage = await liveOrCached<StageDashboard>(
          () => source.getStage(node.id),
          () => source.cachedStage(node.id),
        );
        fromCache |= stage.fromCache;
        return stage.value;
      } on NetworkException {
        fromCache = true;
        return null; // never saved: leave this stage's forms out
      }
    },
    loadLatest: (stageId, formId) async {
      try {
        final rows = await liveOrCached<List<SubmissionRow>>(
          () => source.getSubmissions(
            project: project.name,
            form: formId,
            stage: stageId,
            limit: 1,
          ),
          () => source.cachedSubmissions(
            project: project.name,
            form: formId,
            stage: stageId,
            limit: 1,
          ),
        );
        fromCache |= rows.fromCache;
        return rows.value.isEmpty ? null : rows.value.first;
      } on NetworkException {
        fromCache = true;
        return null;
      }
    },
  );
  return (entries: entries, fromCache: fromCache);
}
