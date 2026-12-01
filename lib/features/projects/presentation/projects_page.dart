import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/widgets/skeleton.dart';
import 'package:q_pro/core/widgets/app_card.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../models/project.dart';
import 'project_overview_page.dart';

// ---------------- PROJECTS SCREEN ----------------

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key, this.asTab = false});

  /// Shown as the home screen's Services tab, under its floating bar: no
  /// back button, and the list leaves room at the bottom for the bar.
  final bool asTab;

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  bool isLoading = true;
  bool isShowingCachedData = false;
  String? errorMessage;
  List<Project> projects = [];

  @override
  void initState() {
    super.initState();
    fetchProjects();
  }

  Future<void> fetchProjects() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await infrive.listProjects();
      if (!mounted) return;
      setState(() {
        projects = loaded;
        isShowingCachedData = false;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }

      // Offline: show the last list we got rather than an error.
      final cached = error is NetworkException
          ? await infrive.cachedProjects()
          : null;
      if (!mounted) return;
      if (cached != null) {
        setState(() {
          projects = cached;
          isShowingCachedData = true;
          isLoading = false;
        });
        return;
      }

      setState(() {
        errorMessage = describeError(error);
        isLoading = false;
      });
    }
  }

  void openProject(Project project) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProjectOverviewPage(
          project: project,
          index: projects.indexOf(project),
        ),
      ),
    );
  }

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
                  title: 'Projects',
                  showBack: !widget.asTab,
                  breadcrumb: 'Q-PRO · ${projects.length} PROJECTS',
                  trailing: ScaleButton(
                    onTap: isLoading ? null : fetchProjects,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.white.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.refresh_rounded,
                        color: AppColors.white,
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (isShowingCachedData) cachedDataBanner(context),
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.medium,
              switchInCurve: AppMotion.curve,
              switchOutCurve: AppMotion.curve,
              child: KeyedSubtree(
                key: ValueKey(isLoading),
                child: _buildProjectsBody(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProjectsBody() {
    if (isLoading) {
      return const SkeletonList(semanticLabel: 'Loading projects');
    }

    if (errorMessage != null) {
      return ErrorStateView(message: errorMessage!, onRetry: fetchProjects);
    }

    if (projects.isEmpty) {
      return EmptyStateView(
        icon: Icons.folder_open_outlined,
        title: 'No projects found',
        body: 'Projects you have been given access to will appear here.',
        onRetry: fetchProjects,
      );
    }

    return RefreshIndicator(
      color: context.colors.ink,
      backgroundColor: context.colors.card,
      onRefresh: fetchProjects,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          widget.asTab
              ? AppSizes.floatingBarClearance +
                    MediaQuery.of(context).padding.bottom
              : AppSpacing.lg,
        ),
        itemCount: projects.length,
        separatorBuilder: (_, _) => const SizedBox(height: 22),
        itemBuilder: (context, index) => _ProjectCard(
          project: projects[index],
          onTap: () => openProject(projects[index]),
        ),
      ),
    );
  }
}

// ---------------- PROJECT CARD ----------------

/// One project as a plain white card: name, then code and site, then the
/// status as a dot and a word (green while active, red once it isn't). Everything else lives on
/// the project's overview.
class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.onTap});

  final Project project;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final code = project.projectCode.isNotEmpty
        ? project.projectCode
        : project.name;
    final details = [code, ?project.location].join('  ·  ');
    final tone = project.isActive ? AppColors.green : AppColors.red;

    return AppCard(
      onTap: onTap,
      // A flatter card than the default: tighter corners, a light shadow.
      radius: 10,
      shadow: [
        BoxShadow(
          color: context.colors.heading.withValues(alpha: 0.05),
          blurRadius: 3,
          offset: const Offset(0, 2),
        ),
      ],
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md + 2,
        AppSpacing.md,
        AppSpacing.md + 2,
      ),
      semanticLabel: '${project.projectName}, ${project.status}, $details',
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  project.projectName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.colors.heading,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.mono.labelLarge!.copyWith(
                    color: context.colors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: tone,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs + 2),
                    Text(
                      project.status,
                      style: context.text.labelLarge!.copyWith(
                        color: tone,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Icon(
            Icons.chevron_right_rounded,
            size: 22,
            color: context.colors.slate,
          ),
        ],
      ),
    );
  }
}
