import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/theme/app_colors.dart';

import '../../home/presentation/dashboard_page.dart';

// ---------------- WELCOME SCREEN ----------------

/// Shown once right after a successful sign-in, before the dashboard: four
/// swipeable cards about Q-Pro — what it is, what it does, how it works
/// without signal, and the path from site to sign-off. Each card has its own
/// background, and the colours blend as the user swipes. Next steps through
/// the cards; Get started (or Skip) replaces this screen with the dashboard,
/// so Back from the dashboard never lands here again.
///
/// Only the sign-in screen opens this. A user who is already signed in when
/// the app starts should be sent straight to [DashboardPage].
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key, required this.username});

  /// Display name, passed through to the dashboard.
  final String username;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

// The welcome palette: a fixed brand look, the same in light and dark mode.
const _ink = Color(0xFF1F1D20); // near-black
const _charcoal = Color(0xFF3E3D38); // dark charcoal
const _rust = Color(0xFF803E2F); // rust red
const _taupe = Color(0xFFA79986); // taupe
const _brown = Color(0xFF3E2522); // dark brown
const _mocha = Color(0xFF8C6E63); // mocha
const _tan = Color(0xFFD3A376); // tan
const _peach = Color(0xFFFFE0B2); // peach cream
const _cream = Color(0xFFFFF2DF); // light cream
const _card = Color(0xFFCCD0CF); // light grey: the text containers

// The photo behind all four cards, and how strongly each card's colours
// cover it (0 = photo only, 1 = colour only). The bottom is darker so the
// buttons and dots stay readable over the buildings.
const _backgroundImage = 'assets/images/background.jpeg';
const _tintTop = 0.55;
const _tintBottom = 0.80;

// Text sizes on the cards, one step up from the app's defaults so they read
// easily on site. Change these to resize all four cards at once.
const _titleSize = 26.0; // card title
const _bodySize = 16.0; // card 1 paragraphs
const _itemTitleSize = 17.0; // feature and step titles
const _itemBodySize = 15.0; // feature and step descriptions
const _chipSize = 15.0; // chips on card 1

/// One card's colours: its background gradient and its accent.
class _SlideTheme {
  const _SlideTheme(this.top, this.bottom, this.accent);
  final Color top;
  final Color bottom;
  final Color accent;
}

const _themes = [
  _SlideTheme(_charcoal, _ink, _rust), // About
  _SlideTheme(_rust, _brown, _brown), // What you can do
  _SlideTheme(_mocha, _brown, _mocha), // Works anywhere
  _SlideTheme(_ink, _rust, _rust), // From site to sign-off
];

class _WelcomePageState extends State<WelcomePage> {
  final _pages = PageController();
  int _index = 0;

