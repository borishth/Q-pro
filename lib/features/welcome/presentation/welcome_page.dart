import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/theme/app_colors.dart';
import '../../home/presentation/dashboard_page.dart';

// ---------------- WELCOME SCREEN ----------------

/// Shown once right after a successful sign-in, before the dashboard: four
/// swipeable cards about Q-Pro — what it is, its technical intelligence,
/// working without signal, and quality monitoring. Next steps through the
/// cards; Get started (or Skip) replaces this screen with the dashboard, so
/// Back from the dashboard never lands here again.
///
/// The look follows the Figma file "Q-Pro Mobile", frames "02 · Welcome
/// 1/4 … 4/4": a blue-washed site photo, a frosted card per slide, white
/// dots and a navy Next pill.
///
/// Only the sign-in screen opens this. A user who is already signed in when
/// the app starts should be sent straight to [DashboardPage].
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key, required this.username});

  /// Display name, shown in the greeting and passed through to the dashboard.
  final String username;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

// The welcome palette, from the design: a fixed look, the same in light and
// dark mode.
const _navy = Color(0xFF0B1F3F); // welcome/blue/navy
const _text = Color(0xFF1E2A45); // welcome/blue/text
const _base = Color(0xFF1D4A86); // behind the photo
const _shadowBlue = Color(0xFF3B6FB5); // soft shadows under tiles and chips

const _backgroundImage = 'assets/images/background.jpeg';
const _icons = 'assets/images/welcome';

const _slideCount = 4;

/// The line under the card, for the slides that have one.
const _taglines = <int, String>{
  0: 'Where Quality Meets Intelligence.',
  2: 'No connectivity. No interruption.',
};

class _WelcomePageState extends State<WelcomePage> {
  final _pages = PageController();
  int _index = 0;

  bool get _isLast => _index == _slideCount - 1;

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

  /// Where the swipe is now, in cards (1.5 = halfway from card 2 to 3).
  double _currentPage() => _pages.hasClients && _pages.position.haveDimensions
      ? (_pages.page ?? _index.toDouble())
      : _index.toDouble();

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Dark icons on the light top of the page; light ones on the deep blue
      // at the bottom.
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Color(0xFF2E5E9C),
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: _base,
        body: Stack(
          children: [
            const Positioned.fill(child: _Backdrop()),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // The greeting belongs to the first card only: it fades
                    // and folds away as the user swipes to the second, giving
                    // the other cards the room. Skip stays until the end.
                    AnimatedBuilder(
                      animation: _pages,
                      builder: (context, _) {
                        final shown = 1 - _currentPage().clamp(0.0, 1.0);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _TopBar(showSkip: !_isLast, onSkip: _finish),
                            ClipRect(
                              child: Align(
                                alignment: Alignment.topLeft,
                                heightFactor: shown,
                                child: Opacity(
                                  opacity: shown,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 16),
                                    child: _Greeting(username: widget.username),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: PageView.builder(
                        controller: _pages,
                        itemCount: _slideCount,
                        // Cards swing out along the wheel, so they must not be
                        // cut off at the edge.
                        clipBehavior: Clip.none,
                        onPageChanged: (i) => setState(() => _index = i),
                        itemBuilder: (context, i) => AnimatedBuilder(
                          animation: _pages,
                          builder: (context, child) => _WheelTurn(
                            offset: i - _currentPage(),
                            child: child!,
                          ),
                          child: switch (i) {
                            0 => const _AboutSlide(),
                            1 => const _FeaturesSlide(),
                            2 => const _OfflineSlide(),
                            _ => const _MonitoringSlide(),
                          },
                        ),
                      ),
                    ),
                    // The tagline of the slide in view, fading with the
                    // swipe. Its line is always reserved so the cards don't
                    // jump in height from slide to slide.
                    AnimatedBuilder(
                      animation: _pages,
                      builder: (context, _) => _Tagline(page: _currentPage()),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _Dots(
                        count: _slideCount,
                        index: _index,
                        onTap: _goTo,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _NextBar(
                      index: _index,
                      count: _slideCount,
                      label: _isLast ? 'Get started' : 'Next',
                      onPressed: _next,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- BACKGROUND ----------------

/// The site photo washed in brand blue, under a light-to-deep gradient, as
/// in the design: the photo's colour is replaced by blue (a "colour" blend),
/// it is lightened the way the design's image adjustments lift it, and the
/// gradient fades it to near-white at the top and deep blue at the bottom.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  /// Approximates the design's image adjustments (exposure +0.15, shadows
  /// and highlights +0.2, colour drained): brightness lifted and the darks
  /// raised. Colour itself doesn't matter here: the blend below replaces it.
  static const _lift = ColorFilter.matrix([
    0.85, 0, 0, 0, 34, //
    0, 0.85, 0, 0, 34, //
    0, 0, 0.85, 0, 34, //
    0, 0, 0, 1, 0, //
  ]);

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: _base),
          ColorFiltered(
            colorFilter: const ColorFilter.mode(
              Color(0xD93F7FD0), // rgba(63,127,208,0.85)
              BlendMode.color,
            ),
            child: ColorFiltered(
              colorFilter: _lift,
              child: Image.asset(_backgroundImage, fit: BoxFit.cover),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xF5EEF6FF), // rgba(238,246,255,0.96)
                  Color(0xC7D3E6FA), // rgba(211,230,250,0.78)
                  Color(0x4086B4E6), // rgba(134,180,230,0.25)
                  Color(0x731B57A3), // rgba(27,87,163,0.45)
                ],
                stops: [0.0, 0.40, 0.68, 1.0],
              ),
            ),
          ),
        ],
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
  const _TopBar({required this.showSkip, required this.onSkip});

  final bool showSkip;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset('assets/images/app_icon.png', fit: BoxFit.cover),
          ),
          const Spacer(),
          if (showSkip)
            TextButton(
              onPressed: onSkip,
              style: TextButton.styleFrom(
                foregroundColor: _navy,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text('Skip', style: _sora(13, FontWeight.w600, _navy)),
            ),
        ],
      ),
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
          style: _mono(11, FontWeight.w600, _navy).copyWith(letterSpacing: 3),
        ),
        const SizedBox(height: 2),
        Text(
          username,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _sora(22, FontWeight.w800, _navy),
        ),
      ],
    );
  }
}

