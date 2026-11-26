import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import 'core/network/infrive_api.dart';
import 'core/network/session.dart';
import 'core/services/connectivity_service.dart';
import 'core/storage/attachment_store.dart';
import 'core/storage/outbox_db.dart';
import 'core/storage/outbox_sync.dart';
import 'core/sync/prefetch_service.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/login_page.dart';
import 'features/home/presentation/dashboard_page.dart';

/// The deployed backend, so a plain `flutter run` or release build lands on the
/// real site with no flags. Override at launch with
/// `--dart-define=API_BASE_URL=...` to point at a local bench — e.g.
/// `http://10.0.2.2:8800/` for the Android emulator, which can't reach the
/// dev machine's LAN IP the way a real phone on the same WiFi can.
///
/// Site root only: the SDK appends `/api/method/...` itself, so a `/api`
/// suffix here would double up.
const _baseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://erp.infriveprojects.com/',
);

/// Whether the app follows the phone's light / dark setting. Off for now:
/// the app is always light. The dark theme stays fully in place
/// ([AppTheme.dark] and the dark palette), so switching this back to `true`
/// is all it takes to bring dark mode back.
const followDeviceTheme = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppColors.isDark =
      followDeviceTheme &&
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark;
  sdk = FrappeSDK(baseUrl: _baseUrl);
  // Restore the stored session ourselves rather than `initialize(true)`:
  // that also runs the SDK's own doctype/metadata sync before the first
  // frame, which this app never uses and which, offline or on a weak
  // signal, only delays startup.
  await sdk.initialize();
  await sdk.auth.restoreSession();
  infrive = InfriveApi(sdk.api);
  await AttachmentStore.instance.init();
  // Drafts belong to whoever is signed in; only theirs are shown or sent.
  await OutboxDatabase.instance.setOwner(
    sdk.isAuthenticated ? sdk.auth.currentUserInfo?.email : null,
  );
  await OutboxDatabase.instance.adoptTempUploadFiles();
  await initConnectivity();
  OutboxSync.init(infrive);
  PrefetchService.init(infrive);
  OutboxSync.instance.start();
  runApp(QProApp(startLoggedIn: sdk.isAuthenticated));
}

class QProApp extends StatefulWidget {
  final bool startLoggedIn;

  const QProApp({super.key, required this.startLoggedIn});

  @override
  State<QProApp> createState() => _QProAppState();
}

/// Follows the phone's light / dark setting (ThemeMode.system). AppColors'
/// static mirrors have no BuildContext, so they're kept in step here and the
/// tree is repainted when the brightness changes.
class _QProAppState extends State<QProApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (!followDeviceTheme) return; // always light for now
    final dark =
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    if (dark == AppColors.isDark) return;
    AppColors.isDark = dark;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Q-Pro',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: followDeviceTheme ? ThemeMode.system : ThemeMode.light,
      themeAnimationDuration: AppMotion.medium,
      themeAnimationCurve: AppMotion.curve,
      builder: (context, child) => Column(
        children: [
          _ConnectivityBanner(),
          Expanded(child: child ?? const SizedBox.shrink()),
        ],
      ),
      home: widget.startLoggedIn
          ? DashboardPage(
              username: sdk.auth.currentUserInfo?.fullName ??
                  sdk.auth.currentUserInfo?.email ??
                  'User',
            )
          : const LoginPage(),
    );
  }
}