  static final _count = _themes.length;
  bool get _isLast => _index == _count - 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Decode the photo up front so it doesn't pop in after the first frame.
    precacheImage(const AssetImage(_backgroundImage), context);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _finish() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => DashboardPage(username: widget.username),
      ),
    );
  }

  void _goTo(int page) => _pages.animateToPage(
    page,
    duration: AppMotion.slow,
    curve: Curves.easeOutCubic,
  );

  void _next() => _isLast ? _finish() : _goTo(_index + 1);

  /// The background between two cards while swiping: each colour is blended
  /// by how far the swipe has gone, so it changes with the finger.
  _SlideTheme _themeAt(double page) {
    final p = page.clamp(0, _count - 1).toDouble();
    final a = _themes[p.floor()];
    final b = _themes[math.min(p.floor() + 1, _count - 1)];
    final t = p - p.floor();
    return _SlideTheme(
      Color.lerp(a.top, b.top, t)!,
      Color.lerp(a.bottom, b.bottom, t)!,
      Color.lerp(a.accent, b.accent, t)!,
    );
  }

  /// Where the swipe is now, in cards (1.5 = halfway from card 2 to 3).
  double _currentPage() => _pages.hasClients && _pages.position.haveDimensions
      ? (_pages.page ?? _index.toDouble())
      : _index.toDouble();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pages,
      builder: (context, child) {
        final page = _pages.hasClients && _pages.position.haveDimensions
            ? (_pages.page ?? _index.toDouble())
            : _index.toDouble();
        final theme = _themeAt(page);
        // The site photo sits at the back; each card's colour gradient is
        // laid over it partly see-through, so the photo shows through and
        // the colours still blend as the user swipes.
        return Scaffold(
          backgroundColor: theme.bottom,
          body: DecoratedBox(
            decoration: const BoxDecoration(
              image: DecorationImage(
                image: AssetImage(_backgroundImage),
                fit: BoxFit.cover,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    theme.top.withValues(alpha: _tintTop),
                    theme.bottom.withValues(alpha: _tintBottom),
                  ],
                ),
              ),
              child: child,
            ),
          ),
        );
      },
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The logo, name and greeting belong to the first card only:
              // they fade and fold away as the user swipes to the second,
              // giving the other cards the room. Skip stays until the end.
              AnimatedBuilder(
                animation: _pages,
                builder: (context, _) {
                  final shown = 1 - _currentPage().clamp(0.0, 1.0);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TopBar(
                        showSkip: !_isLast,
                        onSkip: _finish,
                        brandOpacity: shown,
                      ),
                      ClipRect(
                        child: Align(
                          alignment: Alignment.topLeft,
                          heightFactor: shown,
                          child: Opacity(
                            opacity: shown,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                top: AppSpacing.lg,
                              ),
                              child: _Greeting(username: widget.username),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              Expanded(
                child: PageView.builder(
                  controller: _pages,
                  itemCount: _count,
                  // Cards swing out along the wheel and pass over the dots
                  // on the way, so they must not be cut off at the edge.
                  clipBehavior: Clip.none,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (context, i) => AnimatedBuilder(
                    animation: _pages,
                    builder: (context, child) {
                      final page =
                          _pages.hasClients && _pages.position.haveDimensions
                          ? (_pages.page ?? _index.toDouble())
                          : _index.toDouble();
                      return _WheelTurn(offset: i - page, child: child!);
                    },
                    child: switch (i) {
                      0 => _AboutSlide(accent: _themes[0].accent),
                      1 => _FeaturesSlide(accent: _themes[1].accent),
                      2 => _OfflineSlide(accent: _themes[2].accent),
                      _ => _StepsSlide(accent: _themes[3].accent),
                    },
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              _Dots(count: _count, index: _index, onTap: _goTo),
              const SizedBox(height: AppSpacing.lg),
              AnimatedSwitcher(
                duration: AppMotion.medium,
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.96, end: 1.0).animate(animation),
                    child: child,
                  ),
                ),
                child: _isLast
                    ? _GetStartedButton(
                        key: const ValueKey('get-started'),
                        onPressed: _finish,
                      )
                    : _NextBar(
                        key: const ValueKey('next'),
                        index: _index,
                        count: _count,
                        onPressed: _next,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- WHEEL TRANSITION ----------------

/// Moves a card as if it sat on a big wheel turning below the screen. At
/// [offset] 0 the card is upright in place; as the user swipes towards the
/// next card the current one (offset going to -1) swings away to the lower
/// left along the wheel's rim, tilting as it goes, while the next one
/// (offset coming from +1) rises from the lower right into place. Driven by
/// the swipe itself, so it follows the finger.
///
/// With the system's "remove animations" setting on, cards slide plainly.
class _WheelTurn extends StatelessWidget {
  const _WheelTurn({required this.offset, required this.child});

  /// This card's position relative to the one in view: 0 in view, -1 one
  /// card back, +1 one card ahead (fractions while swiping).
  final double offset;
  final Widget child;

  /// How far one card's worth of swipe turns the wheel (~52°).
  static const _anglePerCard = 0.9;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final d = offset.clamp(-1.5, 1.5);
        // The wheel's centre sits this far below the card's centre, big
        // enough that one card's turn carries a card fully off screen.
        final radius = width * 1.3;
        final distance = d.abs().clamp(0.0, 1.0);

        // The page view already slides each card sideways by a card width
        // per page; undo that, so the only motion is the turn of the wheel.
        return Transform.translate(
          offset: Offset(-d * width, 0),
          child: Transform(
            origin: Offset(width / 2, height / 2 + radius),
            transform: Matrix4.rotationZ(d * _anglePerCard),
            child: Transform.scale(
              scale: 1 - 0.08 * distance,
              child: Opacity(opacity: 1 - 0.35 * distance, child: child),
            ),
          ),
        );
      },
    );
  }
}

// ---------------- HEADER ----------------

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.showSkip,
    required this.onSkip,
    required this.brandOpacity,
  });

  final bool showSkip;
  final VoidCallback onSkip;

  /// 1 on the first card, fading to 0 on the way to the second.
  final double brandOpacity;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Opacity(
          opacity: brandOpacity,
          // The logo tile alone: the mark already reads as the brand, so
          // the wordmark beside it only repeated it.
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            clipBehavior: Clip.antiAlias,
            // The trimmed logo, so it fills the tile instead of floating in
            // logo.png's wide white margins.
            child: Image.asset('assets/images/app_icon.png', fit: BoxFit.cover),
          ),
        ),
        const Spacer(),
        if (showSkip)
          TextButton(
            onPressed: onSkip,
            style: TextButton.styleFrom(
              foregroundColor: _cream.withValues(alpha: 0.85),
            ),
            child: const Text('Skip'),
          ),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.username});

  final String username;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'WELCOME,',
          style: context.mono.labelLarge!.copyWith(
            color: _peach.withValues(alpha: 0.8),
            letterSpacing: 3,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          username,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.text.headlineSmall!.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

// ---------------- CARD ----------------

/// The #CCD0CF container every card shares: icon tile, badge, title, then the
/// card's own content. Fills the space down to the dots and scrolls on small
/// phones rather than overflowing.
class _Slide extends StatelessWidget {
  const _Slide({
    required this.icon,
    required this.badge,
    required this.title,
    required this.accent,
    required this.child,
  });

  final IconData icon;
  final String badge;
  final String title;
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Sized to its content (no empty grey area under short cards), and
    // scrolling inside when a small phone can't fit it.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 30,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(accent, Colors.white, 0.15)!,
                            accent,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.35),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Icon(icon, color: Colors.white, size: 26),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _cream,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _tan.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Text(
                          badge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.mono.labelLarge!.copyWith(
                            color: _brown,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  style: context.text.headlineSmall!.copyWith(
                    color: _ink,
                    fontSize: _titleSize,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 14),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

TextStyle _body(BuildContext context) => context.text.bodyLarge!.copyWith(
  color: _charcoal,
  fontSize: _bodySize,
  height: 1.5,
);

// ---------------- CARD 1: ABOUT ----------------

class _AboutSlide extends StatelessWidget {
  const _AboutSlide({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    final body = _body(context);
    final strong = body.copyWith(color: _ink, fontWeight: FontWeight.w700);
    return _Slide(
      icon: Icons.verified_rounded,
      badge: 'QC PLATFORM',
      title: 'About Q-Pro',
      accent: accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              style: body,
              children: [
                TextSpan(text: 'Q-Pro', style: strong),
                const TextSpan(text: ' turns '),
                TextSpan(text: 'site inspections', style: strong),
                const TextSpan(text: ' and '),
                TextSpan(text: 'quality checks', style: strong),
                const TextSpan(
                  text: ' on construction projects into simple digital forms.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              style: body,
              children: [
                const TextSpan(
                  text:
                      'Inspectors, engineers and managers work from one app, '
                      'and every result is ',
                ),
                TextSpan(
                  text: 'on record',
                  style: strong.copyWith(color: accent),
                ),
                const TextSpan(text: '.'),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Chip('Works offline'),
              _Chip('Photo proof'),
              _Chip('Approvals'),
              _Chip('Live analytics'),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------- CARD 2: WHAT YOU CAN DO ----------------

class _FeaturesSlide extends StatelessWidget {
  const _FeaturesSlide({required this.accent});

  final Color accent;

  static const _features = [
    (
      Icons.checklist_rounded,
      'Sectioned checklists',
      'Forms split into sections A, B, C… with required fields marked.',
    ),
    (
      Icons.photo_camera_outlined,
      'Photo evidence',
      'Up to 5 location-stamped photos per question, plus signatures.',
    ),
    (
      Icons.fact_check_outlined,
      'Approval workflow',
      'Approvers rate the work, approve it or send it back for rework.',
    ),
    (
      Icons.insights_rounded,
      'Live analytics',
      'See every form as Available, In Progress or Approval.',
    ),
    (
      Icons.notifications_none_rounded,
      'Alerts & inbox',
      'Know the moment something needs your action.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return _Slide(
      icon: Icons.task_alt_rounded,
      badge: 'WHAT YOU CAN DO',
      title: 'Inspect, document, approve',
      accent: accent,
      child: Column(
        children: [
          for (final f in _features)
            _FeatureRow(icon: f.$1, title: f.$2, body: f.$3, accent: accent),
        ],
      ),
    );
  }
}

// ---------------- CARD 3: WORKS ANYWHERE ----------------

class _OfflineSlide extends StatelessWidget {
  const _OfflineSlide({required this.accent});

  final Color accent;

  static const _points = [
    (
      Icons.cloud_off_rounded,
      'Fill forms offline',
      'Forms open and save even with no signal on site.',
    ),
    (
      Icons.save_outlined,
      'Pick up where you left',
      'A half-filled form stays on your phone as a draft.',
    ),
    (
      Icons.sync_rounded,
      'Syncs by itself',
      'Photos and submissions send themselves once you are back online.',
    ),
    (
      Icons.info_outline_rounded,
      'Always know the status',
      'Drafts shows what is waiting, and why if anything failed.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return _Slide(
      icon: Icons.signal_wifi_off_rounded,
      badge: 'WORKS ANYWHERE',
      title: 'No signal? No problem',
      accent: accent,
      child: Column(
        children: [
          for (final p in _points)
            _FeatureRow(icon: p.$1, title: p.$2, body: p.$3, accent: accent),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.body,
    required this.accent,
  });

  final IconData icon;
  final String title;
  final String body;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 20, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: context.text.titleSmall!.copyWith(
                    color: _ink,
                    fontSize: _itemTitleSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: context.text.bodyMedium!.copyWith(
                    color: _charcoal,
                    fontSize: _itemBodySize,
                    height: 1.4,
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

// ---------------- CARD 4: FROM SITE TO SIGN-OFF ----------------

class _StepsSlide extends StatelessWidget {
  const _StepsSlide({required this.accent});

  final Color accent;

  static const _steps = [
    ('Open a project', 'Pick the project and the folder you are inspecting.'),
    ('Fill the checklist', 'Answer each section, add photos and sign off.'),
    ('Submit for approval', 'It goes straight to the right approver.'),
    (
      'Track the result',
      'Follow it under Approval and get an alert on the decision.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return _Slide(
      icon: Icons.route_rounded,
      badge: 'HOW IT WORKS',
      title: 'From site to sign-off',
      accent: accent,
      child: Column(
        children: [
          for (var i = 0; i < _steps.length; i++)
            _StepRow(
              number: i + 1,
              title: _steps[i].$1,
              body: _steps[i].$2,
              accent: accent,
              isLast: i == _steps.length - 1,
            ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.number,
    required this.title,
    required this.body,
    required this.accent,
    required this.isLast,
  });

  final int number;
  final String title;
  final String body;
  final Color accent;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$number',
                  style: context.mono.labelLarge!.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: _taupe.withValues(alpha: 0.7),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 4, bottom: isLast ? 0 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.text.titleSmall!.copyWith(
                      color: _ink,
                      fontSize: _itemTitleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    body,
                    style: context.text.bodyMedium!.copyWith(
                      color: _charcoal,
                      fontSize: _itemBodySize,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: _cream,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _tan.withValues(alpha: 0.6)),
      ),
      child: Text(
        label,
        style: context.text.bodyMedium!.copyWith(
          color: _brown,
          fontSize: _chipSize,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

// ---------------- DOTS & BUTTONS ----------------

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index, required this.onTap});

  final int count;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          GestureDetector(
            onTap: () => onTap(i),
            behavior: HitTestBehavior.opaque,
            child: Semantics(
              button: true,
              label: 'Card ${i + 1} of $count',
              selected: i == index,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: AnimatedContainer(
                  duration: AppMotion.medium,
                  curve: Curves.easeOutCubic,
                  width: i == index ? 28 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: i == index
                        ? _peach
                        : Colors.white.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Cards before the last: "02 / 04" on the left, and a peach Next pill with
/// its arrow in a dark-brown badge.
class _NextBar extends StatelessWidget {
  const _NextBar({
    super.key,
    required this.index,
    required this.count,
    required this.onPressed,
  });

  final int index;
  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    return SizedBox(
      height: 60,
      child: Row(
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: two(index + 1),
                  style: context.mono.titleMedium!.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TextSpan(
                  text: ' / ${two(count)}',
                  style: context.mono.titleMedium!.copyWith(
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          Semantics(
            button: true,
            label: 'Next',
            excludeSemantics: true,
            child: Material(
              color: _peach,
              elevation: 0,
              shape: const StadiumBorder(),
              shadowColor: _peach,
              child: InkWell(
                onTap: onPressed,
                customBorder: const StadiumBorder(),
                child: Container(
                  height: 60,
                  padding: const EdgeInsets.only(left: 26, right: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: _peach.withValues(alpha: 0.25),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Next',
                        style: context.text.titleMedium!.copyWith(
                          color: _brown,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                          color: _brown,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.arrow_forward_rounded,
                          color: _peach,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The last card's button: full width, a warm rust-to-tan gradient, and a
/// forward arrow in a soft badge — it leads on into the app, so it points
/// the same way as Next while the gradient and full width mark it as the
/// end of the tour.
class _GetStartedButton extends StatelessWidget {
  const _GetStartedButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Get started',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(colors: [_rust, _tan]),
          boxShadow: [
            BoxShadow(
              color: _rust.withValues(alpha: 0.45),
              blurRadius: 22,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              height: 60,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Get started',
                    style: context.text.titleMedium!.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.22),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
