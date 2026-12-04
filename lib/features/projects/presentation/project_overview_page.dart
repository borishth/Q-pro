import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/widgets/app_card.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/cache_fallback.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/floating_bottom_nav_bar.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/status_tag.dart';
import '../../stages/presentation/hierarchy_page.dart';
import '../../../core/network/session.dart';
import '../../../core/widgets/user_avatar.dart';
import '../models/project.dart';
import '../models/project_member.dart';
import '../project_forms.dart';
import '../project_forms_source.dart';
import 'form_status_ring_card.dart';
import 'project_forms_page.dart';
import 'project_map_thumbnail.dart';

// ---------------- PROJECT OVERVIEW SCREEN ----------------

/// Same purple the app uses for anything that is a form.
const _formAccent = AppColors.formAccent;

/// The landing screen for one project: who/where/what, how its forms stand,
/// and the ways into the project (forms, approvals, folder structure).
class ProjectOverviewPage extends StatefulWidget {
  final Project project;

  /// Position on the Projects list, so the map tile matches the card.
  final int index;

  const ProjectOverviewPage({super.key, required this.project, this.index = 0});

  @override
  State<ProjectOverviewPage> createState() => _ProjectOverviewPageState();
}

/// Form counts for the overview, grouped the same way as the forms list
/// tabs. "Completed" counts forms whose latest submission was approved;
/// those are part of Approval.
class ProjectFormStats {
  const ProjectFormStats({
    required this.total,
    required this.available,
    required this.inProgress,
    required this.approval,
    required this.completed,
  });

  final int total;
  final int available;
  final int inProgress;
  final int approval;
  final int completed;

  factory ProjectFormStats.of(List<ProjectFormEntry> entries) {
    int count(FormListStatus s) =>
        entries.where((e) => e.listStatus == s).length;
    return ProjectFormStats(
      total: entries.length,
      available: count(FormListStatus.available),
      inProgress: count(FormListStatus.inProgress),
      approval: count(FormListStatus.approval),
      completed: entries.where((e) => e.latest?.status == 'Approved').length,
    );
  }
}

class _ProjectOverviewPageState extends State<ProjectOverviewPage> {
  bool isLoading = true;
  String? errorMessage;
  ProjectFormStats? stats;

  /// The counts below come, at least in part, from this device's saved
  /// copy — offline, or the server couldn't be reached.
  bool isShowingCachedData = false;

  /// This project's forms, kept so the ring's time filter can recount them.
  /// Everything else on the page (nav cards, floating pill) stays all time.
  List<ProjectFormEntry> entries = const [];

  /// The people on this project, from `projects.list_members`. Null while
  /// loading.
  List<ProjectMember>? members;
  bool membersFailed = false;

  Future<void> _fetchMembers() async {
    setState(() => membersFailed = false);
    try {
      final loaded = await liveOrCached(
        () => infrive.listMembers(widget.project.name),
        () => infrive.cachedMembers(widget.project.name),
      );
      if (!mounted) return;
      setState(() => members = loaded.value);
    } catch (_) {
      if (mounted) setState(() => membersFailed = true);
    }
  }

  StatsRange range = StatsRange.all;

  /// The form-status ring is for superadmins only. False until the role is
  /// known, so other accounts never see it flash in.
  bool isSuperadmin = false;

