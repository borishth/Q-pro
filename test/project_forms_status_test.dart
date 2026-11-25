import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/features/forms/models/form_summary.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:q_pro/features/projects/models/project.dart';
import 'package:q_pro/features/projects/project_forms.dart';
import 'package:q_pro/features/stages/models/hierarchy.dart';
import 'package:q_pro/features/stages/models/stage_dashboard.dart';

SubmissionRow row(String status, {String project = 'PRJ-1'}) =>
    SubmissionRow.fromJson({
      'name': 'SUB-1',
      'form': 'FORM-1',
      'project': project,
      'stage': 'STG-1',
      'status': status,
    });

ProjectFormEntry entry({SubmissionRow? latest, String? localDraftId}) =>
    ProjectFormEntry(
      projectId: 'PRJ-1',
      projectCode: 'P1',
      form: FormSummary.fromJson({
        'name': 'FORM-1',
        'form_name': 'Earthwork',
        'status': 'Active',
      }),
      stageId: 'STG-1',
      folders: const ['Basement'],
      latest: latest,
      canFill: true,
      canViewHistory: true,
      localDraftId: localDraftId,
    );

void main() {
  group('listStatusFor (backend Form Submission statuses)', () {
    const expected = {
      null: FormListStatus.available,
      '': FormListStatus.available,
      'Cancelled': FormListStatus.available,
      'Draft': FormListStatus.inProgress,
      'Submitted': FormListStatus.approval,
      'In Review': FormListStatus.approval,
      'Approved': FormListStatus.approval,
      'Rejected': FormListStatus.approval,
      'Rework Required': FormListStatus.approval,
      'Completed': FormListStatus.approval,
    };
    for (final e in expected.entries) {
      test('${e.key ?? 'no submission'} → ${e.value.label}', () {
        expect(listStatusFor(e.key), e.value);
      });
    }

    test('an unrecognised status stays visible as In Progress', () {
      expect(listStatusFor('Something New'), FormListStatus.inProgress);
    });
  });

  group('ProjectFormEntry.listStatus', () {
    test('an unsent draft on this device is In Progress', () {
      expect(
        entry(localDraftId: 'local-1').listStatus,
        FormListStatus.inProgress,
      );
    });

    test('a device draft wins over the server status', () {
      expect(
        entry(latest: row('Approved'), localDraftId: 'local-1').listStatus,
        FormListStatus.inProgress,
      );
    });

    test('without a device draft, the latest submission decides', () {
      expect(entry().listStatus, FormListStatus.available);
      expect(entry(latest: row('Draft')).listStatus, FormListStatus.inProgress);
      expect(
        entry(latest: row('Rejected')).listStatus,
        FormListStatus.approval,
      );
    });
  });

  test(
    'collectProjectForms attaches a device draft to its stage and form',
    () async {
      final project = Project.fromJson({
        'name': 'PRJ-1',
        'project_name': 'University of Delhi',
        'project_code': 'UOD',
      });
      final nodes = [
        StageNode.fromJson({
          'id': 'STG-1',
          'name': 'Earthwork',
          'permissions': {'view': true},
        }),
        StageNode.fromJson({
          'id': 'STG-2',
          'name': 'Plastering',
          'permissions': {'view': true},
        }),
      ];
      StageDashboard stage(String id) => StageDashboard.fromJson({
        'id': id,
        'name': id,
        'permissions': {
          'Form': {'view': true},
          'Form Submission': {'view': true, 'create': true},
        },
        'forms': [
          {'name': 'FORM-1', 'form_name': 'Checklist', 'status': 'Active'},
        ],
      });

      final entries = await collectProjectForms(
        project: project,
        nodes: nodes,
        loadStage: (n) async => stage(n.id),
        loadLatest: (stageId, formId) async =>
            stageId == 'STG-2' ? row('Approved') : null,
        localDrafts: const {'STG-1::FORM-1': 'local-9'},
      );

      expect(entries, hasLength(2));
      expect(entries[0].localDraftId, 'local-9');
      expect(entries[0].listStatus, FormListStatus.inProgress);
      expect(entries[1].localDraftId, isNull);
      expect(entries[1].listStatus, FormListStatus.approval);
    },
  );
}
