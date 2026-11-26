import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/theme/app_tokens.dart';
import 'package:q_pro/core/widgets/skeleton.dart';

import '../../../core/network/app_errors.dart';
import '../../../core/network/cache_fallback.dart';
import '../../../core/network/session.dart';
import '../../../core/widgets/cached_data_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../models/submission_row.dart';

// ---------------- LINK FIELD PICKER ----------------

class LinkPickerPage extends StatefulWidget {
  final String formId;
  final String? project;

  const LinkPickerPage({super.key, required this.formId, this.project});

  @override
  State<LinkPickerPage> createState() => _LinkPickerPageState();
}

class _LinkPickerPageState extends State<LinkPickerPage> {
  bool isLoading = true;
  String? errorMessage;
  List<SubmissionRow> rows = [];

  /// Showing the list saved on this phone, not the server's latest.
  bool isShowingCachedData = false;

  /// Page size, matched by the offline download so the saved copy is
  /// found under the same cache key.
  static const _limit = 50;

  @override
  void initState() {
    super.initState();
    fetchRows();
  }

  Future<void> fetchRows() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final loaded = await guard(
        context,
        () => liveOrCached(
          () => infrive.getSubmissions(
            project: widget.project,
            form: widget.formId,
            limit: _limit,
          ),
          () => infrive.cachedSubmissions(
            project: widget.project,
            form: widget.formId,
            limit: _limit,
          ),
        ),
      );

      if (!mounted) return;
      setState(() {
        rows = loaded.value;
        isShowingCachedData = loaded.fromCache;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        return;
      }

      setState(() {
        errorMessage = describeError(error);
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Select submission'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: isLoading ? null : fetchRows,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (isShowingCachedData && !isLoading) cachedDataBanner(context),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return AnimatedSwitcher(
      duration: AppMotion.medium,
      switchInCurve: AppMotion.curve,
      switchOutCurve: AppMotion.curve,
      child: isLoading
          ? const SkeletonList(semanticLabel: 'Loading')
          : errorMessage != null
          ? ErrorStateView(message: errorMessage!, onRetry: fetchRows)
          : rows.isEmpty
          ? const EmptyStateView(
              icon: Icons.link_off_rounded,
              title: 'Nothing to link to',
              body:
                  'This form has no submissions yet, so there is '
                  'nothing to pick.',
            )
          : ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                return ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(row.name),
                  subtitle: Text(row.status),
                  onTap: () => Navigator.of(context).pop(row.name),
                );
              },
            ),
    );
  }
}