// ---------------- CARD ----------------

/// The frosted card every slide shares: icon tile and badge, title, then the
/// slide's own content. Sized to its content, and scrolling inside when a
/// small phone can't fit it.
class _Slide extends StatelessWidget {
  const _Slide({
    required this.icon,
    required this.badge,
    required this.title,
    required this.child,
  });

  /// SVG file name in [_icons], drawn 26 x 26 in the tile.
  final String icon;
  final String badge;
  final String title;
  final Widget child;

  static const _radius = BorderRadius.all(Radius.circular(32));

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: _radius,
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF2A5C9E).withValues(alpha: 0.18),
              blurRadius: 40,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: _radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 5.5, sigmaY: 5.5),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF2F8FF).withValues(alpha: 0.58),
                borderRadius: _radius,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.9),
                  width: 1.5,
                ),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SlideHeader(icon: icon, badge: badge),
                    const SizedBox(height: 14),
                    Text(
                      title,
                      style: _sora(
                        23,
                        FontWeight.w800,
                        _navy,
                      ).copyWith(height: 1.18),
                    ),
                    const SizedBox(height: 10),
                    child,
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

class _SlideHeader extends StatelessWidget {
  const _SlideHeader({required this.icon, required this.badge});

  final String icon;
  final String badge;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.8)),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFD9EAFB), Color(0xFF9EC4EE)],
              stops: [0.0, 0.714],
            ),
            boxShadow: [
              BoxShadow(
                color: _shadowBlue.withValues(alpha: 0.22),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: _svg(icon, 26),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
              boxShadow: [
                BoxShadow(
                  color: _shadowBlue.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Text(
              badge,
              style: _mono(
                10.5,
                FontWeight.w700,
                _navy,
              ).copyWith(letterSpacing: 0.63, height: 1.25),
            ),
          ),
        ),
      ],
    );
  }
}

/// A slide's opening paragraph.
class _Intro extends StatelessWidget {
  const _Intro(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: _sora(13, FontWeight.w400, _text).copyWith(height: 1.42),
    );
  }
}

