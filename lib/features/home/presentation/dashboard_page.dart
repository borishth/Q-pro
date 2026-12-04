import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/widgets/app_card.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'package:geolocator/geolocator.dart';

import '../../../core/network/session.dart';
import '../../../core/services/place_service.dart';
import '../../../core/network/cache_fallback.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/sync/prefetch_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/silk_theme.dart';
import '../../../core/widgets/floating_bottom_nav_bar.dart';
import '../../../core/widgets/scale_button.dart';
import '../../auth/models/me.dart';
import '../../calendar/presentation/calendar_page.dart';
import '../../chat/presentation/chatboard_page.dart';
import '../../drafts/presentation/drafts_page.dart';
import '../../inbox/presentation/inbox_page.dart';
import '../../notifications/notification_center.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../profile/presentation/profile_drawer.dart';
import '../../projects/presentation/projects_page.dart';
import '../../services/presentation/services_page.dart';
import 'home_project_analytics.dart';

// ---------------- DASHBOARD SCREEN ----------------

class DashboardPage extends StatefulWidget {
  final String username;

  const DashboardPage({super.key, required this.username});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with WidgetsBindingObserver {
  Me? me;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late Timer _timer;
  final ScrollController _scrollController = ScrollController();
  DateTime _now = DateTime.now();
  bool _showStickyHeader = false;

  @override
  void initState() {
    super.initState();
    loadMe();
    // Signed in from here on: keep the forms this user can fill downloaded
    // for offline use, refreshing whenever the phone comes back online.
    PrefetchService.instance.start();
    PlaceService.instance.refresh();
    WidgetsBinding.instance.addObserver(this);
    NotificationCenter.instance.startPolling();
    _scrollController.addListener(_onScroll);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NotificationCenter.instance.stopPolling();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _timer.cancel();
    super.dispose();
  }

  /// A backgrounded app's timers don't fire, so the badge would be stale
  /// the moment the user comes back. Re-check on resume, and don't keep a
  /// timer alive while nobody can see the result.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      NotificationCenter.instance.startPolling();
      // Back from settings (location just turned on) or after a while away.
      PlaceService.instance.refresh();
    } else if (state == AppLifecycleState.paused) {
      NotificationCenter.instance.stopPolling();
    }
  }

  void _onScroll() {
    final show = _scrollController.offset > 140;
    if (show != _showStickyHeader) {
      setState(() => _showStickyHeader = show);
    }
  }

  /// Loads the signed-in user's name and role. A failure keeps whatever is
  /// showing (the name from sign-in); the Projects screen reports real
  /// auth problems.
  Future<void> loadMe() async {
    try {
      final loaded = await liveOrCached(infrive.me, infrive.cachedMe);
      if (!mounted) return;
      setState(() => me = loaded.value);
    } catch (_) {}
  }

  final HomeAnalyticsController _analytics = HomeAnalyticsController();

  /// Fresher data is on the phone: a download finished, or a draft synced.
  final Listenable _analyticsReload = Listenable.merge([
    PrefetchService.instance.completedRuns,
    OutboxSync.instance.lastSynced,
  ]);

  Future<void> openNotifications() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const NotificationsPage()));
    NotificationCenter.instance.refresh();
  }

  /// Anything that can change the count — approving from the Inbox,
  /// submitting a form — lands back here, so re-check on return instead of
  /// waiting out the poll interval.
  Future<void> _pushAndRefresh(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    NotificationCenter.instance.refresh();
  }

  void openProfile() => _scaffoldKey.currentState?.openDrawer();

  void _comingSoon(String feature) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$feature screen is coming next.')));
  }

  String get _displayName =>
      me?.fullName.isNotEmpty == true ? me!.fullName : widget.username;

  String get _formattedTime => DateFormat('h:mm a').format(_now);
  String get _formattedFullDate => DateFormat('EEEE, d MMMM yyyy').format(_now);

  /// The floating bar's tabs, in bar order. Each is a whole screen shown
  /// in place under the bar; anything opened from one is pushed over this
  /// route, so the bar is only ever on these five.
  static const _homeTab = 0;
  static const _servicesTab = 1;
  static const _chatboardTab = 2;
  static const _draftsTab = 3;

  int _tab = _homeTab;

  /// Tabs opened at least once. A tab is built on its first visit and then
  /// kept (with its scroll position and loaded data), so opening the app
  /// doesn't fetch the project list before anyone asks for it.
  final Set<int> _visitedTabs = {_homeTab};

  void _selectTab(int index) {
    if (index == _tab) return;
    setState(() {
      _tab = index;
      _visitedTabs.add(index);
    });
    // Back on home: something done on another tab (submitting from a
    // project, say) may have changed the bell count.
    if (index == _homeTab) NotificationCenter.instance.refresh();
  }

  @override
  Widget build(BuildContext context) {
    // System Back on another tab returns to Home rather than leaving the app.
    return PopScope(
      canPop: _tab == _homeTab,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectTab(_homeTab);
      },
      child: Scaffold(
        key: _scaffoldKey,
        extendBody: true,
        // Profile menu: Material's drawer (slide, scrim, drag and back are
        // all handled by the Scaffold). Opened by the ☰ or a swipe from the
        // left edge — on the Home tab only, where the ☰ is.
        drawer: ProfileDrawer(me: me, username: widget.username),
        drawerScrimColor: SilkColors.navy.withValues(alpha: 0.42),
        drawerEdgeDragWidth: 28,
        drawerEnableOpenDragGesture: _tab == _homeTab,
        body: IndexedStack(
          index: _tab,
          children: [
            _buildHomeTab(context),
            _lazyTab(_servicesTab, () => const ServicesPage(asTab: true)),
            _lazyTab(_chatboardTab, () => const ChatboardPage()),
            _lazyTab(_draftsTab, () => const DraftsPage(asTab: true)),
          ],
        ),
        bottomNavigationBar: FloatingBottomNavBar(
          currentIndex: _tab,
          onTap: _selectTab,
          badges: {_draftsTab: OutboxSync.instance.pendingCount},
          silk: true,
        ),
      ),
    );
  }

  /// [build]s the tab at [index] once it has been visited; an empty box
  /// before that.
  Widget _lazyTab(int index, Widget Function() build) =>
      _visitedTabs.contains(index) ? build() : const SizedBox.shrink();

  /// The Home tab, in the login screen's Silk Ribbon look: the same
  /// gradient and ribbons behind everything (fixed, so content scrolls over
  /// them), navy Montserrat type and frosted white surfaces.
  Widget _buildHomeTab(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Dark status-bar icons on the light page.
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: SilkBackground(size: MediaQuery.sizeOf(context)),
          ),
          RefreshIndicator(
            onRefresh: () => Future.wait([
              loadMe(),
              PlaceService.instance.refresh(force: true),
              _analytics.reload(),
            ]),
            color: SilkColors.navy,
            backgroundColor: AppColors.white,
            child: SingleChildScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeroHeader(context),
                  _buildQuickActionGrid(context),
                  SizedBox(
                    height:
                        AppSizes.floatingBarClearance +
                        MediaQuery.of(context).padding.bottom,
                  ),
                ],
              ),
            ),
          ),
          _buildStickyMiniHeader(context),
        ],
      ),
    );
  }

  Widget _buildStickyMiniHeader(BuildContext context) {
    final hour = _now.hour;
    final String greeting;
    if (hour < 12) {
      greeting = 'GOOD MORNING,';
    } else if (hour < 17) {
      greeting = 'GOOD AFTERNOON,';
    } else {
      greeting = 'GOOD EVENING,';
    }

    const radius = BorderRadius.vertical(bottom: Radius.circular(AppRadius.xl));

    return AnimatedPositioned(
      duration: AppMotion.slow,
      curve: AppMotion.curve,
      top: _showStickyHeader ? 0 : -140,
      left: 0,
      right: 0,
      child: AnimatedOpacity(
        duration: AppMotion.medium,
        opacity: _showStickyHeader ? 1.0 : 0.0,
        // Frosted glass over the silk: the page blurs through it, the same
        // translucent white and hairline as the login inputs.
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: SilkColors.surfaceShadow,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.white.withValues(alpha: 0.78),
                  borderRadius: radius,
                  border: Border.all(color: SilkColors.hairline),
                ),
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  MediaQuery.of(context).padding.top + 10,
                  AppSpacing.xl,
                  AppSpacing.lg,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        greeting,
                        style: silkText(
                          11,
                          FontWeight.w700,
                          SilkColors.muted,
                        ).copyWith(letterSpacing: 1.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: silkText(18, FontWeight.w700, SilkColors.navy),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The top of the Home tab, laid straight on the silk background as the
  /// login form is: menu and bell, the navy accent-bar greeting, the live
  /// time / place card, then analytics.
  Widget _buildHeroHeader(BuildContext context) {
    final paddingTop = MediaQuery.of(context).padding.top;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        paddingTop + 20,
        AppSpacing.lg,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Semantics(
                button: true,
                label: 'Open menu',
                excludeSemantics: true,
                child: ScaleButton(
                  onTap: openProfile,
                  child: const _ProfileMenuButton(),
                ),
              ),
              ScaleButton(
                onTap: openNotifications,
                child: _buildNotificationBell(),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          // The login heading: a navy accent bar beside the two lines.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 4,
                  decoration: BoxDecoration(
                    color: SilkColors.navy,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Welcome back,',
                        style: silkText(15, FontWeight.w500, SilkColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: silkText(
                          27,
                          FontWeight.w700,
                          SilkColors.navy,
                        ).copyWith(height: 1.2),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          _buildLiveInfoCard(),
          // Superadmins only. Hidden while `me` is still loading, so other
          // accounts never see it flash in; when it isn't built it fetches
          // nothing, and the pull-to-refresh reload does nothing.
          if (me?.isSuperadmin == true)
            HomeProjectAnalytics(
              padding: const EdgeInsets.only(top: AppSpacing.xl),
              controller: _analytics,
              reloadWhen: _analyticsReload,
            ),
        ],
      ),
    );
  }

  /// Time, date and place on one frosted card, with the moving line
  /// underneath.
  Widget _buildLiveInfoCard() {
    final muted = silkText(13, FontWeight.w500, SilkColors.muted);
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg + 2,
        AppSpacing.lg,
        AppSpacing.lg + 2,
        AppSpacing.md,
      ),
      decoration: silkSurface(radius: AppRadius.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Semantics(
                  label: 'Time $_formattedTime, $_formattedFullDate',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _formattedTime,
                        style: silkText(26, FontWeight.w700, SilkColors.navy),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formattedFullDate,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              _buildPlace(muted),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const Divider(height: 1, thickness: 1, color: SilkColors.hairline),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 16,
            child: ClipRect(
              child: ValueListenableBuilder<PlaceState>(
                valueListenable: PlaceService.instance.state,
                builder: (context, place, _) => _MarqueeText(
                  text:
                      'Today: ${place.label != null ? '${place.label} • ' : ''}'
                      '$_formattedFullDate • $_formattedTime',
                  style: silkText(12, FontWeight.w500, SilkColors.muted),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Where the phone is, named by the phone itself (see [PlaceService]):
  /// the town in bold, the state under it. When there is no place, says
  /// what's in the way; tapping opens the right settings and tries again.
  Widget _buildPlace(TextStyle muted) {
    return ValueListenableBuilder<PlaceState>(
      valueListenable: PlaceService.instance.state,
      builder: (context, state, _) {
        final problem = state.problem;
        final canFix = !state.hasPlace && problem != null && !state.loading;
        final String main;
        final String? sub;
        final IconData icon;
        if (state.hasPlace) {
          main = state.city ?? state.region!;
          sub = state.city != null ? state.region : null;
          icon = Icons.place_outlined;
        } else if (state.loading) {
          // Still reading the location: show nothing rather than a
          // "Locating…" placeholder; the place appears once it's known.
          return const SizedBox.shrink();
        } else {
          main = (problem ?? PlaceProblem.unavailable).label;
          sub = null;
          icon = Icons.location_off_outlined;
        }

        return Semantics(
          button: canFix,
          label: state.hasPlace ? 'You are in ${state.label}' : main,
          excludeSemantics: true,
          child: GestureDetector(
            onTap: canFix ? () => _fixPlace(problem) : null,
            behavior: HitTestBehavior.opaque,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 18,
                        color: canFix ? AppColors.info : SilkColors.navy,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Flexible(
                        child: Text(
                          main,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: silkText(
                            14,
                            FontWeight.w700,
                            canFix ? AppColors.info : SilkColors.navy,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: muted,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _fixPlace(PlaceProblem problem) async {
    switch (problem) {
      case PlaceProblem.locationOff:
        await Geolocator.openLocationSettings();
      case PlaceProblem.permissionDeniedForever:
        await Geolocator.openAppSettings();
      case PlaceProblem.permissionDenied:
      case PlaceProblem.unavailable:
        break; // trying again asks for permission / reads again
    }
    await PlaceService.instance.refresh(force: true);
  }

  /// Bell in the header: *what happened* to the user's submissions.
  /// Deliberately distinct from the Inbox tile below, which is *what still
  /// needs them* — before this the two were the same screen behind two
  /// different entry points.
  Widget _buildNotificationBell() {
    return ValueListenableBuilder<int>(
      valueListenable: NotificationCenter.instance.unreadCount,
      builder: (context, unread, _) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: silkSurface(shape: BoxShape.circle),
              child: Icon(
                unread > 0
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
                size: 22,
                color: SilkColors.navy,
              ),
            ),
            if (unread > 0)
              Positioned(
                top: -1,
                right: -1,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 2,
                  ),
                  constraints: const BoxConstraints(minWidth: 18),
                  decoration: BoxDecoration(
                    color: AppColors.navBadge,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(color: AppColors.white, width: 1.5),
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    textAlign: TextAlign.center,
                    style: silkText(
                      10,
                      FontWeight.w700,
                      AppColors.white,
                    ).copyWith(height: 1.2),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // Projects, Inbox and Calendar (which moved here from the bottom bar),
  // plus a module not built yet (Forms).
  // Log Out lives on the Profile screen now, not as its own tile here.
  Widget _buildQuickActionGrid(BuildContext context) {
    final actions = [
      _QuickActionData(
        title: 'My Dashboard',
        subtitle: 'View projects from ',
        icon: Icons.folder_outlined,
        color: AppColors.info,
        gradient: AppColors.gradientBlue,
        // The Services tab's Dashboard service, opened directly.
        onTap: () => _pushAndRefresh(const ProjectsPage()),
      ),
      _QuickActionData(
        title: 'Inbox',
        subtitle: 'Submissions waiting on you',
        icon: Icons.inbox_outlined,
        color: AppColors.sky,
        gradient: AppColors.gradientBlue,
        onTap: () => _pushAndRefresh(const InboxPage()),
      ),
      _QuickActionData(
        title: 'Forms',
        subtitle: 'Access your forms',
        icon: Icons.description_outlined,
        color: AppColors.formAccent,
        gradient: AppColors.gradientPurple,
        onTap: () => _comingSoon('Forms'),
      ),
      _QuickActionData(
        title: 'Calendar',
        subtitle: 'Your schedule and dates',
        icon: Icons.calendar_month_outlined,
        color: AppColors.info,
        gradient: AppColors.gradientBlue,
        // Its own screen, with a back button, now that it has no tab.
        onTap: () => _pushAndRefresh(const CalendarPage()),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xl,
        AppSpacing.lg,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The login form's field-label style.
          Text(
            'YOUR WORKSPACE',
            style: silkText(
              12.5,
              FontWeight.w700,
              SilkColors.navy,
            ).copyWith(letterSpacing: 0.5),
          ),
          const SizedBox(height: AppSpacing.lg),
          // Rows of two tiles that take their height from their content,
          // so nothing is clipped on a narrow phone or with large text.
          for (var row = 0; row < actions.length; row += 2) ...[
            if (row > 0) const SizedBox(height: AppSpacing.md),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = row; i < row + 2; i++) ...[
                    if (i > row) const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: i < actions.length
                          ? _WorkspaceTile(action: actions[i])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _MarqueeText({required this.text, required this.style});

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText> {
  late final ScrollController _scrollController;
  bool _isDisposed = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startMarquee());
  }

  Future<void> _startMarquee() async {
    while (!_isDisposed && mounted) {
      if (!_scrollController.hasClients) {
        await Future.delayed(const Duration(milliseconds: 300));
        continue;
      }
      final maxScroll = _scrollController.position.maxScrollExtent;
      if (maxScroll <= 0) {
        await Future.delayed(const Duration(milliseconds: 300));
        continue;
      }

      final durationSeconds = (maxScroll / 25).clamp(5.0, 25.0).toInt();
      await _scrollController.animateTo(
        maxScroll,
        duration: Duration(seconds: durationSeconds),
        curve: Curves.linear,
      );

      if (!_isDisposed && mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fullText = '${widget.text}   •   ${widget.text}   •   ${widget.text}';
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(fullText, style: widget.style),
    );
  }
}

class _QuickActionData {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final List<Color> gradient;
  final VoidCallback onTap;

  const _QuickActionData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.gradient,
    required this.onTap,
  });
}

/// The menu button at the top-left of the header: a frosted profile
/// avatar (person icon) with a small navy ☰ badge over its bottom-left
/// corner, so it reads as "your profile + menu".
class _ProfileMenuButton extends StatelessWidget {
  const _ProfileMenuButton();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 46,
      height: 46,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: silkSurface(shape: BoxShape.circle),
            child: const Icon(
              Icons.person_outline_rounded,
              size: 26,
              color: SilkColors.navy,
            ),
          ),
          Positioned(
            left: -3,
            bottom: -3,
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: SilkColors.navy,
                border: Border.all(color: AppColors.white, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: SilkColors.navy.withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Icon(
                Icons.menu_rounded,
                size: 13,
                color: AppColors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One "Your Workspace" tile: a frosted card with a navy icon disc (the
/// login button's navy and lift), a title and a short subtitle.
class _WorkspaceTile extends StatelessWidget {
  const _WorkspaceTile({required this.action});

  final _QuickActionData action;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: action.onTap,
      color: SilkColors.surface,
      borderColor: SilkColors.hairline,
      shadow: SilkColors.surfaceShadow,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: SilkColors.navy,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: SilkColors.navy.withValues(alpha: 0.28),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(action.icon, color: AppColors.white, size: 24),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            action.title,
            textAlign: TextAlign.center,
            style: silkText(14.5, FontWeight.w700, SilkColors.navy),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            action.subtitle,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: silkText(
              12,
              FontWeight.w500,
              SilkColors.muted,
            ).copyWith(height: 1.35),
          ),
        ],
      ),
    );
  }
}