  /// Reads the role from this device's saved copy, which the dashboard
  /// writes when it loads: no extra request, and it works offline. No saved
  /// copy keeps the ring hidden.
  Future<void> _loadRole() async {
    try {
      final me = await infrive.cachedMe();
      if (mounted) setState(() => isSuperadmin = me?.isSuperadmin == true);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _loadRole();
    fetchStats();
    _fetchMembers();
  }

  Future<void> fetchStats() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final result = await loadProjectForms(widget.project);
      if (!mounted) return;
      setState(() {
        entries = result.entries;
        isShowingCachedData = result.fromCache;
        stats = ProjectFormStats.of(result.entries);
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        errorMessage = '$e';
        isLoading = false;
      });
    }
  }

  /// Opens a screen and refreshes the counts when coming back, since
  /// starting or submitting a form there can change them.
  Future<void> _pushAndRefresh(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) fetchStats();
  }

  void _openForms([FormListStatus tab = FormListStatus.available]) =>
      _pushAndRefresh(
        ProjectFormsPage(project: widget.project, initialTab: tab),
      );

  void _openFolders() =>
      _pushAndRefresh(HierarchyPage(project: widget.project));

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final code = project.projectCode.isNotEmpty
        ? project.projectCode
        : project.name;

    final s = stats;
    return Scaffold(
      // The forms list's floating status pill, with nothing picked yet:
      // each option opens the list on that tab.
      extendBody: true,
      bottomNavigationBar: FloatingBottomNavBar(
        items: projectStatusNavItems,
        currentIndex: -1,
        showLabels: true,
        onTap: (i) => _openForms(FormListStatus.values[i]),
        counts: s == null
            ? const {}
            : {
                FormListStatus.available.index: s.available,
                FormListStatus.inProgress.index: s.inProgress,
                FormListStatus.approval.index: s.approval,
              },
        badgeColor: AppColors.navBadge,
      ),
      body: Column(
        children: [
          Container(
            color: context.colors.navy,
            child: Column(
              children: [
                SizedBox(height: MediaQuery.of(context).padding.top + 8),
                AppNavBar(
                  title: project.projectName,
                  breadcrumb: '${code.toUpperCase()} · PROJECT OVERVIEW',
                  trailing: ScaleButton(
                    onTap: isLoading ? null : fetchStats,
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
            child: RefreshIndicator(
              color: context.colors.ink,
              backgroundColor: context.colors.card,
              onRefresh: () => Future.wait([fetchStats(), _fetchMembers()]),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  // Room for the floating status pill.
                  AppSizes.floatingBarClearance +
                      MediaQuery.of(context).padding.bottom,
                ),
                children: [
                  _ProjectHeaderCard(project: project, index: widget.index),
                  // The counts still load for everyone: the Forms and
                  // Approval cards below show them.
                  if (isSuperadmin) ...[
                    const _SectionLabel('OVERVIEW'),
                    if (errorMessage != null)
                      _StatsError(onRetry: fetchStats)
                    else
                      _buildStats(),
                  ],
                  const _SectionLabel('MEMBERS'),
                  _MembersCard(
                    members: members,
                    failed: membersFailed,
                    onRetry: _fetchMembers,
                  ),
                  const _SectionLabel('PROJECT'),
                  _NavCard(
                    icon: Icons.description_outlined,
                    color: _formAccent,
                    title: 'Forms',
                    subtitle: stats == null
                        ? 'Every form across all folders'
                        : '${stats!.total} ${stats!.total == 1 ? 'form' : 'forms'} across all folders',
                    onTap: _openForms,
                  ),
                  _NavCard(
                    icon: Icons.fact_check_outlined,
                    color: AppColors.yellow,
                    title: 'Approval',
                    subtitle: stats == null
                        ? 'Sent for approval, approved, rejected or redo'
                        : stats!.approval == 1
                        ? '1 form sent for approval or decided'
                        : '${stats!.approval} forms sent for approval or decided',
                    onTap: () => _openForms(FormListStatus.approval),
                  ),
                  _NavCard(
                    icon: Icons.account_tree_outlined,
                    color: context.colors.navy3,
                    title: 'Folder Structure',
                    subtitle: 'Browse phases and sub-phases',
                    onTap: _openFolders,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The animated form-status ring (same card as the home screen's
  /// Analytics). The ring opens every form; each legend row opens its tab.
  Widget _buildStats() {
    final s = stats;
    if (s == null) {
      return Container(
        height: 220,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.colors.card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: context.colors.border),
        ),
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: context.colors.orange,
          ),
        ),
      );
    }
    return FormStatusRingCard(
      stats: range == StatsRange.all
          ? s
          : ProjectFormStats.of(entriesIn(entries, range, DateTime.now())),
      range: range,
      onRangeChanged: (r) => setState(() => range = r),
      onOpen: (tab) => _openForms(tab ?? FormListStatus.available),
    );
  }
}

// ---------------- HEADER ----------------

/// The project card from the Projects list, grown into a header: map tile,
/// name + status, code, location, description, then the manager and dates
/// in the same mono footer.
class _ProjectHeaderCard extends StatelessWidget {
  const _ProjectHeaderCard({required this.project, required this.index});

  final Project project;
  final int index;

  @override
  Widget build(BuildContext context) {
    final code = project.projectCode.isNotEmpty
        ? project.projectCode
        : project.name;
    final footerParts = [
      if (project.projectManager.isNotEmpty) project.projectManager,
      if (project.startDate.isNotEmpty) project.startDate,
      if (project.endDate.isNotEmpty) '→ ${project.endDate}',
    ];

    return Container(
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.colors.border),
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProjectMapThumbnail(
            index: index,
            height: 110,
            heroTag: project.projectCode.isEmpty
                ? null
                : 'project-map-${project.projectCode}',
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  project.projectName,
                  style: context.text.titleMedium!.copyWith(
                    fontWeight: FontWeight.w700,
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
          const SizedBox(height: AppSpacing.xs),
          Text(
            code,
            style: context.mono.labelLarge!.copyWith(
              fontWeight: FontWeight.w600,
              color: context.colors.slate,
              letterSpacing: 0.5,
            ),
          ),
          if (project.location != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.location_on_outlined,
                    color: context.colors.slate,
                    size: 14,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    project.location!,
                    style: context.text.bodySmall!.copyWith(
                      fontWeight: FontWeight.w600,
                      color: context.colors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (project.description != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              project.description!,
              style: context.text.bodyMedium!.copyWith(
                height: 1.55,
                color: context.colors.muted,
              ),
            ),
          ],
          if (footerParts.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Divider(height: 1, color: context.colors.border),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Icon(
                  Icons.person_outline_rounded,
                  size: 14,
                  color: context.colors.slate,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    footerParts.join(' · '),
                    style: context.mono.labelLarge!.copyWith(
                      color: context.colors.muted,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------- STATS ----------------

class _StatsError extends StatelessWidget {
  const _StatsError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.colors.border),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.red,
            size: 20,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              "Form counts didn't load.",
              style: context.text.bodyMedium!.copyWith(
                color: context.colors.muted,
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

// ---------------- NAVIGATION ----------------

/// Same shape as the folder cards on the stage screens.
class _NavCard extends StatelessWidget {
  const _NavCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.text.bodyLarge!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: context.colors.text,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    subtitle,
                    style: context.text.labelLarge!.copyWith(
                      fontWeight: FontWeight.w600,
                      color: context.colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: context.colors.slate,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.xs,
        top: AppSpacing.xl,
        bottom: AppSpacing.sm,
      ),
      child: Text(
        text,
        style: context.text.labelLarge!.copyWith(
          fontWeight: FontWeight.w700,
          color: context.colors.muted,
          letterSpacing: 1.0,
        ),
      ),
    );
  }
}

// ---------------- MEMBERS ----------------

/// Who is on the project: a count, then each person with their initials,
/// name and sign-in ID. People who have left are listed last, marked as
/// such. Shows the first [_collapsedCount] with a "Show all" to expand.
class _MembersCard extends StatefulWidget {
  const _MembersCard({
    required this.members,
    required this.failed,
    required this.onRetry,
  });

  final List<ProjectMember>? members;
  final bool failed;
  final VoidCallback onRetry;

  @override
  State<_MembersCard> createState() => _MembersCardState();
}

class _MembersCardState extends State<_MembersCard> {
  static const _collapsedCount = 5;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final members = widget.members;
    final colors = context.colors;

    Widget body;
    if (members == null && widget.failed) {
      body = Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.red,
            size: 20,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              "Members didn't load.",
              style: context.text.bodyMedium!.copyWith(color: colors.muted),
            ),
          ),
          TextButton(onPressed: widget.onRetry, child: const Text('Try again')),
        ],
      );
    } else if (members == null) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: colors.ink),
          ),
        ),
      );
    } else if (members.isEmpty) {
      body = Text(
        'No members yet.',
        style: context.text.bodyMedium!.copyWith(color: colors.muted),
      );
    } else {
      final sorted = [
        ...members.where((m) => m.isActive),
        ...members.where((m) => !m.isActive),
      ];
      final active = members.where((m) => m.isActive).length;
      final shown = _expanded ? sorted : sorted.take(_collapsedCount).toList();
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${members.length}',
                style: context.text.headlineSmall!.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.ink,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  members.length == 1 ? 'member' : 'members',
                  style: context.text.bodyMedium!.copyWith(color: colors.muted),
                ),
              ),
              const Spacer(),
              Text(
                '$active active',
                style: context.mono.labelLarge!.copyWith(color: colors.muted),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          for (final m in shown) _MemberRow(member: m),
          if (sorted.length > _collapsedCount)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(
                  _expanded ? 'Show less' : 'Show all ${sorted.length}',
                ),
              ),
            ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colors.border),
      ),
      child: body,
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({required this.member});

  final ProjectMember member;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final name = member.fullName.isNotEmpty ? member.fullName : member.user;
    final initials = name
        .split(RegExp(r'[\s@._-]+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Opacity(
        opacity: member.isActive ? 1 : 0.55,
        child: Row(
          children: [
            UserAvatar(radius: 18, initials: initials),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  if (member.fullName.isNotEmpty)
                    Text(
                      member.user,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall!.copyWith(
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
            ),
            if (!member.isActive)
              Text(
                'LEFT',
                style: context.mono.labelLarge!.copyWith(
                  color: colors.muted,
                  letterSpacing: 1,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
