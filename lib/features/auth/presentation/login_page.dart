import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/storage/outbox_db.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/theme/app_colors.dart';
import '../../welcome/presentation/welcome_page.dart';

// ---------------- LOGIN SCREEN ----------------

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage>
    with SingleTickerProviderStateMixin {
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();

  bool isLoading = false;
  bool obscurePassword = true;
  String message = '';

  /// True only while the server's answer was "those credentials are wrong".
  /// A network or server fault leaves the fields alone -- nothing the user
  /// typed is at fault there, so reddening the fields would misdirect them.
  bool credentialsRejected = false;

  /// What was in the fields when the server refused them. A controller also
  /// notifies on cursor and focus moves, so the red should only lift once
  /// the text itself differs from what was actually rejected.
  String _rejectedUsername = '';
  String _rejectedPassword = '';

  late final AnimationController _shakeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );

  /// Horizontal offset in logical pixels: a damped left-right wobble that
  /// settles back at 0, so the fields end up exactly where they started.
  late final Animation<double> _shake = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 10.0), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 10.0, end: -10.0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: -10.0, end: 6.0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: 6.0, end: -6.0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: -6.0, end: 0.0), weight: 1),
  ]).animate(_shakeController);

  @override
  void initState() {
    super.initState();
    // Editing either field clears the red: the user is answering the
    // complaint, so holding it on screen would keep blaming them.
    usernameController.addListener(_clearRejection);
    passwordController.addListener(_clearRejection);
  }

  void _clearRejection() {
    if (!credentialsRejected) return;
    if (usernameController.text == _rejectedUsername &&
        passwordController.text == _rejectedPassword) {
      return;
    }
    setState(() {
      credentialsRejected = false;
      message = '';
    });
  }

  Future<void> login() async {
    final username = usernameController.text.trim();
    final password = passwordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() {
        message = 'Please enter your username or email and password.';
      });
      return;
    }

    setState(() {
      isLoading = true;
      credentialsRejected = false;
      message = 'Logging in...';
    });

    try {
      final response = await sdk.auth.login(username, password);

      // This user's drafts, and only theirs, are what the queue may send.
      await OutboxDatabase.instance.setOwner(
        sdk.auth.currentUserInfo?.email ??
            response['user'] as String? ??
            username,
      );

      if (!mounted) return;

      // A 401 pauses the whole outbox, and a fresh session is exactly what
      // it was stopped waiting for. Nothing else clears that pause, so
      // without this the queue stays stopped for the rest of the process
      // while the banner goes on claiming to sync.
      OutboxSync.instance.resume();

      final fullName =
          response['full_name'] as String? ??
          response['user'] as String? ??
          username;

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => WelcomePage(username: fullName)),
      );
    } catch (error) {
      if (!mounted) return;

      // How the server says "no" depends on where it says it. Frappe's own
      // auth check answers 401/403 (AuthException), a frappe.throw inside
      // mobile_auth.login comes back as 417 (ValidationException), and a
      // refusal that still answers 200 trips the SDK's own check for a
      // missing access_token, which is a plain Exception. Only a network
      // fault or a 5xx is genuinely not about what the user typed, so
      // those two are the ones that leave the fields alone.
      final rejected =
          error is AuthException ||
          error is ValidationException ||
          error is! FrappeException;
      if (rejected) {
        _rejectedUsername = usernameController.text;
        _rejectedPassword = passwordController.text;
      }

      setState(() {
        // Show what the server actually said -- the SDK already pulls the
        // message out of _server_messages/exception and strips the HTML --
        // instead of burying it under a prefix of our own.
        message = describeError(error);
        credentialsRejected = rejected;
      });

      if (rejected) _shakeController.forward(from: 0);
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _shakeController.dispose();
    usernameController.removeListener(_clearRejection);
    passwordController.removeListener(_clearRejection);
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void _toggleObscure() {
    setState(() {
      obscurePassword = !obscurePassword;
    });
  }

  InputDecoration _fieldDecoration({
    required IconData icon,
    required String hint,
    Widget? suffixIcon,
  }) {
    // Null falls through to the theme's own enabled/focused borders, so
    // the red is an override that lasts exactly as long as the rejection.
    final rejectedBorder = credentialsRejected
        ? OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: const BorderSide(color: AppColors.red, width: 1.5),
          )
        : null;

    return InputDecoration(
      hintText: hint,
      // Fill, borders and hint colour otherwise come from the theme's
      // inputDecorationTheme.
      // The page is always light, so use the light palette here too.
      prefixIcon: Icon(
        icon,
        color: credentialsRejected ? AppColors.red : AppPalette.light_.muted,
      ),
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      enabledBorder: rejectedBorder,
      focusedBorder: rejectedBorder,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        // Pure white, the same in light and dark mode.
        color: AppColors.white,
        child: SafeArea(
          // Centred in whatever height is left over, so the form sits in the
          // middle of the page rather than riding up under the status bar.
          // It still scrolls once the keyboard takes that space away.
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xl,
                vertical: AppSpacing.xxl,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - AppSpacing.xxl * 2,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(height: AppSpacing.xl),
                    // The logo's own background is pure white, the same
                    // as the page, so it carries no tile, padding or glow
                    // of its own -- anything here would draw a visible
                    // edge around the image.
                    SizedBox(
                      width: 288,
                      height: 288,
                      child: Image.asset(
                        'assets/images/logo.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxl * 2 + AppSpacing.lg),
                    // The page is always light, so its text and fields
                    // always use the light palette, even when the phone
                    // is in dark mode.
                    Theme(
                      data: AppTheme.light,
                      child: Builder(
                        // No card: the form sits straight on the white page,
                        // so it carries no fill, border or shadow of its own.
                        builder: (context) => SizedBox(
                          width: double.infinity,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Welcome back',
                                style: context.text.titleMedium!.copyWith(
                                  color: context.colors.text,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Sign in to continue',
                                style: context.text.bodyLarge!.copyWith(
                                  color: context.colors.muted,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xl),
                              // Both fields shake and turn red together
                              // when the server rejects the credentials.
                              AnimatedBuilder(
                                animation: _shake,
                                builder: (context, child) =>
                                    Transform.translate(
                                      offset: Offset(_shake.value, 0),
                                      child: child,
                                    ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'USERNAME OR EMAIL',
                                      style: context.text.labelLarge!.copyWith(
                                        color: context.colors.muted,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    TextField(
                                      controller: usernameController,
                                      autocorrect: false,
                                      style: context.text.bodyLarge!.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                      decoration: _fieldDecoration(
                                        icon: Icons.person_outline,
                                        hint: 'Enter your username or email',
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.lg),
                                    Text(
                                      'PASSWORD',
                                      style: context.text.labelLarge!.copyWith(
                                        color: context.colors.muted,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.sm),
                                    TextField(
                                      controller: passwordController,
                                      obscureText: obscurePassword,
                                      style: context.text.bodyLarge!.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                      onSubmitted: (_) {
                                        if (!isLoading) login();
                                      },
                                      decoration: _fieldDecoration(
                                        icon: Icons.lock_outline,
                                        hint: 'Enter your password',
                                        suffixIcon: IconButton(
                                          onPressed: _toggleObscure,
                                          icon: Icon(
                                            obscurePassword
                                                ? Icons.visibility_outlined
                                                : Icons.visibility_off_outlined,
                                            color: context.colors.muted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  // Flush with the field's right edge, as
                                  // in the design: no horizontal inset.
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Password reset is coming soon.',
                                        ),
                                      ),
                                    );
                                  },
                                  child: Text(
                                    'Forgot Password?',
                                    style: context.text.bodySmall!.copyWith(
                                      color: context.colors.orange,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: isLoading ? null : login,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.black,
                                    disabledBackgroundColor: AppColors.black
                                        .withValues(alpha: 0.5),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: AppSpacing.lg,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.md,
                                      ),
                                    ),
                                  ),
                                  // Row rather than FilledButton.icon:
                                  // the arrow sits after the label, not
                                  // before it.
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        isLoading ? 'Please wait...' : 'Log In',
                                        style: context.text.titleSmall!
                                            .copyWith(
                                              color: AppColors.white,
                                              letterSpacing: 0.02,
                                            ),
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      if (isLoading)
                                        const SizedBox(
                                          height: 18,
                                          width: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: AppColors.white,
                                          ),
                                        )
                                      else
                                        const Icon(
                                          Icons.arrow_forward,
                                          color: AppColors.white,
                                          size: 20,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (message.isNotEmpty) ...[
                                const SizedBox(height: AppSpacing.lg),
                                Text(
                                  message,
                                  textAlign: TextAlign.center,
                                  style: context.text.bodyMedium!
                                      .copyWith(color: context.colors.muted)
                                      .copyWith(color: AppColors.red),
                                ),
                              ],
                              const SizedBox(height: AppSpacing.lg),
                              Center(
                                child: Text(
                                  'Q-Pro Version v1.0',
                                  style: context.text.bodyMedium!.copyWith(
                                    color: context.colors.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
