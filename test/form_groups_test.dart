import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/question.dart';

Map<String, dynamic> q(
  String id,
  String label, {
  String type = 'text',
  String? parent,
}) => {'id': id, 'type': type, 'label': label, 'parent': parent};

FormPayload payload(List<Map<String, dynamic>> questions, {List? sets}) =>
    FormPayload.fromJson({
      'id': 'FRM-00054',
      'title': 'Earthwork',
      'version': 1,
      'questions': questions,
      'question_sets': ?sets,
    });

void main() {
  group('Question.isSection', () {
    test('recognises the spellings a server might send', () {
      for (final t in [
        'section',
        'section_break',
        'Section Break',
        'SECTION',
      ]) {
        expect(
          Question.fromJson(q('x', 'A', type: t)).isSection,
          isTrue,
          reason: t,
        );
      }
    });

    test('ordinary question types are not sections', () {
      for (final t in ['text', 'select', 'image', 'table', 'yes_no']) {
        expect(
          Question.fromJson(q('x', 'A', type: t)).isSection,
          isFalse,
          reason: t,
        );
      }
    });
  });

  group('FormPayload.groups with Section Break rows', () {
    // Mirrors form FRM-00054: headings at positions 1, 8 and 22.
    final earthwork = payload([
      q('Q001', 'A. DETAILS OF WORKS', type: 'section'),
      for (var i = 2; i <= 7; i++)
        q('Q${i.toString().padLeft(3, '0')}', 'Detail $i'),
      q('Q008', 'B. Survey and Setting Out', type: 'section'),
      for (var i = 9; i <= 21; i++)
        q('Q${i.toString().padLeft(3, '0')}', 'Survey $i'),
      q('Q022', 'C. Excavation', type: 'section'),
      for (var i = 23; i <= 25; i++)
        q('Q${i.toString().padLeft(3, '0')}', 'Dig $i'),
    ]);

    test('each heading starts a group named exactly as written', () {
      final groups = earthwork.groups(null);
      expect(groups.map((g) => g.title), [
        'A. DETAILS OF WORKS',
        'B. Survey and Setting Out',
        'C. Excavation',
      ]);
    });

    test('questions follow their heading until the next one', () {
      final groups = earthwork.groups(null);
      expect(groups.map((g) => g.questions.length), [6, 13, 3]);
      expect(groups[0].questions.first.id, 'Q002');
      expect(groups[0].questions.last.id, 'Q007');
      expect(groups[1].questions.first.id, 'Q009');
      expect(groups[2].questions.last.id, 'Q025');
    });

    test('heading rows never appear as questions inside a group', () {
      for (final g in earthwork.groups(null)) {
        expect(g.questions.any((x) => x.isSection), isFalse);
      }
    });

    test('questions before the first heading go into a General group', () {
      final p = payload([
        q('Q001', 'Site name'),
        q('Q002', 'A. DETAILS', type: 'section'),
        q('Q003', 'Contractor'),
      ]);
      final groups = p.groups(null);
      expect(groups.map((g) => g.title), ['General', 'A. DETAILS']);
      expect(groups.first.id, FormPayload.generalGroupId);
      expect(groups.first.questions.single.id, 'Q001');
    });

    test('a heading with nothing under it is dropped', () {
      final p = payload([
        q('Q001', 'A. EMPTY', type: 'section'),
        q('Q002', 'B. FULL', type: 'section'),
        q('Q003', 'Something'),
      ]);
      expect(p.groups(null).map((g) => g.title), ['B. FULL']);
    });

    test('heading text is trimmed but keeps its letter', () {
      final p = payload([
        q('Q001', '  C. Excavation  ', type: 'section'),
        q('Q002', 'Depth'),
      ]);
      expect(p.groups(null).single.title, 'C. Excavation');
    });
  });

  group('FormPayload.groups fallbacks', () {
    test('a form with no headings and no sets has no groups', () {
      final p = payload([q('Q001', 'One'), q('Q002', 'Two')]);
      expect(p.groups(null), isEmpty);
    });

    test('headings win over question_sets when both are present', () {
      final p = payload(
        [
          q('Q001', 'A. HEAD', type: 'section'),
          q('Q002', 'Item', parent: 'set1'),
        ],
        sets: [
          {'id': 'set1', 'title': 'Old set', 'projects': []},
        ],
      );
      expect(p.groups(null).map((g) => g.title), ['A. HEAD']);
    });

    test('question_sets still group a form that has no heading rows', () {
      final p = payload(
        [q('Q001', 'One', parent: 'set1'), q('Q002', 'Two', parent: 'set2')],
        sets: [
          {'id': 'set1', 'title': 'Pour', 'projects': []},
          {'id': 'set2', 'title': 'Curing', 'projects': []},
        ],
      );
      final groups = p.groups(null);
      expect(groups.map((g) => g.title), ['Pour', 'Curing']);
      expect(groups[1].questions.single.id, 'Q002');
    });
  });
}
