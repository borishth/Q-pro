/// One question inside a [FormPayload]. `type` is one of: text, textarea,
/// number, currency, rating, date, datetime, yes_no, checkbox, select,
/// radio, multi_select, table, file, image, signature, section (a heading,
/// not a question). `rule` may carry
/// extra behaviour tokens — see `FieldBehaviour.parse`.
class Question {
  const Question({
    required this.id,
    required this.type,
    required this.label,
    required this.required,
    this.options = const [],
    this.help,
    this.rule,
    this.parent,
    stat this.defaultValue,
  });

  final String id;
  final String type;
  final String label;
  final bool required;
  final List<String> options;
  final String? help;
  final String? rule;
  final String? parent;
  final String? defaultValue;

  /// True for a heading row such as "A. DETAILS OF WORKS". These are stored
  /// in the backend as Form Question rows of type "Section Break": they
  /// have no answer, and every question after one belongs to it until the
  /// next heading. Accepts the spellings a server might send for it.
  bool get isSection {
    final t = type.toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    return t == 'section' || t == 'section_break';
  }

  factory Question.fromJson(Map<String, dynamic> json) => Question(
    id: json['id']?.toString() ?? '',
    type: json['type']?.toString() ?? 'text',
    label: json['label']?.toString() ?? '',
    required: json['required'] == true,
    options: [for (final o in (json['options'] as List? ?? const [])) '$o'],
    help: json['help']?.toString(),
    rule: json['rule']?.toString(),
    parent: json['parent']?.toString(),
    defaultValue: json['default']?.toString(),
  );
}
