import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/scale_button.dart';

// ---------------- CHATBOARD TAB ----------------

/// The dashboard's Chatboard tab: one project thread, a few quick-reply
/// templates and a message composer, as in the Figma frame "Chatboard ·
/// Conversation template".
///
/// There is no chat backend yet: the thread starts from the design's sample
/// conversation and messages sent here live only in memory, for as long as
/// the tab is open. Swap [_sampleThread] and [_send] for real data once the
/// server has a chat API.
class ChatboardPage extends StatefulWidget {
  const ChatboardPage({super.key});

  @override
  State<ChatboardPage> createState() => _ChatboardPageState();
}

/// One message in the thread.
class _Message {
  const _Message({
    required this.text,
    required this.time,
    this.mine = false,
    this.sender,
  });

  final String text;
  final DateTime time;

  /// Sent by the signed-in user (right-hand navy bubble).
  final bool mine;

  /// Who sent an incoming message, shown above or below its bubble.
  final String? sender;
}

/// A reusable reply: a short name and the text it puts in the composer.
typedef _QuickReply = ({String title, String text});

const _quickReplies = <_QuickReply>[
  (title: 'Confirm a time', text: 'That time works for me. See you there.'),
  (title: 'Request an update', text: 'Could you share the latest progress?'),
];

List<_Message> _sampleThread() {
  final today = DateTime.now();
  DateTime at(int h, int m) =>
      DateTime(today.year, today.month, today.day, h, m);
  return [
    _Message(
      text: 'Can we move the site inspection to Thursday at 10 am?',
      time: at(10, 24),
      sender: 'Jordan Lee · Site team',
    ),
    _Message(
      text: 'Thursday at 10 am works for me. See you on site.',
      time: at(10, 26),
      mine: true,
    ),
    _Message(
      text: 'Thanks! I’ll update the calendar.',
      time: at(10, 27),
      sender: 'Jordan',
    ),
  ];
}

class _ChatboardPageState extends State<ChatboardPage> {
  final _messages = _sampleThread();
  final _composer = TextEditingController();
  final _composerFocus = FocusNode();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _composer.dispose();
    _composerFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _useQuickReply(_QuickReply reply) {
    _composer.text = reply.text;
    _composer.selection = TextSelection.collapsed(offset: reply.text.length);
    _composerFocus.requestFocus();
  }

