import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/state_views.dart';

// ---------------- CALENDAR SCREEN ----------------

/// The home screen's Calendar tab. A placeholder until the calendar itself
/// is built: same navy header as the other tabs, and a note saying what is
/// coming.
class CalendarPage extends StatelessWidget {
  const CalendarPage({super.key, this.asTab = false});

  /// Shown as a tab under the home screen's floating bar: no back button.
  final bool asTab;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.light,
      body: Column(
        children: [
          Container(
            color: context.colors.navy,
            child: Column(
              children: [
                SizedBox(height: MediaQuery.of(context).padding.top + 8),
                AppNavBar(
                  title: 'Calendar',
                  breadcrumb: 'Q-PRO · SCHEDULE',
                  showBack: !asTab,
                ),
              ],
            ),
          ),
          const Expanded(
            child: EmptyStateView(
              icon: Icons.calendar_month_outlined,
              title: 'Calendar is coming soon',
              body:
                  'Scheduled inspections and form deadlines will '
                  'show here.',
            ),
          ),
        ],
      ),
    );
  }
}
