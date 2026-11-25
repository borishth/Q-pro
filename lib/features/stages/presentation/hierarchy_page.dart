import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/widgets/skeleton.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../../projects/models/project.dart';
import '../models/hierarchy.dart';
import 'stage_folder_card.dart';
import 'stage_page.dart';

// ---------------- HIERARCHY SCREEN ----------------

/// A project's top-level stages. Each stage then recurses through
/// [StagePage], which shows that stage's own forms (if reachable) *and*
/// its sub-phases on the same screen, drilling one level at a time.
class HierarchyPage extends StatefulWidget {
  final Project project;

  const HierarchyPage({super.key, required this.project});

  @override
  State<HierarchyPage> createState() => _HierarchyPageState();
}

class _HierarchyPageState extends State<HierarchyPage> {
  bool isLoading = true;
  bool isShowingCachedData = false;
  String? errorMessage;
  List<StageNode> nodes = const [];

  @override
  void initState() {
    super.initState();
    fetchHierarchy();
  }

  Future<void> fetchHierarchy() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await infrive.getHierarchy(widget.project.name);
      if (!mounted) return;
      setState(() {
        nodes = loaded.nodes;
        isShowingCachedData = false;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }

      final cached = error is NetworkException
          ? await infrive.cachedHierarchy(widget.project.name)
          : null;
      if (!mounted) return;
      if (cached != null) {
        setState(() {
          nodes = cached.nodes;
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

  void openStage(StageNode node) {
    if (!node.isReachable && node.children.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StagePage(
          stageId: node.id,
          stageName: node.name,
          projectId: widget.project.name,
          children: node.children,
          canAccessOwnContent: node.isReachable,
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
                  title: 'Project Phases & Forms',
                  breadcrumb: widget.project.projectName.toUpperCase(),
                  trailing: ScaleButton(
                    onTap: isLoading ? null : fetchHierarchy,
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
              child: isLoading
                  ? const SkeletonList(semanticLabel: 'Loading folders')
                  : errorMessage != null
                  ? ErrorStateView(
                      message: errorMessage!,
                      onRetry: fetchHierarchy,
                    )
                  : nodes.isEmpty
                  ? const EmptyStateView(
                      icon: Icons.lock_outline_rounded,
                      title: 'You have no access to any stage yet',
                      body: 'Ask your project admin.',
                    )
                  : RefreshIndicator(
                      color: context.colors.ink,
                      backgroundColor: context.colors.card,
                      onRefresh: fetchHierarchy,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.lg,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(
                              left: AppSpacing.xs,
                              bottom: AppSpacing.sm,
                            ),
                            child: Text(
                              'SUB-PHASES (${nodes.length})',
                              style: context.text.labelLarge!.copyWith(
                                fontWeight: FontWeight.w700,
                                color: context.colors.muted,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ),
                          for (final node in nodes)
                            StageFolderCard(
                              node: node,
                              onTap: () => openStage(node),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
