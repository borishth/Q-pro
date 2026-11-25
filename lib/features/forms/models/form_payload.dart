import 'question.dart';

/// A named group of questions inside one form, e.g. "Pour & Curing".
/// Questions join a set through their `parent` field.
///
/// Wire shape (inside `form_payload`):
/// `"question_sets": [{"id": "...", "title": "...", "projects": ["PRJ-0002"]}]`
class QuestionSet {
  const QuestionSet({
    required this.id,
    required this.title,
    this.projects = const [],
  });

  final String id;
  final String title;

  /// Projects this set is limited to. Empty means every project the form is
  /// used on.
  final List<String> projects;

  bool appliesTo(String? projectId) =>
      projects.isEmpty || (projectId != null && projects.contains(projectId));

  factory QuestionSet.fromJson(Map<String, dynamic> json) => QuestionSet(
    id: json['id']?.toString() ?? '',
    title: json['title']?.toString() ?? 'Untitled set',
    projects: [for (final p in (json['projects'] as List? ?? const [])) '$p'],
  );
}

/// One group of questions shown together under a heading, e.g.
/// "A. DETAILS OF WORKS". Built by [FormPayload.groups].
class FormGroup {
  const FormGroup({
    required this.id,
    required this.title,
    required this.questions,
  });

  /// The id of the heading question (or the question set) it came from.
  final String id;

  /// The heading text exactly as the form defines it, letter included.
  final String title;

  /// Only real questions: heading rows never appear here.
  final List<Question> questions;
}

/// The question list for one form, embedded in a [SubmissionDetail] as
/// `form_payload`.
class FormPayload {
  const FormPayload({
    required this.id,
    required this.title,
    required this.version,
    required this.questions,
    this.questionSets = const [],
  });

  final String id;
  final String title;
  final int version;
  final List<Question> questions;

  /// Optional grouping. A form without sets shows all its questions at once.
  final List<QuestionSet> questionSets;

  /// Id of the set that collects questions whose `parent` names no known
  /// set, so a question is never left unreachable.
  static const otherSetId = '__other__';

  /// The sets to offer on [projectId], in template order. Questions that
  /// belong to no set are gathered into a trailing "Other questions" set.
  /// Empty when the form has no sets at all.
  List<QuestionSet> setsFor(String? projectId) {
    if (questionSets.isEmpty) return const [];
    final known = {for (final s in questionSets) s.id};
    final sets = [
      for (final s in questionSets)
        if (s.appliesTo(projectId) && questions.any((q) => q.parent == s.id)) s,
    ];
    if (questions.any((q) => !known.contains(q.parent))) {
      sets.add(const QuestionSet(id: otherSetId, title: 'Other questions'));
    }
    return sets;
  }

  /// Questions in [setId], in template order.
  List<Question> questionsIn(String setId) {
    if (setId == otherSetId) {
      final known = {for (final s in questionSets) s.id};
      return [
        for (final q in questions)
          if (!known.contains(q.parent)) q,
      ];
    }
    return [
      for (final q in questions)
        if (q.parent == setId) q,
    ];
  }

  /// Id of the group that collects questions placed before the first
  /// heading, so none is left unreachable.
  static const generalGroupId = '__general__';

  /// The form laid out as groups, in template order:
  /// 1. If the form has heading rows ("Section Break"), each heading starts
  ///    a group holding the questions that follow it. Questions before the
  ///    first heading go into a leading "General" group. Headings with no
  ///    questions under them are dropped.
  /// 2. Otherwise, if the server sent `question_sets`, each set is a group.
  /// 3. Otherwise empty: the form has no grouping and lists its questions
  ///    in one run.
  List<FormGroup> groups(String? projectId) {
    if (questions.any((q) => q.isSection)) {
      final result = <FormGroup>[];
      var currentId = generalGroupId;
      var currentTitle = 'General';
      var items = <Question>[];

      for (final q in questions) {
        if (q.isSection) {
          if (items.isNotEmpty) {
            result.add(
              FormGroup(id: currentId, title: currentTitle, questions: items),
            );
          }
          currentId = q.id;
          currentTitle = q.label.trim();
          items = <Question>[];
        } else {
          items.add(q);
        }
      }
      if (items.isNotEmpty) {
        result.add(
          FormGroup(id: currentId, title: currentTitle, questions: items),
        );
      }
      return result;
    }
    return [
      for (final set in setsFor(projectId))
        FormGroup(id: set.id, title: set.title, questions: questionsIn(set.id)),
    ];
  }

  factory FormPayload.fromJson(Map<String, dynamic> json) => FormPayload(
    id: json['id']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    version: (json['version'] as num?)?.toInt() ?? 1,
    questions: [
      for (final q in (json['questions'] as List? ?? const []))
        Question.fromJson(Map<String, dynamic>.from(q as Map)),
    ],
    questionSets: [
      for (final s in (json['question_sets'] as List? ?? const []))
        QuestionSet.fromJson(Map<String, dynamic>.from(s as Map)),
    ],
  );
}
