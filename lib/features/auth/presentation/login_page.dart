import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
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

  /// The login design (Figma "Q-Pro Login" → "Login – Silk Ribbon (Light)")
  /// is drawn on a 390 x 844 phone frame. On phones the background art and
  /// the logo scale from that frame; type and control sizes stay in fixed
  /// dp. Tablets and other large screens keep the same pieces but cap their
  /// sizes (see [_tabletBreakpoint] and [_wideBreakpoint]).
  static const _designWidth = 390.0;
  static const _designHeight = 844.0;

  /// A screen whose shorter side reaches this is treated as a tablet: the
  /// logo and form stop growing with it and sit centred together.
  static const _tabletBreakpoint = 600.0;

  /// From this width on (tablet landscape, foldables, desktops, and phones
  /// held sideways) the logo and form stand side by side, so the whole page
  /// fits without scrolling.
  static const _wideBreakpoint = 840.0;

  /// The widest the form gets, so fields and the button keep a comfortable
  /// size however large the screen.
  static const _formMaxWidth = 420.0;

  /// The largest the logo gets on big screens (its design size is 320 wide).
  static const _logoMaxWidth = 380.0;

  /// The logo's design proportions: 320 x 260.37.
  static const _logoAspect = 320 / 260.37;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Dark icons on the light page, top and bottom.
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: _bgBottom,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      // The page has its own fixed palette, the same in light and dark mode.
      child: Theme(
        data: AppTheme.light,
        child: Scaffold(
          backgroundColor: _bgBottom,
          body: Stack(
            children: [
              Positioned.fill(child: _SilkBackground(size: screen)),
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth >= _wideBreakpoint) {
                      return _buildWide(constraints);
                    }
                    final isTablet = screen.shortestSide >= _tabletBreakpoint;
                    return _buildStacked(constraints, isTablet: isTablet);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The logo, [width] wide at the design's proportions. The design sets it
  /// a touch right of centre (40 from the left, 30 from the right of the
  /// 390 frame), kept here as a nudge proportional to its width.
  Widget _logo(double width) {
    return Padding(
      padding: EdgeInsets.only(left: width / 32),
      child: SizedBox(
        width: width,
        height: width / _logoAspect,
        child: Image.asset(
          'assets/images/logo_transparent.png',
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  /// The form, never wider than [_formMaxWidth].
  Widget _form() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _formMaxWidth),
      child: _buildForm(),
    );
  }

  /// One column: logo above, form below.
  ///
  /// On a phone this is the design's frame: the logo scales with the width
  /// and sits at the top, the form at the bottom. On a tablet in portrait
  /// the logo is capped and the two are centred together with a fixed gap,
  /// instead of being pushed to opposite ends of a tall screen.
  ///
  /// Either way it scrolls once the keyboard (or a short screen) takes the
  /// room away.
  Widget _buildStacked(BoxConstraints constraints, {required bool isTablet}) {
    final sx = constraints.maxWidth / _designWidth;
    final logoWidth = isTablet
        // Capped, and never more than a third of the height, so the form
        // always has room under it.
        ? math.min(_logoMaxWidth, constraints.maxHeight / 3 * _logoAspect)
        : 320 * sx;
    final side = isTablet ? AppSpacing.xxl : 30 * sx;

    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Column(
          mainAxisAlignment: isTablet
              ? MainAxisAlignment.center
              : MainAxisAlignment.spaceBetween,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Center(child: _logo(logoWidth)),
            ),
            if (isTablet) const SizedBox(height: 48),
            Padding(
              padding: EdgeInsets.fromLTRB(
                side,
                isTablet ? 0 : AppSpacing.xxl,
                side,
                AppSpacing.lg,
              ),
              child: Center(child: _form()),
            ),
          ],
        ),
      ),
    );
  }

  /// Two columns for wide screens: the logo centred in the left half, the
  /// form centred in the right. Only the form's side scrolls, so the
  /// keyboard never pushes the logo away.
  Widget _buildWide(BoxConstraints constraints) {
    final half = constraints.maxWidth / 2;
    final logoWidth = math.min(
      math.min(_logoMaxWidth, half * 0.7),
      constraints.maxHeight * 0.6 * _logoAspect,
    );

    return Row(
      children: [
        Expanded(child: Center(child: _logo(logoWidth))),
        Expanded(
          child: LayoutBuilder(
            builder: (context, column) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: column.maxHeight),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xl,
                    ),
                    child: _form(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildForm() {
    final showError = message.isNotEmpty && !isLoading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Heading, with its navy accent bar.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                decoration: BoxDecoration(
                  color: _navy,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Welcome back',
                    style: _montserrat(27, FontWeight.w700, _navy),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Sign in to continue',
                    style: _montserrat(15, FontWeight.w500, _ink),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        // Both fields shake and turn red together when the server rejects
        // the credentials.
        AnimatedBuilder(
          animation: _shake,
          builder: (context, child) => Transform.translate(
            offset: Offset(_shake.value, 0),
            child: child,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('USERNAME OR EMAIL'),
              const SizedBox(height: 10),
              _LoginInput(
                controller: usernameController,
                iconAsset: 'assets/images/login/icon_user.svg',
                hint: 'Enter your username or email',
                rejected: credentialsRejected,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username],
              ),
              const SizedBox(height: 22),
              _label('PASSWORD'),
              const SizedBox(height: 10),
              _LoginInput(
                controller: passwordController,
                iconAsset: 'assets/images/login/icon_lock.svg',
                hint: 'Enter your password',
                rejected: credentialsRejected,
                obscureText: obscurePassword,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) {
                  if (!isLoading) login();
                },
                trailing: _eyeToggle(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: _navy,
              padding: const EdgeInsets.symmetric(vertical: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Password reset is coming soon.')),
              );
            },
            child: Text(
              'Forgot Password?',
              style: _montserrat(13.5, FontWeight.w600, _navy),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _LoginButton(loading: isLoading, onPressed: login),
        // The button itself shows progress, so only a problem is spelled
        // out here.
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: showError
              ? Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.red.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: AppColors.red,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            message,
                            style: _montserrat(
                              13,
                              FontWeight.w500,
                              AppColors.red,
                            ).copyWith(height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: 28),
        SizedBox(
          width: double.infinity,
          child: Text(
            'Q-Pro Version v1.0',
            textAlign: TextAlign.center,
            style: _montserrat(13.5, FontWeight.w500, _ink),
          ),
        ),
      ],
    );
  }

  Widget _label(String text) => Text(
    text,
    style: _montserrat(
      12.5,
      FontWeight.w700,
      _navy,
    ).copyWith(letterSpacing: 0.5),
  );

  Widget _eyeToggle() {
    return IconButton(
      onPressed: _toggleObscure,
      tooltip: obscurePassword ? 'Show password' : 'Hide password',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      // The design's eye while the password is hidden; once shown, the
      // matching crossed-out eye in the same colour and size.
      icon: obscurePassword
          ? SvgPicture.asset(
              'assets/images/login/icon_eye.svg',
              width: 22,
              height: 22,
            )
          : const Icon(Icons.visibility_off_outlined, size: 22, color: _muted),
    );
  }
}

/// The page background: a soft vertical blue gradient with the design's
/// translucent silk ribbons over it. The ribbons are the design's own SVG
/// (drawn 396 x 850 from -4,-4 in the frame); the slight blur the design puts on them is applied here, since
/// SVG filters don't render in Flutter.
class _SilkBackground extends StatelessWidget {
  const _SilkBackground({required this.size});

  final Size size;

  @override
  Widget build(BuildContext context) {
    var sx = size.width / _LoginPageState._designWidth;
    var sy = size.height / _LoginPageState._designHeight;
    var dx = 0.0;
    var dy = 0.0;
    // A phone's shape is close to the design frame's, so the art is laid
    // out exactly as in the frame. A tablet's is not (and a sideways screen
    // even less): there the art is scaled evenly to cover the screen and
    // centred, so the ribbons keep their shape instead of being squashed.
    if (size.shortestSide >= _LoginPageState._tabletBreakpoint) {
      final scale = math.max(sx, sy);
      dx = (size.width - _LoginPageState._designWidth * scale) / 2;
      dy = (size.height - _LoginPageState._designHeight * scale) / 2;
      sx = sy = scale;
    }

    return IgnorePointer(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_bgTop, _bgMiddle, _bgBottom],
            stops: [0.0, 0.45, 1.0],
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: dx - 4 * sx,
              top: dy - 4 * sy,
              width: 396 * sx,
              height: 850 * sy,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
                child: SvgPicture.asset(
                  'assets/images/login/silk_ribbons.svg',
                  fit: BoxFit.fill,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A design input: 54 tall, translucent white, light-blue hairline border,
/// 12 radius, soft blue shadow, a 22px icon, then the text. Turns red while
/// the credentials stand rejected, and takes a navy edge while focused.
class _LoginInput extends StatefulWidget {
  const _LoginInput({
    required this.controller,
    required this.iconAsset,
    required this.hint,
    required this.rejected,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.onSubmitted,
    this.trailing,
  });

  final TextEditingController controller;
  final String iconAsset;
  final String hint;
  final bool rejected;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;

  @override
  State<_LoginInput> createState() => _LoginInputState();
}

class _LoginInputState extends State<_LoginInput> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color borderColor;
    final double borderWidth;
    if (widget.rejected) {
      borderColor = AppColors.red;
      borderWidth = 1.5;
    } else if (_focus.hasFocus) {
      borderColor = _navy.withValues(alpha: 0.6);
      borderWidth = 1.5;
    } else {
      borderColor = const Color(0xFFDCE6F3);
      borderWidth = 1;
    }

    return GestureDetector(
      onTap: _focus.requestFocus,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 54,
        padding: EdgeInsets.only(
          left: 18,
          right: widget.trailing == null ? 18 : 12,
        ),
        decoration: BoxDecoration(
          color: AppColors.white.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: borderWidth),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF5B7FB0).withValues(alpha: 0.14),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            SvgPicture.asset(
              widget.iconAsset,
              width: 22,
              height: 22,
              colorFilter: widget.rejected
                  ? const ColorFilter.mode(AppColors.red, BlendMode.srcIn)
                  : null,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                obscureText: widget.obscureText,
                autocorrect: false,
                keyboardType: widget.keyboardType,
                textInputAction: widget.textInputAction,
                autofillHints: widget.autofillHints,
                onSubmitted: widget.onSubmitted,
                cursorColor: _navy,
                style: _montserrat(15, FontWeight.w600, _navy),
                // Every border and fill switched off: the container above
                // draws the field, so the app's input theme must not add
                // its own outline inside it.
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: widget.hint,
                  hintStyle: _montserrat(15, FontWeight.w500, _muted),
                ),
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 8),
              widget.trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// The design's navy pill Log In button, with a press-down and a loading
/// state.
class _LoginButton extends StatefulWidget {
  const _LoginButton({required this.loading, required this.onPressed});

  final bool loading;
  final VoidCallback onPressed;

  @override
  State<_LoginButton> createState() => _LoginButtonState();
}

class _LoginButtonState extends State<_LoginButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !widget.loading;
    final label = _montserrat(20, FontWeight.w700, AppColors.white);

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.loading ? 'Signing in' : 'Log in',
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: () => _setPressed(false),
        onTap: enabled ? widget.onPressed : null,
        child: AnimatedScale(
          scale: _pressed ? 0.98 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 56,
            width: double.infinity,
            decoration: BoxDecoration(
              // Pressing deepens the navy and settles the shadow.
              color: _pressed ? const Color(0xFF071D3D) : _navy,
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: _navy.withValues(alpha: _pressed ? 0.18 : 0.28),
                  blurRadius: _pressed ? 10 : 22,
                  offset: Offset(0, _pressed ? 4 : 10),
                ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: widget.loading
                  ? Row(
                      key: const ValueKey('loading'),
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppColors.white,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text('Signing in…', style: label),
                      ],
                    )
                  : Center(
                      key: const ValueKey('idle'),
                      child: Text('Log In', style: label),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

TextStyle _montserrat(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: 'Montserrat',
  fontSize: size,
  fontWeight: weight,
  color: color,
);

// Login-page palette, from the Figma design.
const _bgTop = Color(0xFFE6F0FC);
const _bgMiddle = Color(0xFFF6F9FE);
const _bgBottom = Color(0xFFDDEAFA);
const _navy = Color(0xFF0B2A55);
const _ink = Color(0xFF1E2E4A);
const _muted = Color(0xFF4A5873);