/// Shown above every screen: offline (with the outbox depth once there's
/// something queued) or, once back online, a brief "syncing" note while
/// the outbox drains. Hidden once online with nothing pending.
///
/// Animated rather than popped in and out — the banner displaces the whole
/// app below it, so appearing instantly reads as a layout glitch.
class _ConnectivityBanner extends StatelessWidget {
  const _ConnectivityBanner();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: isOnline,
      builder: (context, online, _) {
        return ValueListenableBuilder<SyncStatus>(
          valueListenable: OutboxSync.instance.status,
          builder: (context, status, _) {
            return ValueListenableBuilder<int>(
              valueListenable: OutboxSync.instance.pendingCount,
              builder: (context, pending, _) {
                return AnimatedSize(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.bottomCenter,
                  child: online && pending == 0
                      ? const SizedBox(width: double.infinity)
                      // The banner sits in `MaterialApp.builder`, above the
                      // Navigator and so above every Scaffold. Without a
                      // Material of its own the text inherits the framework's
                      // fallback style and comes out underlined.
                      : Material(
                          type: MaterialType.transparency,
                          child: _BannerBody(
                            online: online,
                            status: status,
                            pending: pending,
                          ),
                        ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _BannerBody extends StatelessWidget {
  const _BannerBody({
    required this.online,
    required this.status,
    required this.pending,
  });

  final bool online;
  final SyncStatus status;
  final int pending;

  @override
  Widget build(BuildContext context) {
    final changeWord = 'change${pending == 1 ? '' : 's'}';

    // Being offline outranks whatever the queue is doing: with no signal
    // the connection is the only thing worth saying. Online, the queue's
    // own state decides — so a queue that has stopped stops rendering as
    // a spinner, which is what made a wedged sync look like a busy one.
    final (String title, String detail, IconData? icon) =
        switch ((online, status)) {
      (false, _) => (
          'Offline',
          pending > 0
              ? "$pending $changeWord will sync when you're back online"
              : "Changes will sync when you're back online",
          Icons.cloud_off_rounded,
        ),
      (true, SyncStatus.paused) => (
          'Sync paused',
          'Sign in again to send $pending pending $changeWord',
          Icons.lock_outline_rounded,
        ),
      (true, SyncStatus.retrying) => (
          // No connection, a timeout or a server fault (5xx): the queue will
          // try again. Refusals don't land here; they go to Drafts as
          // "Needs attention" with the server's reason.
          "Couldn't sync yet",
          'Retrying $pending $changeWord · see Drafts for why',
          Icons.sync_problem_rounded,
        ),
      (true, _) => ('Syncing', '$pending $changeWord to go', null),
    };

    // Only a pass that is genuinely running reads as progress, so only it
    // takes the navy surface. Offline, paused and retrying are all states
    // the user needs to keep in mind, so they take the attention colour.
    final progress = icon == null;
    final tint = progress ? AppColors.navy3 : AppColors.orange2;

    // Rounded bottom + a soft shadow so this reads as a floating chip
    // sitting over whatever screen is beneath it (including the Login
    // screen's own navy header) rather than a flat bar butting up against
    // it with a hard seam.
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(22)),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: progress
                ? [AppColors.navy2, AppColors.navy3]
                : [AppColors.orange2, AppColors.orange],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border(
            bottom: BorderSide(
              color: AppColors.white.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          boxShadow: AppColors.glowMedium(tint),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm + 4,
              AppSpacing.lg,
              AppSpacing.md + 4,
            ),
            child: Row(
              children: [
                _Glyph(icon: icon),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.sora(
                          color: AppColors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        detail,
                        style: GoogleFonts.sora(
                          color: AppColors.white.withValues(alpha: 0.85),
                          fontSize: 11.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (pending > 0) _PendingPill(count: pending),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A spinner while a pass is actually running; otherwise the icon for
/// whatever has stopped it.
class _Glyph extends StatelessWidget {
  const _Glyph({required this.icon});

  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      width: 30,
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.18),
        shape: BoxShape.circle,
        border: Border.all(
          color: AppColors.white.withValues(alpha: 0.28),
          width: 1,
        ),
      ),
      alignment: Alignment.center,
      child: icon == null
          ? const SizedBox(
              height: 14,
              width: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation(AppColors.white),
              ),
            )
          : Icon(icon, size: 16, color: AppColors.white),
    );
  }
}

/// The queue depth, so the number stays readable at a glance instead of
/// being buried in the sentence.
class _PendingPill extends StatelessWidget {
  const _PendingPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: GoogleFonts.sora(
          color: AppColors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
