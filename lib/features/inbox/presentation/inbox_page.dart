import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/theme/app_tokens.dart';
import 'package:q_pro/core/widgets/skeleton.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../../forms/presentation/submission_detail_page.dart';
import '../models/inbox_row.dart';

// ---------------- INBOX SCREEN ----------------

class InboxPage extends StatefulWidget {
  const InboxPage({super.key});

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  bool isLoading = true;
  bool isShowingCachedData = false;
  String? errorMessage;
  List<InboxRow> items = [];

  @override
  void initState() {
    super.initState();
    fetchInbox();
  }

  Future<void> fetchInbox() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await infrive.inbox();

      if (!mounted) return;

      setState(() {
        items = loaded;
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
          ? await infrive.cachedInbox()
          : null;
      if (!mounted) return;
      if (cached != null) {
        setState(() {
          items = cached;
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

  Future<void> openSubmission(InboxRow row) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SubmissionDetailPage(submissionName: row.name),
      ),
    );
    fetchInbox();
  }

  Widget buildRow(InboxRow row) {
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: ListTile(
        leading: const Icon(Icons.assignment_outlined),
        title: Text(row.form),
        subtitle: Text('${row.stage} · ${row.status}'),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        onTap: () => openSubmission(row),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: isLoading ? null : fetchInbox,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (isShowingCachedData) cachedDataBanner(context),
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.medium,
              switchInCurve: AppMotion.curve,
              switchOutCurve: AppMotion.curve,
              child: isLoading
                  ? const SkeletonList(semanticLabel: 'Loading inbox')
                  : errorMessage != null
                  ? ErrorStateView(message: errorMessage!, onRetry: fetchInbox)
                  : items.isEmpty
                  ? const EmptyStateView(
                      icon: Icons.assignment_turned_in_outlined,
                      title: 'Nothing waiting on you',
                      body:
                          'Submissions sent to you for review will '
                          'show up here.',
                    )
                  : RefreshIndicator(
                      onRefresh: fetchInbox,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        itemCount: items.length,
                        itemBuilder: (context, index) => buildRow(items[index]),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
