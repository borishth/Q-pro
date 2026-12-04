import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/core/widgets/app_card.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../projects/presentation/projects_page.dart';

// ---------------- SERVICES SCREEN ----------------

/// One entry on the Services screen. A new service (an AI assistant, say)
/// is one more of these in [ServicesPage.services]; nothing else changes.
class ServiceItem {
  const ServiceItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.open,
  });

  final String title;
  final String subtitle;
  final IconData icon;

  /// The screen the service opens, pushed with a back button.
  final Widget Function() open;
}

/// The home screen's Services tab: the list of services the app offers.
/// For now only Dashboard, which opens the projects list (and from there
/// each project's folders and forms).
class ServicesPage extends StatelessWidget {
  const ServicesPage({super.key, this.asTab = false});

  /// Shown as a tab under the home screen's floating bar: no back button,
  /// and room at the bottom for the bar.
  final bool asTab;

  static final services = <ServiceItem>[
    ServiceItem(
      title: 'Dashboard',
      subtitle: 'Your projects, their folders and forms',
      icon: Icons.space_dashboard_outlined,
      open: () => const ProjectsPage(),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Container(
            color: context.colors.navy,
            child: Column(
              children: [
                SizedBox(height: MediaQuery.of(context).padding.top + 8),
                AppNavBar(
                  title: 'Services',
                  breadcrumb:
                      'Q-PRO · ${services.length} '
                      '${services.length == 1 ? 'SERVICE' : 'SERVICES'}',
                  showBack: !asTab,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                asTab
                    ? AppSizes.floatingBarClearance +
                          MediaQuery.of(context).padding.bottom
                    : AppSpacing.lg,
              ),
              itemCount: services.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
              itemBuilder: (context, i) => _ServiceCard(
                service: services[i],
                onTap: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => services[i].open())),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One service as a card: navy icon disc, title and a short line on what
/// it holds, and a chevron.
class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.service, required this.onTap});

  final ServiceItem service;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      radius: 10,
      shadow: [
        BoxShadow(
          color: context.colors.heading.withValues(alpha: 0.05),
          blurRadius: 3,
          offset: const Offset(0, 2),
        ),
      ],
      padding: const EdgeInsets.all(AppSpacing.lg),
      semanticLabel: '${service.title}, ${service.subtitle}',
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: context.colors.navy,
              shape: BoxShape.circle,
            ),
            child: Icon(service.icon, color: AppColors.white, size: 24),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  service.title,
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.colors.heading,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  service.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(
                    color: context.colors.muted,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: context.colors.muted),
        ],
      ),
    );
  }
}
