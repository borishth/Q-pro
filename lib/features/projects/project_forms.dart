import '../forms/models/form_summary.dart';
import '../forms/models/submission_row.dart';
import '../stages/models/hierarchy.dart';
import '../stages/models/stage_dashboard.dart';
import 'models/project.dart';

// ---------------- PROJECT-WIDE FORM LIST ----------------
//
// Flattens a project's stage tree into one list of forms, each tagged with
// the folder path it lives under. The tree itself is unchanged: this only
// reads it, using the same two calls the folder screens use
// (`hierarchy.get_hierarchy` for the nodes, `hierarchy.get_stage` per node)
// plus the latest row of `forms.get_submissions` for each form.

/// The three tabs on the project forms screen. These group the existing
/// workflow statuses; they are not new statuses of their own.
enum FormListStatus {
  available('Available'),
  inProgress('In Progress'),
  approval('Approval');

  const FormListStatus(this.label);
  final String label;
}

/// Which tab a form belongs on, from its latest submission's status on the
/// server (the Form Submission `status` values):
/// - nothing submitted yet, or `Cancelled` → Available (a new one can be
///   started)
/// - `Draft` → In Progress (saved but not sent for approval)
/// - `Submitted`, `In Review` (with an approver) and `Approved`, `Rejected`,
///   `Rework Required`, `Completed` (an approver has decided) → Approval
/// - anything unrecognised → In Progress, so it stays visible as open work
///
/// A form with an unsent draft on this device is In Progress whatever the
/// server says; see [ProjectFormEntry.listStatus].
FormListStatus listStatusFor(String? submissionStatus) {
  switch (submissionStatus) {
    case null:
    case '':
    case 'Cancelled':
      return FormListStatus.available;
    case 'Draft':
      return FormListStatus.inProgress;
    case 'Submitted':
    case 'In Review':
    case 'Approved':
    case 'Rejected':
    case 'Rework Required':
    case 'Completed':
      return FormListStatus.approval;
    default:
      return FormListStatus.inProgress;
  }
}

/// The time filter on the form-status ring. Calendar periods: a week
/// starts on Monday, a month on the 1st, a year on 1 January.
enum StatsRange {
  week('This week'),
  month('This month'),
  year('This year'),
  all('All time');

  const StatsRange(this.label);
  final String label;

  /// First moment of the period containing [now]; null for [all].
  DateTime? startFor(DateTime now) => switch (this) {
    StatsRange.week => DateTime(
      now.year,
      now.month,
      now.day - (now.weekday - 1),
    ),
    StatsRange.month => DateTime(now.year, now.month),
    StatsRange.year => DateTime(now.year),
    StatsRange.all => null,
  };
}

/// The entries that count for [range]: every entry for All time, otherwise
/// those whose latest submission was last changed within the period. A
/// form that was never submitted has no date, so it only counts in All
/// time.
List<ProjectFormEntry> entriesIn(
  List<ProjectFormEntry> entries,
  StatsRange range,
  DateTime now,
) {
  final start = range.startFor(now);
  if (start == null) return entries;
  return [
    for (final e in entries)
      if (_modifiedOf(e) case final d? when !d.isBefore(start)) e,
  ];
}

DateTime? _modifiedOf(ProjectFormEntry e) {
  final raw = e.latest?.modified;
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

/// One form at one location in a project's tree. The same form attached to
/// two stages is two entries, since each has its own submissions.
class ProjectFormEntry {
  const ProjectFormEntry({
    required this.projectId,
    required this.projectCode,
    required this.form,
    required this.stageId,
    required this.folders,
    required this.latest,
    required this.canFill,
    required this.canViewHistory,
    this.localDraftId,
    this.submittingDraftId,
  });

  final String projectId;
  final String projectCode;
  final FormSummary form;

  /// The stage the form is attached to. Passed unchanged to the fill and
  /// history screens.
  final String stageId;

  /// Stage names from the top of the tree down to [stageId], inclusive.
  final List<String> folders;

  /// Latest submission of this form on this stage, or null if none.
  final SubmissionRow? latest;

  final bool canFill;
  final bool canViewHistory;

  /// An unsent draft of this form on this phase on this device: started and
  /// left, saved as a draft, or stuck needing attention. Opening the form
  /// continues it.
  final String? localDraftId;

  /// A draft of this form on this phase whose submit is queued on this
  /// device and still to reach the server. Shown as "Submitting" — never
  /// as available to fill, which would invite a second copy.
  final String? submittingDraftId;

  /// Waiting on this phone to be submitted.
  bool get isSubmitting => localDraftId == null && submittingDraftId != null;

  String get key => '$stageId::${form.id}';

  /// "PRJ-0001 / Structural Frame / Beams & Slabs / Level 1 Slab"
  String get path => [projectCode, ...folders].join(' / ');

  /// Work started on this device counts as In Progress even before the
  /// server has heard of it; a submit queued here counts as on its way to
  /// approval; otherwise the latest submission decides.
  FormListStatus get listStatus => localDraftId != null
      ? FormListStatus.inProgress
      : submittingDraftId != null
      ? FormListStatus.approval
      : listStatusFor(latest?.status);

  /// Who the form is currently with: the pending assignee, otherwise whoever
  /// last submitted it.
  String? get assignee {
    final row = latest;
    if (row == null) return null;
    final current = row.currentAssignee;
    if (current != null && current.isNotEmpty) return current;
    final by = row.submittedBy;
    return (by != null && by.isNotEmpty) ? by : null;
  }

  /// Case-insensitive match on the form name or any part of its path.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return form.title.toLowerCase().contains(q) ||
        path.toLowerCase().contains(q);
  }
}

