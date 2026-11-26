import 'dart:convert';

/// Brings an answer to the form the server stores it in, so what the phone
/// sent can be compared with what `forms.get_submission` gives back.
///
/// Mirrors `_coerce` / `_decode` in the backend's `submission_service.py`:
/// - Number, Currency, Rating → a number (`"5"` and `5` both become 5.0);
/// - Date → `YYYY-MM-DD`;
/// - Yes/No, and Checkbox without options → true / false
///   (`"1"`, `"true"`, `"yes"`, `"y"` are true);
/// - File, Image → the list of links (the server keeps `{url, comment}`
///   objects; a bare link or a list of links means the same);
/// - Multi Select, Checkbox with options, Table → a list (Table rows lose
///   the `_submission` / `_status` keys the server adds);
/// - anything else → text.
///
/// A blank answer (`null`, `""`, `[]`, `{}`) normalises to null: the
/// server doesn't store it at all.
class AnswerNormalizer {
  /// [types] maps question id to its type as the app's form definition
  /// has it (`number`, `yes_no`, `image`, …) and [hasOptions] says which
  /// questions list options (it decides what a Checkbox stores). A question
  /// missing from [types] is compared as text.
  const AnswerNormalizer({this.types = const {}, this.hasOptions = const {}});

  /// Built from a cached `form:<id>` definition (the raw `get_form` reply).
  factory AnswerNormalizer.fromFormJson(Map<String, dynamic>? form) {
    final types = <String, String>{};
    final options = <String>{};
    for (final q in (form?['questions'] as List? ?? const [])) {
      if (q is! Map) continue;
      final id = q['id']?.toString();
      if (id == null || id.isEmpty) continue;
      types[id] = (q['type']?.toString() ?? 'text').toLowerCase();
      final opts = q['options'];
      if (opts is List
          ? opts.isNotEmpty
          : (opts?.toString().trim() ?? '') != '') {
        options.add(id);
      }
    }
    return AnswerNormalizer(types: types, hasOptions: options);
  }

  final Map<String, String> types;
  final Set<String> hasOptions;

  /// [answers] with every answer normalised and every blank one dropped.
  Map<String, Object> normalizeAll(Map<String, dynamic> answers) => {
    for (final e in answers.entries) e.key: ?normalize(e.key, e.value),
  };

  /// Whether the server's [stored] answers hold every non-blank answer in
  /// [sent], as the server would have stored it. Extra answers on the
  /// server — ones it fills in itself from the project — are ignored.
  bool serverHas(Map<String, dynamic> sent, Map<String, dynamic> stored) {
    final want = normalizeAll(sent);
    final have = normalizeAll(stored);
    for (final e in want.entries) {
      if (!have.containsKey(e.key)) return false;
      if (jsonEncode(have[e.key]) != jsonEncode(e.value)) return false;
    }
    return true;
  }

  Object? normalize(String questionId, Object? value) {
    if (_isBlank(value)) return null;
    final type = types[questionId] ?? 'text';
    switch (type) {
      case 'number' || 'currency' || 'rating':
        final n = value is num ? value : num.tryParse('$value'.trim());
        return n?.toDouble() ?? '$value';
      case 'date':
        final d = DateTime.tryParse('$value'.trim());
        if (d == null) return '$value'.trim();
        return '${d.year.toString().padLeft(4, '0')}-'
            '${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
      case 'yes_no':
        return _bool(value);
      case 'checkbox':
        return hasOptions.contains(questionId) ? _list(value) : _bool(value);
      case 'file' || 'image':
        final links = _links(value);
        return links.isEmpty ? null : links;
      case 'multi_select':
        return _list(value);
      case 'table':
        final rows = _list(value);
        return rows is List
            ? [
                for (final r in rows)
                  r is Map
                      ? {
                          for (final e in r.entries)
                            if (!'${e.key}'.startsWith('_') &&
                                !_isBlank(e.value))
                              '${e.key}': _scalar(e.value),
                        }
                      : r,
              ]
            : rows;
      default:
        return value is String ? value : '$value';
    }
  }

  static bool _isBlank(Object? v) =>
      v == null ||
      (v is String && v.isEmpty) ||
      (v is List && v.isEmpty) ||
      (v is Map && v.isEmpty);

  static bool _bool(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    return const {'1', 'true', 'yes', 'y'}.contains('$v'.trim().toLowerCase());
  }

  static Object? _list(Object? v) {
    if (v is String) {
      try {
        return jsonDecode(v);
      } catch (_) {
        return v;
      }
    }
    return v;
  }

  static List<String> _links(Object? v) {
    var value = v;
    if (value is String) {
      value = value.trimLeft().startsWith('[') ? _list(value) : [value];
    }
    if (value is! List) return const [];
    return [
      for (final item in value)
        if (item is String && item.isNotEmpty)
          item
        else if (item is Map && '${item['url'] ?? ''}'.isNotEmpty)
          '${item['url']}',
    ];
  }

  /// Table cells: numbers compared as numbers, the rest as text.
  static Object _scalar(Object? v) {
    if (v is num) return v.toDouble();
    final n = num.tryParse('$v');
    return n != null ? n.toDouble() : '$v';
  }
}
