import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/features/forms/models/dictation_keywords.dart';
import 'package:q_pro/features/forms/models/question.dart';

/// The keyword list is where most of the dictation accuracy on form answers
/// comes from: the engine lifts the probability of what it is given, so a
/// list padded with function words spends the budget on nothing, and a list
/// that drops the option values loses the words most worth protecting.

Question q({
  String id = 'Q1',
  String type = 'text',
  String label = '',
  List<String> options = const [],
}) =>
    Question(
      id: id,
      type: type,
      label: label,
      required: false,
      options: options,
    );

void main() {
  group('dictationKeywords', () {
    test('lists the option values first, and keeps each phrase whole', () {
      final keywords = dictationKeywords(
        q(
          label: 'Type of strata encountered',
          options: ['Soft rock', 'Hard rock', 'Ordinary soil'],
        ),
      );

      expect(keywords.take(3), ['Soft rock', 'Hard rock', 'Ordinary soil']);
    });

    test('includes the question label as a phrase and as terms', () {
      final keywords = dictationKeywords(q(label: 'Chainage from'));

      expect(keywords, contains('Chainage from'));
      expect(keywords, contains('Chainage'));
    });

    test('drops the enumeration prefix so the letter is not biased', () {
      final keywords = dictationKeywords(
        q(label: 'B. Survey and Setting Out'),
        sectionTitle: 'B. Survey and Setting Out',
      );

      expect(keywords, contains('Survey and Setting Out'));
      expect(keywords, isNot(contains('B.')));
      expect(keywords, isNot(contains('B')));
    });

    test('skips function words and form boilerplate', () {
      final keywords = dictationKeywords(
        q(label: 'Please provide details of the work that was done'),
      );

      // The whole label is still biased as a phrase; what must not happen is
      // spending separate slots on words that carry no signal.
      final terms = keywords.where((k) => !k.contains(' ')).toList();
      expect(terms, isNot(contains('Please')));
      expect(terms, isNot(contains('provide')));
      expect(terms, isNot(contains('details')));
      expect(terms, isNot(contains('that')));
      expect(terms, contains('work'));
    });

    test('skips words too short to be worth a slot', () {
      final keywords = dictationKeywords(q(label: 'Depth in m as per BOQ'));
      final terms = keywords.where((k) => !k.contains(' ')).toList();

      expect(terms, isNot(contains('m')));
      expect(terms, isNot(contains('in')));
      expect(terms, contains('Depth'));
    });

    test('pulls vocabulary from the section and the form title', () {
      final keywords = dictationKeywords(
        q(label: 'Remarks'),
        sectionTitle: 'C. Excavation',
        formTitle: 'Earthwork Inspection Report',
      );

      expect(keywords, contains('Excavation'));
      expect(keywords, contains('Earthwork'));
      expect(keywords, contains('Inspection'));
    });

    test('never repeats an entry, whatever its casing', () {
      final keywords = dictationKeywords(
        q(label: 'Excavation depth', options: ['excavation', 'EXCAVATION']),
        sectionTitle: 'Excavation',
      );

      final lowered = keywords.map((k) => k.toLowerCase()).toList();
      expect(lowered.length, lowered.toSet().length);
    });

    test('drops an option that carries no letters to say out loud', () {
      final keywords = dictationKeywords(
        q(label: 'Grade', options: ['M25', '---', '  ', '42']),
      );

      expect(keywords, contains('M25'));
      expect(keywords, isNot(contains('---')));
      expect(keywords, isNot(contains('42')));
    });

    test('strips the markup a label may carry', () {
      final keywords = dictationKeywords(
        q(label: '<b>Reinforcement</b> spacing'),
      );

      expect(keywords, contains('Reinforcement spacing'));
      expect(keywords.join(' '), isNot(contains('<b>')));
    });

    test('stays within the cap, since a longer list scores worse', () {
      final keywords = dictationKeywords(
        q(
          label: 'Pick one',
          options: [for (var i = 0; i < 500; i++) 'Option number $i'],
        ),
        maxKeywords: 100,
      );

      expect(keywords.length, 100);
    });

    test('an empty question yields an empty list rather than junk', () {
      expect(dictationKeywords(q()), isEmpty);
    });
  });
}