/// A stage's forms and permissions; null when it can't be had (offline
/// and never saved), which leaves its forms out.
typedef StageLoader = Future<StageDashboard?> Function(StageNode node);

/// Every node of [nodes] at any depth, in tree order, whose own forms the
/// user may open — the same rule [collectProjectForms] walks by.
List<StageNode> reachableNodes(List<StageNode> nodes) => [
  for (final node in nodes) ...[
    if (node.isReachable) node,
    ...reachableNodes(node.children),
  ],
];

typedef LatestSubmissionLoader = Future<SubmissionRow?> Function(
  String stageId,
  String formId,
);

/// Walks every node of [nodes] (any depth) and returns each active form the
/// user can see, in tree order. Follows the same access rules as the stage
/// screen: a `contextOnly` node's own forms are skipped but its children
/// are still walked, and a stage without Form `view` permission has its
/// forms hidden. [localDrafts] maps `stageId::formId` to an unsent draft on
/// this device (see `OutboxDatabase.inProgressDraftsByFormStage`).
Future<List<ProjectFormEntry>> collectProjectForms({
  required Project project,
  required List<StageNode> nodes,
  required StageLoader loadStage,
  required LatestSubmissionLoader loadLatest,
  Map<String, String> localDrafts = const {},
  Map<String, String> submittingDrafts = const {},
}) async {
  final code = project.projectCode.isNotEmpty
      ? project.projectCode
      : project.name;

  // One future per reachable node, gathered in depth-first order so the
  // final list keeps the tree's order while the requests run in parallel.
  final perNode = <Future<List<ProjectFormEntry>>>[];

  void walk(List<StageNode> level, List<String> parents) {
    for (final node in level) {
      final folders = [...parents, node.name];
      if (node.isReachable) {
        perNode.add(
          _formsOf(
            node,
            folders,
            project.name,
            code,
            loadStage,
            loadLatest,
            localDrafts,
            submittingDrafts,
          ),
        );
      }
      walk(node.children, folders);
    }
  }

  walk(nodes, const []);
  final groups = await Future.wait(perNode);
  return [for (final g in groups) ...g];
}

Future<List<ProjectFormEntry>> _formsOf(
  StageNode node,
  List<String> folders,
  String projectId,
  String projectCode,
  StageLoader loadStage,
  LatestSubmissionLoader loadLatest,
  Map<String, String> localDrafts,
  Map<String, String> submittingDrafts,
) async {
  final stage = await loadStage(node);
  if (stage == null || !stage.of('Form').can('view')) return const [];
  final submissionPerm = stage.of('Form Submission');
  final canViewHistory = submissionPerm.can('view');
  final forms = stage.forms.where((f) => f.isActive).toList();

  final latest = await Future.wait([
    for (final f in forms)
      canViewHistory ? loadLatest(node.id, f.id) : Future.value(null),
  ]);

  return [
    for (var i = 0; i < forms.length; i++)
      ProjectFormEntry(
        projectId: projectId,
        projectCode: projectCode,
        form: forms[i],
        stageId: node.id,
        folders: folders,
        // Never attach a submission that belongs to a different project.
        latest: latest[i]?.project == projectId ? latest[i] : null,
        canFill: submissionPerm.can('create'),
        canViewHistory: canViewHistory,
        localDraftId: localDrafts['${node.id}::${forms[i].id}'],
        submittingDraftId: submittingDrafts['${node.id}::${forms[i].id}'],
      ),
  ];
}