  void _send() {
    final text = _composer.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _messages.add(_Message(text: text, time: DateTime.now(), mine: true));
      _composer.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: AppMotion.medium,
        curve: AppMotion.curve,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      body: Column(
        children: [
          Container(
            color: context.colors.navy,
            child: Column(
              children: [
                SizedBox(height: MediaQuery.of(context).padding.top + 8),
                const AppNavBar(title: 'Chatboard', showBack: false),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: AppSpacing.lg,
              ),
              children: [
                const _ThreadDetails(
                  project: 'Riverside Apartments',
                  subtitle: 'Project team · Site inspection',
                  reference: 'PRJ-024',
                ),
                const SizedBox(height: AppSpacing.lg),
                const _DateDivider(label: 'TODAY'),
                for (final m in _messages) ...[
                  const SizedBox(height: AppSpacing.md),
                  _MessageTile(message: m),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              // The dashboard's Scaffold extends its body under the floating
              // bar and counts the bar in this padding, so this clears it.
              bottomInset + AppSpacing.md,
            ),
            child: Column(
              children: [
                _QuickReplies(replies: _quickReplies, onPick: _useQuickReply),
                const SizedBox(height: AppSpacing.sm),
                _Composer(
                  controller: _composer,
                  focusNode: _composerFocus,
                  onSend: _send,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- THREAD ----------------

/// The white card at the top: project name, who's in the thread, and the
/// project reference.
class _ThreadDetails extends StatelessWidget {
  const _ThreadDetails({
    required this.project,
    required this.subtitle,
    required this.reference,
  });

  final String project;
  final String subtitle;
  final String reference;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      decoration: _cardDecoration(context, AppRadius.lg),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  project,
                  style: context.text.titleMedium!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.colors.heading,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle,
                  style: context.text.bodySmall!.copyWith(
                    color: context.colors.subtle,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          _Pill(
            child: Text(
              reference,
              style: context.mono.labelMedium!.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.subtle,
                letterSpacing: 0.6,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateDivider extends StatelessWidget {
  const _DateDivider({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final rule = Expanded(
      child: Container(height: 1, color: context.colors.border),
    );
    return Row(
      children: [
        rule,
        const SizedBox(width: AppSpacing.sm),
        Text(
          label,
          style: context.mono.labelMedium!.copyWith(
            fontWeight: FontWeight.w600,
            color: context.colors.subtle,
            letterSpacing: 0.6,
            height: 1.3,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        rule,
      ],
    );
  }
}

/// A bubble with its sender and time. Incoming messages sit left in white
/// with the sender's name above; the user's own sit right in navy with a
/// tick. An incoming message's sender is named above its bubble when it has
/// a role ("Jordan Lee · Site team"), otherwise beside the time.
class _MessageTile extends StatelessWidget {
  const _MessageTile({required this.message});

  final _Message message;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final meta = context.text.labelMedium!.copyWith(
      fontWeight: FontWeight.w600,
      color: context.colors.subtle,
      letterSpacing: 0.6,
      height: 1.3,
    );
    final time = DateFormat('h:mm a').format(m.time).toLowerCase();
    final senderOnTop = !m.mine && (m.sender?.contains('·') ?? false);
    final status = m.mine || senderOnTop || m.sender == null
        ? time
        : '${m.sender} · $time';

    return Column(
      crossAxisAlignment: m.mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        if (senderOnTop) ...[
          Text(
            m.sender!,
            style: context.text.labelLarge!.copyWith(
              fontWeight: FontWeight.w600,
              color: context.colors.subtle,
              letterSpacing: 0.6,
              height: 1.3,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 262),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: m.mine
                ? BoxDecoration(
                    color: context.colors.navy,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  )
                : _cardDecoration(context, AppRadius.lg),
            child: Text(
              m.text,
              style: context.text.bodyMedium!.copyWith(
                fontWeight: FontWeight.w400,
                color: m.mine ? AppColors.white : context.colors.text,
                height: 1.3,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(status, style: meta),
            if (m.mine) ...[
              const SizedBox(width: AppSpacing.xs),
              Icon(Icons.check_rounded, size: 12, color: context.colors.subtle),
            ],
          ],
        ),
      ],
    );
  }
}

// ---------------- QUICK REPLIES & COMPOSER ----------------

class _QuickReplies extends StatelessWidget {
  const _QuickReplies({required this.replies, required this.onPick});

  final List<_QuickReply> replies;
  final ValueChanged<_QuickReply> onPick;

  @override
  Widget build(BuildContext context) {
    final subtle = context.colors.subtle;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: _cardDecoration(context, AppRadius.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpacing.xs),
                decoration: BoxDecoration(
                  color: context.colors.light,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  Icons.description_outlined,
                  size: 16,
                  color: context.colors.heading,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Quick replies',
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.colors.heading,
                    height: 1.3,
                  ),
                ),
              ),
              _Pill(
                child: Text(
                  '${replies.length} templates',
                  style: context.text.labelMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: subtle,
                    letterSpacing: 0.6,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
          for (final r in replies) ...[
            const SizedBox(height: AppSpacing.sm),
            Material(
              color: context.colors.light,
              borderRadius: BorderRadius.circular(AppRadius.md),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onPick(r),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.title,
                              style: context.text.labelLarge!.copyWith(
                                fontWeight: FontWeight.w600,
                                color: context.colors.heading,
                                letterSpacing: 0.6,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              r.text,
                              style: context.text.bodySmall!.copyWith(
                                color: subtle,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: context.colors.heading,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: _cardDecoration(context, AppRadius.md),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: 'Add attachment',
            excludeSemantics: true,
            child: ScaleButton(
              // Attachments need the chat API too; nothing to attach to yet.
              onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Attachments are coming next.')),
              ),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.colors.light,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(
                  Icons.add_rounded,
                  size: 20,
                  color: context.colors.heading,
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: context.text.bodySmall!.copyWith(
                color: context.colors.text,
              ),
              decoration: InputDecoration(
                hintText: 'Write a message…',
                hintStyle: context.text.bodySmall!.copyWith(
                  color: context.colors.muted,
                ),
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.md,
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Semantics(
            button: true,
            label: 'Send message',
            excludeSemantics: true,
            child: ScaleButton(
              onTap: onSend,
              child: Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.navy,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: SvgPicture.asset(
                  'assets/images/paper-plane.svg',
                  width: 22,
                  height: 22,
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

class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: context.colors.light,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: child,
    );
  }
}

BoxDecoration _cardDecoration(BuildContext context, double radius) =>
    BoxDecoration(
      color: context.colors.card,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: context.colors.border),
    );
