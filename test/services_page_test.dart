import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/services/presentation/services_page.dart';

void main() {
  testWidgets(
    'Services lists the Dashboard service, with no back button as a tab',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const ServicesPage(asTab: true),
        ),
      );

      expect(find.text('Services'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(
        find.text('Your projects, their folders and forms'),
        findsOneWidget,
      );
      expect(ServicesPage.services, hasLength(1));
      expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
    },
  );
}
