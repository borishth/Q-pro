/// Parses the extra `;`-separated tokens the web form builder packs into a
/// question's `rule` string — `readonly`, `hidden`, `depends_on:<expr>`,
/// `link:<form id>` — since the backend has no dedicated columns for them.
/// Unrecognised tokens (min/max/regex/...) are left in [validationRule].
class FieldBehaviour {
  const FieldBehaviour({
    required this.validationRule,
    required this.readOnly,
    required this.hidden,
    required this.dependsOn,
    required this.link,
  });

  final String validationRule;
  final bool readOnly;
  final bool hidden;
  final String dependsOn;
  final String link;

  factory FieldBehaviour.parse(String? raw) {
    var readOnly = false;
    var hidden = false;
    var dependsOn = '';
    var link = '';
    final rest = <String>[];

    for (final part
        in (raw ?? '')
            .split(RegExp(r'[;\n]'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)) {
      if (part == 'readonly') {
        readOnly = true;
      } else if (part == 'hidden') {
        hidden = true;
      } else if (part.startsWith('depends_on:')) {
        dependsOn = part.substring('depends_on:'.length);
      } else if (part.startsWith('link:')) {
        link = part.substring('link:'.length);
      } else {
        rest.add(part);
      }
    }

    return FieldBehaviour(
      validationRule: rest.join(';'),
      readOnly: readOnly,
      hidden: hidden,
      dependsOn: dependsOn,
      link: link,
    );
  }
}

/// The question a `depends_on` rule points at, and the answers to it that
/// make the dependent question show.
class DependsOn {
  const DependsOn(this.questionCode, this.allowedValues);

  /// The controlling question's `id` (its question code, e.g. "Q010").
  final String questionCode;

  /// Answers to [questionCode] that make the dependent question show.
  final List<String> allowedValues;
}

/// Reads the `depends_on` part of a question's [rule]:
/// - `depends_on:Q010~Compliance,Non-Compliance,Not Applicable` (the format
///   the backend stores: show when Q010's answer is any of the listed values)
/// - `depends_on:Q010=Yes` (a single value)
///
/// Returns null when the rule has no `depends_on`, or only a form that names
/// no values (`depends_on:Q010`, `depends_on:Q010!=x`). With several
/// conditions joined by `&`, the first names the controlling question.
DependsOn? parseDependsOn(String? rule) {
  final expr = FieldBehaviour.parse(rule).dependsOn;
  if (expr.isEmpty) return null;
  final cond = expr.split('&').first.trim();

  final tilde = cond.indexOf('~');
  if (tilde > 0) {
    return DependsOn(cond.substring(0, tilde).trim(), [
      for (final v in cond.substring(tilde + 1).split(','))
        if (v.trim().isNotEmpty) v.trim(),
    ]);
  }
  final m = RegExp(r'^([^=!~]+?)\s*=\s*(.+)$').firstMatch(cond);
  if (m != null) return DependsOn(m[1]!.trim(), [m[2]!.trim()]);
  return null;
}

/// Evaluates a `depends_on` expression against the current answers:
/// `CODE~a,b,c` (answer is one of the values), `CODE=value`, `CODE!=value`,
/// or a bare `CODE` meaning "answered". Values compare case-insensitively.
/// Conditions joined by `&` must all hold.
bool dependsMet(String expr, Map<String, dynamic> answers) {
  bool isBlank(dynamic v) =>
      v == null || v == '' || v == false || (v is List && v.isEmpty);

  String asText(dynamic v) {
    if (v == true) return 'yes';
    if (v == false) return 'no';
    if (v is List) return v.join(',').toLowerCase();
    return '${v ?? ''}'.toLowerCase();
  }

  return expr.split('&').map((e) => e.trim()).where((e) => e.isNotEmpty).every((
    condition,
  ) {
    final tilde = condition.indexOf('~');
    if (tilde > 0) {
      final answer = answers[condition.substring(0, tilde).trim()];
      if (isBlank(answer)) return false;
      final allowed = {
        for (final v in condition.substring(tilde + 1).split(','))
          if (v.trim().isNotEmpty) v.trim().toLowerCase(),
      };
      return answer is List
          ? answer.any((x) => allowed.contains('$x'.trim().toLowerCase()))
          : allowed.contains(asText(answer).trim());
    }

    final match = RegExp(r'^([^=!]+?)\s*(!=|=)\s*(.*)$').firstMatch(condition);
    if (match == null) return !isBlank(answers[condition]);

    final answer = answers[match[1]!.trim()];
    final value = match[3]!.trim().toLowerCase();
    final hit = answer is List
        ? answer.map((x) => '$x'.toLowerCase()).contains(value)
        : asText(answer) == value;
    return match[2] == '=' ? hit : !hit;
  });
}
