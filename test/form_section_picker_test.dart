import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/forms/presentation/form_section_picker.dart';

const sections = [
  SectionOption(
    id: 'Q001',
    title: 'A. DETAILS OF WORKS',
    answered: 6,
    total: 6,
    requiredOpen: 0,
    skipped: 0,
  ),
  SectionOption(
    id: 'Q008',
    title: 'B. Survey and Setting Out',
    answered: 2,
    total: 13,
    requiredOpen: 4,
    skipped: 0,
  ),
  SectionOption(
    id: 'Q022',
    title: 'C. Excavation',
    answered: 0,
    total: 3,
    requiredOpen: 0,
    skipped: 0,
  ),
];

Widget host(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(
    appBar: AppBar(actions: [child]),
    body: const SizedBox.shrink(),
  ),
);

void main() {
  group('splitGroupTitle', () {
    test('reads the letter typed into the heading', () {
      expect(splitGroupTitle('A. DETAILS OF WORKS'), ('A', 'DETAILS OF WORKS'));
      expect(splitGroupTitle('B. Survey and Setting Out'), (
        'B',
        'Survey and Setting Out',
      ));
      expect(splitGroupTitle('c) excavation'), ('C', 'excavation'));
    });

    test('a heading without a letter keeps its whole text', () {
      expect(splitGroupTitle('General'), (null, 'General'));
      expect(splitGroupTitle('Site is clear'), (null, 'Site is clear'));
    });
  });

  group('FormSectionPicker', () {
    testWidgets('the button names the section on show', (tester) async {
      await tester.pumpWidget(
        host(
          FormSectionPicker(
            sections: sections,
            selectedId: 'Q008',
            onSelected: (_) {},
          ),
        ),
      );
      expect(find.text('Section B'), findsOneWidget);
    });

    testWidgets('falls back to the first section when none is picked', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          FormSectionPicker(
            sections: sections,
            selectedId: null,
            onSelected: (_) {},
          ),
        ),
      );
      expect(find.text('Section A'), findsOneWidget);
    });

    testWidgets('the menu lists only the sections, with their progress', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          FormSectionPicker(
            sections: sections,
            selectedId: 'Q001',
            onSelected: (_) {},
          ),
        ),
      );
      await tester.tap(find.text('Section A'));
      await tester.pumpAndSettle();

      expect(find.text('DETAILS OF WORKS'), findsOneWidget);
      expect(find.text('Survey and Setting Out'), findsOneWidget);
      expect(find.text('Excavation'), findsOneWidget);
      expect(find.byType(PopupMenuItem<String>), findsNWidgets(3));
      expect(find.text('2 of 13 · 4 required left'), findsOneWidget);
      expect(find.text('0 of 3 answered'), findsOneWidget);
    });

    testWidgets('choosing a section reports its id', (tester) async {
      String? picked;
      await tester.pumpWidget(
        host(
          FormSectionPicker(
            sections: sections,
            selectedId: 'Q001',
            onSelected: (id) => picked = id,
          ),
        ),
      );
      await tester.tap(find.text('Section A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Excavation'));
      await tester.pumpAndSettle();
      expect(picked, 'Q022');
    });
  });

  testWidgets('the section header says which section is on show', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: FormSectionHeader(
            title: 'B. Survey and Setting Out',
            position: 2,
            count: 3,
          ),
        ),
      ),
    );
    expect(find.text('SECTION 2 OF 3'), findsOneWidget);
    expect(find.text('B. Survey and Setting Out'), findsOneWidget);
  });

  group('SectionNavButtons', () {
    Widget nav({
      String? prev,
      String? next,
      VoidCallback? onPrev,
      VoidCallback? onNext,
    }) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SectionNavButtons(
          previousTitle: prev,
          nextTitle: next,
          onPrevious: onPrev ?? () {},
          onNext: onNext ?? () {},
        ),
      ),
    );

    testWidgets('names the sections either side', (tester) async {
      await tester.pumpWidget(
        nav(prev: 'A. DETAILS OF WORKS', next: 'C. Excavation'),
      );
      expect(find.text('Previous · A'), findsOneWidget);
      expect(find.text('DETAILS OF WORKS'), findsOneWidget);
      expect(find.text('Next · C'), findsOneWidget);
      expect(find.text('Excavation'), findsOneWidget);
    });

    testWidgets('the first section has no Previous, the last no Next', (
      tester,
    ) async {
      await tester.pumpWidget(nav(next: 'B. Survey and Setting Out'));
      expect(find.textContaining('Previous'), findsNothing);
      expect(find.text('Next · B'), findsOneWidget);

      await tester.pumpWidget(nav(prev: 'B. Survey and Setting Out'));
      expect(find.textContaining('Next'), findsNothing);
      expect(find.text('Previous · B'), findsOneWidget);
    });

    testWidgets('tapping each side calls its callback', (tester) async {
      var prev = 0, next = 0;
      await tester.pumpWidget(
        nav(
          prev: 'A. One',
          next: 'C. Three',
          onPrev: () => prev++,
          onNext: () => next++,
        ),
      );
      await tester.tap(find.text('Previous · A'));
      await tester.tap(find.text('Next · C'));
      expect((prev, next), (1, 1));
    });
  });
}
