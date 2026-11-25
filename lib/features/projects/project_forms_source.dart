import '../../core/network/session.dart';
import '../../core/storage/outbox_db.dart';
import 'models/project.dart';
import 'project_forms.dart';

/// Every form in [project] with its latest submission, shared by the project
/// overview (for its counts) and the project forms list.
///
/// Uses the same server calls as the stage screens: `hierarchy.get_hierarchy`
/// for the tree, `hierarchy.get_stage` for each reachable node's forms and
/// permissions, and the first row of `forms.get_submissions` (newest first)
/// for each form's latest submission.
Future<List<ProjectFormEntry>> loadProjectForms(Project project) async {
  final hierarchy = await infrive.getHierarchy(project.name);
  final localDrafts = await OutboxDatabase.instance
      .inProgressDraftsByFormStage();
  return collectProjectForms(
    localDrafts: localDrafts,
    project: project,
    nodes: hierarchy.nodes,
    loadStage: (node) async => infrive.getStage(node.id),
    loadLatest: (stageId, formId) async {
      final rows = await infrive.getSubmissions(
        project: project.name,
        form: formId,
        stage: stageId,
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    },
  );
}
