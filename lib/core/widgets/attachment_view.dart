import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:q_pro/core/theme/app_theme.dart';

import '../network/file_urls.dart';
import '../network/session.dart';
import '../theme/app_colors.dart';

/// Thumbnail for one image attachment; tapping opens it full screen. Used
/// wherever a saved answer is shown read-only — an approver reviewing a
/// site photo needs to actually see it, not read its URL.
class AttachmentImage extends StatelessWidget {
  const AttachmentImage({super.key, required this.url, this.size = 110});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => _AttachmentViewerPage(url: url)),
      ),
      child: Container(
        height: size,
        width: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: context.colors.light,
          border: Border.all(color: context.colors.border),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Image.network(
          absoluteFileUrl(url, stream: true),
          headers: sdk.api.requestHeaders,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Center(
            child: Icon(
              Icons.broken_image_outlined,
              size: 26,
              color: context.colors.slate,
            ),
          ),
        ),
      ),
    );
  }
}

/// One non-image attachment: paperclip + the original filename. Tapping
/// it opens the file in whatever the phone uses for that type -- its PDF
/// reader, say.
///
/// The bytes are fetched here rather than handed to the system as a link,
/// because the download endpoint wants the session's headers and nothing
/// outside the app carries them: an external viewer handed the URL would
/// be refused. So it downloads with [sdk.api.requestHeaders], writes the
/// file to the cache directory under its real name, and asks the OS to
/// open that.
class AttachmentFileRow extends StatefulWidget {
  const AttachmentFileRow({super.key, required this.url, this.note});

  final String url;

  /// Why the file couldn't be shown as a picture, under its name.
  final String? note;

  @override
  State<AttachmentFileRow> createState() => _AttachmentFileRowState();
}

class _AttachmentFileRowState extends State<AttachmentFileRow> {
  bool _opening = false;
  String? _failure;

  Future<void> _open() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failure = null;
    });
    try {
      final response = await http.get(
        Uri.parse(absoluteFileUrl(widget.url, stream: true)),
        headers: sdk.api.requestHeaders,
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final dir = await getTemporaryDirectory();
      // Under its real name: the viewer that opens it shows that name,
      // and some pick their handler from the extension.
      final file = File('${dir.path}/${fileNameFromUrl(widget.url)}');
      await file.writeAsBytes(response.bodyBytes);
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) {
        throw HttpException(result.message);
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _failure = error is SocketException
            ? "Couldn't open: no connection"
            : "Couldn't open this file",
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final note = _failure ?? widget.note;
    return InkWell(
      onTap: _open,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: context.colors.light,
          border: Border.all(color: context.colors.border),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Row(
          children: [
            Icon(Icons.attach_file, size: 16, color: context.colors.ink),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    fileNameFromUrl(widget.url),
                    style: context.text.bodyMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (note != null)
                    Text(
                      note,
                      style: context.text.bodySmall!.copyWith(
                        color: AppColors.red,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (_opening)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                Icons.open_in_new_rounded,
                size: 16,
                color: context.colors.muted,
              ),
          ],
        ),
      ),
    );
  }
}

/// One attachment of a File question, shown as what it is: a photo as a
/// thumbnail (tap for full screen), anything else as a file row. When the
/// link carries no file name (older uploads), it is tried as a picture and
/// falls back to the row if it isn't one.
///
/// [rowWidth] sizes the file row, so tiles can sit together in a [Wrap].
class AttachmentTile extends StatelessWidget {
  const AttachmentTile({
    super.key,
    required this.url,
    required this.rowWidth,
    this.size = 110,
  });

  final String url;
  final double rowWidth;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget row([String? note]) => SizedBox(
      width: rowWidth,
      child: AttachmentFileRow(url: url, note: note),
    );

    return switch (isImageUrl(url)) {
      true => AttachmentImage(url: url, size: size),
      false => row(),
      null => Image.network(
        absoluteFileUrl(url, stream: true),
        headers: sdk.api.requestHeaders,
        fit: BoxFit.cover,
        width: size,
        height: size,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          // Until the first frame decodes, hold the thumbnail's place.
          final loaded = frame != null || wasSynchronouslyLoaded;
          return GestureDetector(
            onTap: loaded
                ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => _AttachmentViewerPage(url: url),
                    ),
                  )
                : null,
            child: Container(
              height: size,
              width: size,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: context.colors.light,
                border: Border.all(color: context.colors.border),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: loaded
                  ? child
                  : const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            ),
          );
        },
        // The server refused the file, or it isn't a picture (a PDF, a
        // document): show it as a file, saying which.
        errorBuilder: (_, error, _) => row(attachmentLoadProblem(error)),
      ),
    };
  }
}

/// Why an attachment couldn't be loaded as a picture, in plain words, or
/// null when it loaded fine but simply isn't a picture (a PDF, a document).
String? attachmentLoadProblem(Object error) {
  if (error is NetworkImageLoadException) {
    return switch (error.statusCode) {
      401 => "Couldn't open: sign in again",
      403 =>
        "Couldn't open: no permission. The file isn't linked to this "
            'submission on the server',
      404 => "Couldn't open: file not found on the server",
      >= 500 => "Couldn't open: server error (${error.statusCode})",
      _ => "Couldn't open (HTTP ${error.statusCode})",
    };
  }
  if (error is SocketException || error is HttpException) {
    return "Couldn't open: no connection";
  }
  return null;
}

/// Full-screen, pinch-zoomable view of one image attachment.
class _AttachmentViewerPage extends StatelessWidget {
  const _AttachmentViewerPage({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: AppColors.white,
        elevation: 0,
        title: Text(
          fileNameFromUrl(url),
          style: context.text.bodyLarge!.copyWith(color: AppColors.white),
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Image.network(
            absoluteFileUrl(url, stream: true),
            headers: sdk.api.requestHeaders,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Text(
                "This attachment couldn't be loaded.",
                style: context.text.bodyLarge!.copyWith(
                  color: AppColors.white.withValues(alpha: 0.7),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
