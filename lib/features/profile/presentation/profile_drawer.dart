import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/core/widgets/app_button.dart';

import '../../../core/network/session.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/sync/prefetch_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/models/me.dart';
import '../../drafts/presentation/drafts_page.dart';
import '../../notifications/notification_center.dart';

// ---------------- PROFILE MENU ----------------
// The dashboard Scaffold's `drawer`, opened by the ☰ button at the top-left
// of the header (or a swipe in from the left edge). Material's own
// DrawerController does the slide, scrim, drag-to-close and back handling;
// on top of that the menu's sections fade in one after another.

/// Wraps each of [children] in a [_Stagger], numbered from 1 (the hero is 0).
List<Widget> _staggered(Animation<double> animation, List<Widget> children) => [
  for (var i = 0; i < children.length; i++)
    _Stagger(animation: animation, index: i + 1, child: children[i]),
];

/// Fades [child] in while it slides a short way from the left, starting a
/// little after the item before it. Runs backwards on close.
class _Stagger extends StatelessWidget {
  const _Stagger({
    required this.animation,
    required this.index,
    required this.child,
  });

  final Animation<double> animation;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = (0.12 + index * 0.035).clamp(0.0, 0.7);
    final curved = CurvedAnimation(
      parent: animation,
      curve: Interval(
        start,
        (start + 0.45).clamp(0.0, 1.0),
        curve: AppMotion.curve,
      ),
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(-0.12, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

class ProfileDrawer extends StatefulWidget {
  final Me? me;
  final String username;

  const ProfileDrawer({super.key, required this.me, required this.username});

  @override
  State<ProfileDrawer> createState() => _ProfileDrawerState();
}

class _ProfileDrawerState extends State<ProfileDrawer>
    with SingleTickerProviderStateMixin {
  /// Brings the sections in one by one. The Scaffold builds the drawer
  /// fresh each time it opens, so this replays on every open.
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: AppMotion.slow,
  )..forward();

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // The sync card reads the live outbox count; make sure it's current
    // rather than whatever the last drain pass happened to leave behind.
    OutboxSync.instance.refreshPendingCount();
  }

  Me? get me => widget.me;

  String get _displayName =>
      me?.fullName.isNotEmpty == true ? me!.fullName : widget.username;

  String get _userId =>
      me?.user.isNotEmpty == true ? me!.user : widget.username;

  (String, IconData) get _role => switch (me) {
    Me(isSuperadmin: true) => ('Superadmin', Icons.shield_outlined),
    Me(isProjectAdmin: true) => (
      'Project admin',
      Icons.admin_panel_settings_outlined,
    ),
    Me() => ('Member', Icons.person_outline_rounded),
    null => ('Signed in', Icons.person_outline_rounded),
  };

  String get _initials => _displayName
      .split(' ')
      .where((e) => e.isNotEmpty)
      .map((e) => e[0])
      .take(2)
      .join()
      .toUpperCase();

  /// Closes the menu, then opens [page] from the dashboard underneath.
  /// Inbox and Notifications can change the bell count, so it's re-checked
  /// on the way back.
  void _open(Widget page, {bool refreshNotifications = false}) {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(MaterialPageRoute(builder: (_) => page)).then((_) {
      if (refreshNotifications) NotificationCenter.instance.refresh();
    });
  }

  Future<void> _confirmLogout() async {
    // With changes still queued, performLogout asks about them itself, so
    // skip this confirmation rather than asking twice.
    if (OutboxSync.instance.pendingCount.value > 0) {
      if (mounted) await performLogout(context);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _LogoutDialog(),
    );
    if (confirmed == true && mounted) await performLogout(context);
  }

  @override
  Widget build(BuildContext context) {
    final (roleLabel, roleIcon) = _role;
    final width = math.min(MediaQuery.of(context).size.width * 0.86, 340.0);

    final anim = _intro;

    return Drawer(
      width: width,
      backgroundColor: context.colors.light,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          right: Radius.circular(AppRadius.lg),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _Stagger(
            animation: anim,
            index: 0,
            child: _buildHero(roleLabel, roleIcon),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.xl + MediaQuery.of(context).padding.bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _staggered(anim, [
                const _SectionLabel('ACCOUNT'),
                const SizedBox(height: AppSpacing.md),
                _Card(
                  children: [
                    _InfoRow(
                      icon: Icons.badge_outlined,
                      label: 'User ID',
                      value: _userId,
                      mono: true,
                    ),
                    const _RowDivider(),
                    _InfoRow(icon: roleIcon, label: 'Role', value: roleLabel),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                const _SectionLabel('SYNC'),
                const SizedBox(height: AppSpacing.md),
                _buildSyncCard(),
                const SizedBox(height: AppSpacing.md),
                _buildOfflineFormsCard(),
                const SizedBox(height: AppSpacing.xl),
                _buildLogoutButton(),
                const SizedBox(height: AppSpacing.lg),
                Center(
                  child: Text(
                    'Q-PRO · v1.0.0',
                    style: context.mono.labelLarge!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: context.colors.muted.withValues(alpha: 0.6),
                      letterSpacing: 2,
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  /// Navy identity block: close button, avatar with a ring, name, user id
  /// and role pill. Its rounded bottom-right corner follows the panel's
  /// rounded right edge.
  Widget _buildHero(String roleLabel, IconData roleIcon) {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        top + AppSpacing.md,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [context.colors.navy, context.colors.navy3],
        ),
        borderRadius: const BorderRadius.only(
          bottomRight: Radius.circular(AppRadius.lg),
        ),
        boxShadow: [
          BoxShadow(
            color: context.colors.navy.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'MY PROFILE',
                style: context.mono.labelLarge!.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.white.withValues(alpha: 0.55),
                  letterSpacing: 1.5,
                ),
              ),
              const Spacer(),
              Semantics(
                button: true,
                label: 'Close menu',
                excludeSemantics: true,
                child: ScaleButton(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.white.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      color: AppColors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.white.withValues(alpha: 0.10),
                  border: Border.all(
                    color: context.colors.orange.withValues(alpha: 0.8),
                    width: 2,
                  ),
                ),
                child: UserAvatar(radius: 30, initials: _initials),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleLarge!.copyWith(
                        fontWeight: FontWeight.w800,
                        color: AppColors.white,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@$_userId',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.mono.labelLarge!.copyWith(
                        color: AppColors.white.withValues(alpha: 0.6),
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: AppColors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(
                color: AppColors.white.withValues(alpha: 0.28),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(roleIcon, size: 14, color: AppColors.white),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  roleLabel.toUpperCase(),
                  style: context.mono.labelLarge!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColors.white,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Live outbox state, straight from the same notifiers the Drafts screen
  /// and the offline banner read — and a way through to the drafts.
  Widget _buildSyncCard() {
    return ValueListenableBuilder<bool>(
      valueListenable: isOnline,
      builder: (context, online, _) {
        return ValueListenableBuilder<int>(
          valueListenable: OutboxSync.instance.pendingCount,
          builder: (context, pending, _) {
            final clear = pending == 0;
            final color = clear
                ? AppColors.green
                : (online ? AppColors.yellow : context.colors.muted);
            final title = clear
                ? 'Everything is synced'
                : '$pending change${pending == 1 ? '' : 's'} waiting to sync';
            final subtitle = clear
                ? (online ? 'Connected' : 'Offline — nothing pending')
                : (online
                      ? 'Syncing now'
                      : "Will send when you're back online");

            return ScaleButton(
              onTap: () => _open(const DraftsPage()),
              scaleBound: 0.98,
              child: _Card(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Icon(
                            clear
                                ? Icons.check_circle_outline_rounded
                                : (online
                                      ? Icons.sync_rounded
                                      : Icons.cloud_off_rounded),
                            size: 20,
                            color: color,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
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
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                style: context.text.bodySmall!.copyWith(
                                  color: context.colors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: context.colors.slate,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// What's downloaded for offline use, and a way to refresh it now.
  Widget _buildOfflineFormsCard() {
    return ValueListenableBuilder<bool>(
      valueListenable: isOnline,
      builder: (context, online, _) {
        return ValueListenableBuilder<PrefetchState>(
          valueListenable: PrefetchService.instance.state,
          builder: (context, st, _) {
            final String title;
            final String subtitle;
            if (st.running) {
              title = 'Downloading forms…';
              subtitle = st.total > 1
                  ? '${st.done} of ${st.total} steps'
                  : 'Getting your projects';
            } else if (st.lastRun != null) {
              title =
                  '${st.forms} form${st.forms == 1 ? '' : 's'} ready offline';
              subtitle = [
                'Updated ${_ago(st.lastRun!)}',
                if (st.failed > 0) '${st.failed} could not be fetched',
              ].join(' · ');
            } else {
              title = 'Forms not downloaded yet';
              subtitle = st.error ??
                  (online
                      ? 'Download them to fill forms offline'
                      : 'Connect to download them for offline use');
            }
            final canRun = online && !st.running;

            return _Card(
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: context.colors.navy3.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                        child: st.running
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  value: st.progress,
                                  color: context.colors.navy3,
                                ),
                              )
                            : Icon(
                                Icons.download_for_offline_outlined,
                                size: 20,
                                color: context.colors.navy3,
                              ),
                      ),
                      const SizedBox(width: AppSpacing.md),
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
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: context.text.bodySmall!.copyWith(
                                color: context.colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: canRun
                            ? () => PrefetchService.instance.run()
                            : null,
                        child: Text(st.lastRun == null ? 'Download' : 'Update'),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  Widget _buildLogoutButton() {
    return ScaleButton(
      onTap: _confirmLogout,
      scaleBound: 0.97,
      child: Container(
        height: AppSizes.button,
        decoration: BoxDecoration(
          color: context.colors.tagRedBg,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: AppColors.red.withValues(alpha: 0.35),
            width: 1.5,
          ),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.logout_rounded, size: 18, color: AppColors.red),
            const SizedBox(width: AppSpacing.sm),
            Text(
              'Log out',
              style: context.text.titleSmall!.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.red,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- PIECES ----------------

/// "Log out of Q-Pro?" — same look as the form screen's submit dialog.
class _LogoutDialog extends StatelessWidget {
  const _LogoutDialog();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.xl),
        decoration: BoxDecoration(
          color: context.colors.card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: AppColors.red.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.logout_rounded,
                color: AppColors.red,
                size: 28,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Log out of Q-Pro?',
              textAlign: TextAlign.center,
              style: context.text.titleMedium!.copyWith(
                fontWeight: FontWeight.w800,
                color: context.colors.ink,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              "You'll need your username and password to sign in again.",
              textAlign: TextAlign.center,
              style: context.text.bodyMedium!.copyWith(
                color: context.colors.muted,
                height: 1.55,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Cancel',
                    variant: AppButtonVariant.secondary,
                    onPressed: () => Navigator.pop(context, false),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: AppButton(
                    label: 'Log out',
                    variant: AppButtonVariant.danger,
                    onPressed: () => Navigator.pop(context, true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Small all-caps heading above each group of cards.
class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.xs),
      child: Text(
        text,
        style: context.mono.labelLarge!.copyWith(
          fontWeight: FontWeight.w700,
          color: context.colors.muted,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

/// White rounded panel matching the app's card theme, with the soft
/// elevation the dashboard's surfaces use.
class _Card extends StatelessWidget {
  final List<Widget> children;

  const _Card({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.colors.border),
        boxShadow: context.colors.softShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(children: children),
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) => const Divider(
    height: 1,
    thickness: 1,
    indent: AppSpacing.lg + 38 + AppSpacing.md,
    endIndent: AppSpacing.lg,
  );
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool mono;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.mono = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.colors.light,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Icon(icon, size: 19, color: context.colors.navy3),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: context.text.labelLarge!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: context.colors.muted,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: mono
                      ? context.mono.bodyMedium!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.colors.text,
                        )
                      : context.text.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.colors.text,
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
