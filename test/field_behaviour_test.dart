import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/features/forms/models/field_behaviour.dart';

void main() {
  group('FieldBehaviour.parse', () {
    test('null/empty rule yields all defaults', () {
      final b = FieldBehaviour.parse(null);
      expect(b.readOnly, isFalse);
      expect(b.hidden, isFalse);
      expect(b.dependsOn, isEmpty);
      expect(b.link, isEmpty);
      expect(b.validationRule, isEmpty);
    });

    test('readonly token', () {
      expect(FieldBehaviour.parse('readonly').readOnly, isTrue);
    });

    test('hidden token', () {
      expect(FieldBehaviour.parse('hidden').hidden, isTrue);
    });

    test('depends_on token captures the expression', () {
      final b = FieldBehaviour.parse('depends_on:STATUS=done');
      expect(b.dependsOn, 'STATUS=done');
    });

    test('link token captures the target form id', () {
      final b = FieldBehaviour.parse('link:FORM-42');
      expect(b.link, 'FORM-42');
    });

    test('unrecognised tokens are preserved in validationRule, known ones stripped out', () {
      final b = FieldBehaviour.parse('min:0;readonly;max:100;hidden');
      expect(b.readOnly, isTrue);
      expect(b.hidden, isTrue);
      expect(b.validationRule, 'min:0;max:100');
    });

    test('tokens separated by newlines are parsed the same as semicolons', () {
      final b = FieldBehaviour.parse('readonly\nhidden');
      expect(b.readOnly, isTrue);
      expect(b.hidden, isTrue);
    });

    test('multiple tokens combine correctly', () {
      final b = FieldBehaviour.parse('depends_on:A=1;link:FORM-1;readonly');
      expect(b.dependsOn, 'A=1');
      expect(b.link, 'FORM-1');
      expect(b.readOnly, isTrue);
      expect(b.hidden, isFalse);
    });
  });

  group('dependsMet', () {
    test('bare code means "has been answered"', () {
      expect(dependsMet('NOTES', {'NOTES': 'something'}), isTrue);
      expect(dependsMet('NOTES', {'NOTES': ''}), isFalse);
      expect(dependsMet('NOTES', {}), isFalse);
    });

    test('equality match is case-insensitive', () {
      expect(dependsMet('STATUS=Done', {'STATUS': 'done'}), isTrue);
      expect(dependsMet('STATUS=Done', {'STATUS': 'DONE'}), isTrue);
      expect(dependsMet('STATUS=Done', {'STATUS': 'pending'}), isFalse);
    });

    test('inequality match', () {
      expect(dependsMet('STATUS!=done', {'STATUS': 'pending'}), isTrue);
      expect(dependsMet('STATUS!=done', {'STATUS': 'done'}), isFalse);
    });

    test('yes_no (bool) answers compare as yes/no', () {
      expect(dependsMet('APPROVED=yes', {'APPROVED': true}), isTrue);
      expect(dependsMet('APPROVED=no', {'APPROVED': false}), isTrue);
      expect(dependsMet('APPROVED=yes', {'APPROVED': false}), isFalse);
    });

    test('list answers match via contains for equality', () {
      expect(
        dependsMet('TAGS=urgent', {
          'TAGS': ['urgent', 'site-a'],
        }),
        isTrue,
      );
      expect(
        dependsMet('TAGS=urgent', {
          'TAGS': ['site-a'],
        }),
        isFalse,
      );
    });

    test('an empty list answer counts as blank for the bare-code form', () {
      expect(dependsMet('TAGS', {'TAGS': <String>[]}), isFalse);
    });

    test('multiple & conditions all require to hold', () {
      final answers = {'A': 'yes', 'B': 'no'};
      expect(dependsMet('A=yes&B=no', answers), isTrue);
      expect(dependsMet('A=yes&B=yes', answers), isFalse);
    });

    test('unanswered question used in a comparison does not match', () {
      expect(dependsMet('STATUS=done', {}), isFalse);
    });
  });

  group('depends_on with allowed values (backend format)', () {
    const rule = 'depends_on:Q010~Compliance,Non-Compliance,Not Applicable';

    test('parseDependsOn reads the code and every allowed value', () {
      final d = parseDependsOn(rule)!;
      expect(d.questionCode, 'Q010');
      expect(d.allowedValues, [
        'Compliance',
        'Non-Compliance',
        'Not Applicable',
      ]);
    });

    test('parseDependsOn reads the single-value form', () {
      final d = parseDependsOn('depends_on:Q010=Yes')!;
      expect(d.questionCode, 'Q010');
      expect(d.allowedValues, ['Yes']);
    });

    test('parseDependsOn finds the token among other rule tokens', () {
      expect(parseDependsOn('readonly;$rule')!.questionCode, 'Q010');
    });

    test('parseDependsOn returns null when there is nothing to nest under', () {
      expect(parseDependsOn(''), isNull);
      expect(parseDependsOn(null), isNull);
      expect(parseDependsOn('min:3'), isNull);
      expect(parseDependsOn('depends_on:Q010'), isNull);
      expect(parseDependsOn('depends_on:Q010!=x'), isNull);
    });

    test('shows only when the answer is one of the values', () {
      final expr = FieldBehaviour.parse(rule).dependsOn;
      expect(dependsMet(expr, {'Q010': 'Compliance'}), isTrue);
      expect(dependsMet(expr, {'Q010': 'Not Applicable'}), isTrue);
      expect(dependsMet(expr, {'Q010': 'Something else'}), isFalse);
      expect(dependsMet(expr, {'Q010': ''}), isFalse);
      expect(dependsMet(expr, {}), isFalse);
    });

    test('matches case-insensitively and ignores stray spaces', () {
      expect(
        dependsMet('Q010~ Compliance , Other', {'Q010': 'compliance '}),
        isTrue,
      );
    });

    test('a multi-select answer shows when any choice is allowed', () {
      expect(
        dependsMet('Q010~B,C', {
          'Q010': ['A', 'C'],
        }),
        isTrue,
      );
      expect(
        dependsMet('Q010~B,C', {
          'Q010': ['A'],
        }),
        isFalse,
      );
    });

    test('the older = and != forms behave as before', () {
      expect(dependsMet('Q010=Yes', {'Q010': 'yes'}), isTrue);
      expect(dependsMet('Q010!=Yes', {'Q010': 'yes'}), isFalse);
    });
  });
}
