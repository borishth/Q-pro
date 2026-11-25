import 'question.dart';

/// Builds the keyword list handed to the speech engine when dictating an
/// answer to [question].
///
/// Whistle lifts the probability of listed words and phrases while it
/// decodes, which is what lets site vocabulary win against the ordinary
/// words that sound like it — "chainage" over "chain age", "shuttering"
/// over "shattering". Cactus' guidance is to list the words your users say
/// that most people don't, which on this app's forms means the question's
/// own wording and the option values it offers.
///
/// A phrase counts as one entry, so multi-word option values are kept whole
/// rather than split; the engine also matches each entry in three casings,
/// so nothing here needs to be case-normalised.
///
/// Capped at [maxKeywords]: Cactus measures ~100 entries as the sweet spot
/// (a thousand scores slightly worse), and a form's own vocabulary is well
/// inside that.
List<String> dictationKeywords(
  Question question, {
  String? formTitle,
  String? sectionTitle,
  int maxKeywords = 100,
}) {
  final seen = <String>{};
  final out = <String>[];

  void add(String? raw) {
    if (raw == null || out.length >= maxKeywords) return;
    final value = raw.trim();
    if (value.isEmpty) return;
    // A key the user would never say out loud adds nothing and costs a slot.
    if (!_hasLetter(value)) return;
    if (!seen.add(value.toLowerCase())) return;
    out.add(value);
  }

  // Option values first: these are the most answer-shaped words on the
  // screen, and the ones most worth protecting from a mishearing.
  for (final option in question.options) {
    add(_clean(option));
  }

  // Then the question's own wording, as whole phrase and as terms. The
  // phrase helps when the user reads the question back; the individual
  // terms cover an answer that reuses only part of it.
  final label = _clean(_stripLeadingLetter(question.label));
  add(label);
  for (final word in _distinctiveWords(label)) {
    add(word);
  }

  // The section heading and form title describe the work being inspected
  // ("Survey and Setting Out", "Excavation"), so they are usually the
  // vocabulary of the answer too.
  final section = _clean(_stripLeadingLetter(sectionTitle ?? ''));
  for (final word in _distinctiveWords(section)) {
    add(word);
  }
  for (final word in _distinctiveWords(_clean(formTitle ?? ''))) {
    add(word);
  }

  return out;
}

/// Words worth biasing on their own: short and common ones gain nothing, and
/// each one spent is a slot not given to a term that needs the help.
Iterable<String> _distinctiveWords(String text) => text
    .split(RegExp(r'[^A-Za-z0-9/&.-]+'))
    .map((w) => w.trim())
    .where((w) => w.length >= 4 && _hasLetter(w))
    .where((w) => !_stopWords.contains(w.toLowerCase()));

bool _hasLetter(String s) => RegExp(r'[A-Za-z]').hasMatch(s);

/// Collapses the whitespace and drops the markup a label may carry, so the
/// engine is given the words and nothing else.
String _clean(String raw) => raw
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll(RegExp(r'[*_`]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Removes the "A. " / "3) " enumeration a heading or question carries, so
/// the letter isn't biased as if it were a word.
String _stripLeadingLetter(String raw) =>
    raw.replaceFirst(RegExp(r'^\s*[A-Za-z0-9]{1,3}\s*[.)\]-]\s*'), '');

/// Function words, plus the form-boilerplate verbs that appear on nearly
/// every question ("provide details of ...") and so carry no signal.
const _stopWords = <String>{
  'about', 'above', 'after', 'also', 'and', 'any', 'are', 'been', 'before',
  'being', 'below', 'between', 'both', 'but', 'details', 'does', 'during',
  'each', 'either', 'enter', 'for', 'from', 'give', 'has', 'have', 'here',
  'how', 'into', 'its', 'mention', 'more', 'most', 'must', 'not', 'other',
  'over', 'please', 'provide', 'should', 'some', 'specify', 'state', 'such',
  'than', 'that', 'the', 'their', 'them', 'then', 'there', 'these', 'this',
  'those', 'through', 'type', 'under', 'until', 'using', 'very', 'was',
  'were', 'what', 'when', 'where', 'whether', 'which', 'while', 'will',
  'with', 'would', 'write', 'your',
};