// ---------------- CARD 1: ABOUT ----------------

class _AboutSlide extends StatelessWidget {
  const _AboutSlide();

  @override
  Widget build(BuildContext context) {
    return const _Slide(
      icon: 'qp-verified',
      badge: 'INTELLIGENT QUALITY MANAGEMENT',
      title: 'Quality Management.\nReimagined.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Intro(
            'Q-Pro integrates construction quality inspection, monitoring, '
            'technical knowledge and AI-assisted guidance within a unified '
            'digital platform.',
          ),
          SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _IconChip(
                  icon: 'qp-clipboard-check',
                  label: 'Smart Inspections',
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                child: _IconChip(icon: 'chip-ai', label: 'AI Assistance'),
              ),
            ],
          ),
          SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _IconChip(
                  icon: 'chip-knowledge',
                  label: 'Knowledge Base',
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                child: _IconChip(
                  icon: 'chip-monitoring',
                  label: 'Quality Monitoring',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IconChip extends StatelessWidget {
  const _IconChip({required this.icon, required this.label});

  final String icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.95)),
        boxShadow: [
          BoxShadow(
            color: _shadowBlue.withValues(alpha: 0.1),
            blurRadius: 5,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          _svg(icon, 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: _sora(12.5, FontWeight.w600, _navy).copyWith(height: 1.2),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- CARD 2: TECHNICAL INTELLIGENCE ----------------

class _FeaturesSlide extends StatelessWidget {
  const _FeaturesSlide();

  @override
  Widget build(BuildContext context) {
    return const _Slide(
      icon: 'qp-ai-chip',
      badge: 'AI-POWERED TECHNICAL INTELLIGENCE',
      title: 'Knowledge Meets\nIntelligence.',
      child: _FeatureList(
        intro:
            'Access relevant technical standards and specifications through '
            'an integrated knowledge base. AI-assisted guidance supports '
            'standards-based inspections and informed assessments.',
        rows: [
          (
            'qp-book',
            'Standards-Based Guidance',
            'Refer to applicable quality requirements.',
          ),
          (
            'qp-sparkle',
            'AI-Assisted Assessments',
            'Support informed inspection decisions.',
          ),
          (
            'qp-layers',
            'Technical References',
            'Access relevant technical knowledge.',
          ),
          (
            'qp-clipboard-check-20',
            'Intelligent Checklists',
            'Conduct structured quality assessments.',
          ),
        ],
      ),
    );
  }
}

// ---------------- CARD 3: OFFLINE ----------------

class _OfflineSlide extends StatelessWidget {
  const _OfflineSlide();

  @override
  Widget build(BuildContext context) {
    return const _Slide(
      icon: 'qp-wifi-off',
      badge: 'UNINTERRUPTED FIELD OPERATIONS',
      title: 'Inspect Anywhere.\nNo Internet Required.',
      child: _FeatureList(
        intro:
            'Conduct construction quality inspections on site without an '
            'active internet connection.',
        rows: [
          (
            'qp-clipboard-check-20',
            'Offline Inspections',
            'Complete quality inspections without internet connectivity.',
          ),
          (
            'qp-camera',
            'Digital Documentation',
            'Record observations, photographs and signatures offline.',
          ),
          (
            'qp-database',
            'Local Data Storage',
            'Save records and resume incomplete assessments.',
          ),
          (
            'qp-sync',
            'Automatic Synchronisation',
            'Synchronise inspection data upon reconnection.',
          ),
        ],
      ),
    );
  }
}

// ---------------- CARD 4: QUALITY MONITORING ----------------

class _MonitoringSlide extends StatelessWidget {
  const _MonitoringSlide();

  @override
  Widget build(BuildContext context) {
    return const _Slide(
      icon: 'qp-bar-chart',
      badge: 'INTEGRATED QUALITY MONITORING',
      title: 'Complete Visibility.\nBetter Decisions.',
      child: _FeatureList(
        intro:
            'Monitor inspection progress, review quality performance, manage '
            'approval workflows and track corrective actions through a '
            'centralised platform.',
        rows: [
          (
            'qp-line-chart',
            'Live Analytics',
            'Track inspection progress and submission status.',
          ),
          (
            'qp-shield-check',
            'Quality Assessment',
            'Review documented inspection findings.',
          ),
          (
            'qp-approval',
            'Approval Management',
            'Manage reviews and corrective actions.',
          ),
          (
            'qp-layers',
            'Traceable Records',
            'Maintain an accountable inspection history.',
          ),
        ],
      ),
    );
  }
}

/// A paragraph, then rows of (icon, title, description).
class _FeatureList extends StatelessWidget {
  const _FeatureList({required this.intro, required this.rows});

  final String intro;
  final List<(String, String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Intro(intro),
        const SizedBox(height: 12),
        for (final (icon, title, body) in rows)
          _FeatureRow(icon: icon, title: title, body: body),
      ],
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.body,
  });

  final String icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.95)),
              boxShadow: [
                BoxShadow(
                  color: _shadowBlue.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: _svg(icon, 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: _sora(
                    14.5,
                    FontWeight.w700,
                    _navy,
                  ).copyWith(height: 1.25),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: _sora(
                    12.5,
                    FontWeight.w400,
                    _text,
                  ).copyWith(height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- TAGLINE, DOTS & BUTTON ----------------

class _Tagline extends StatelessWidget {
  const _Tagline({required this.page});

  /// The swipe position, in cards.
  final double page;

  @override
  Widget build(BuildContext context) {
    final nearest = page.round().clamp(0, _slideCount - 1);
    final text = _taglines[nearest];
    // Full strength on its own slide, gone halfway to the next.
    final opacity = (1 - (page - nearest).abs() * 2).clamp(0.0, 1.0);

    return SizedBox(
      height: 24,
      child: text == null
          ? null
          : Opacity(
              opacity: opacity,
              child: Center(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _sora(15, FontWeight.w600, Colors.white).copyWith(
                    shadows: [
                      Shadow(
                        color: const Color(0xFF0B2A5E).withValues(alpha: 0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index, required this.onTap});

  final int count;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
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
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.45),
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

/// "02 / 04" on the left and the navy Next pill on the right. On the last
/// card the pill reads "Get started" and leads into the app.
class _NextBar extends StatelessWidget {
  const _NextBar({
    required this.index,
    required this.count,
    required this.label,
    required this.onPressed,
  });

  final int index;
  final int count;
  final String label;
  final VoidCallback onPressed;

  static const _pill = StadiumBorder();

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    return SizedBox(
      height: 60,
      child: Row(
        children: [
          Text(
            '${two(index + 1)} / ${two(count)}',
            style: _mono(18, FontWeight.w700, Colors.white),
          ),
          const Spacer(),
          Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            child: Container(
              height: 60,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: const LinearGradient(
                  colors: [Color(0xFF0C3470), Color(0xFF1D5BA8)],
                ),
                border: Border.all(
                  color: const Color(0xFF8DB8EA).withValues(alpha: 0.7),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0B2A5E).withValues(alpha: 0.35),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              // The design's soft inner highlight along the top edge.
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0xFF9CC6F5).withValues(alpha: 0.55),
                    const Color(0xFF9CC6F5).withValues(alpha: 0),
                  ],
                  stops: const [0.0, 0.08],
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                shape: _pill,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onPressed,
                  customBorder: _pill,
                  splashColor: Colors.white.withValues(alpha: 0.12),
                  highlightColor: Colors.white.withValues(alpha: 0.06),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 26, right: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedSwitcher(
                          duration: AppMotion.medium,
                          child: Text(
                            label,
                            key: ValueKey(label),
                            style: _sora(18, FontWeight.w800, Colors.white),
                          ),
                        ),
                        const SizedBox(width: 14),
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: _svg('arrow-forward-rounded', 24),
                          ),
                        ),
                      ],
                    ),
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

// ---------------- HELPERS ----------------

Widget _svg(String name, double size) =>
    SvgPicture.asset('$_icons/$name.svg', width: size, height: size);

TextStyle _sora(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: AppTheme.fontSans, // Sora
  fontSize: size,
  fontWeight: weight,
  color: color,
);

TextStyle _mono(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: 'IBMPlexMono',
  fontSize: size,
  fontWeight: weight,
  color: color,
);
