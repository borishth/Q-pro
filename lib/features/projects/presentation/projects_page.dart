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
import '../../../core/widgets/status_tag.dart';
import '../models/project.dart';
import 'project_map_thumbnail.dart';
import 'project_overview_page.dart';

// ---------------- PROJECTS SCREEN ----------------

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});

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
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: projects.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.lg),
        itemBuilder: (context, index) => _ProjectCard(
          project: projects[index],
          index: index,
          onTap: () => openProject(projects[index]),
        ),
      ),
    );
  }
}

// ---------------- PROJECT CARD ----------------

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.index,
    required this.onTap,
  });

  final Project project;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pathLine = project.projectCode.isNotEmpty
        ? project.projectCode
        : project.name;

    final footerParts = [
      if (project.projectManager.isNotEmpty) project.projectManager,
      if (project.startDate.isNotEmpty) project.startDate,
      if (project.endDate.isNotEmpty) '→ ${project.endDate}',
    ];
    final footerText = footerParts.isEmpty
        ? project.status
        : footerParts.join(' · ');

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  project.projectName,
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: context.colors.text,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              StatusTag(
                label: project.status.toUpperCase(),
                type: project.isActive ? TagType.green : TagType.red,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Icon(
                Icons.location_on_outlined,
                color: context.colors.slate,
                size: 13,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  pathLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(
                    color: context.colors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ProjectMapThumbnail(
            index: index,
            heroTag: project.projectCode.isEmpty
                ? null
                : 'project-map-${project.projectCode}',
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  footerText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.mono.labelLarge!.copyWith(
                    color: context.colors.muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: context.colors.light,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.chevron_right,
                  size: 14,
                  color: context.colors.ink,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
