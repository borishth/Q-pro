import 'dart:convert';

import 'session.dart';

/// The endpoint `storage/s3.py` rewrites `file_url` to once object storage
/// is switched on. Files written before that keep their `/private/files/...`
/// path, so both shapes are in play at the same time.
const _downloadPath = '/api/method/infrive_app.api.files.download';

/// One attachment in a File/Image answer: its link, and the note written
/// against that file (the web form lets each file carry a comment).
class FileAnswerItem {
  const FileAnswerItem(this.url, [this.comment = '']);

  final String url;
  final String comment;
}

/// A File/Image answer as its attachments, whatever shape it was saved in:
///
/// - a list of `{"url": ..., "comment": ...}` objects (what the web form
///   saves),
/// - a list of plain URLs (what this app saves),
/// - a bare URL string (answers saved before lists), or
/// - any of those as JSON text.
///
/// Reading an object with `toString()` gave `{url: /api/..., comment: }`,
/// which is not a link: that is why web-uploaded photos showed as broken
/// text rows instead of pictures.
List<FileAnswerItem> fileAnswerItems(dynamic value) {
  if (value == null) return const [];
  if (value is String) {
    final text = value.trim();
    if (text.startsWith('[') || text.startsWith('{')) {
      try {
        value = jsonDecode(text);
      } catch (_) {
        // Not JSON after all: treat it as a plain URL below.
      }
    }
  }
  final raw = value is List ? value : [value];
  final result = <FileAnswerItem>[];
  for (final item in raw) {
    if (item is Map) {
      final url = (item['url'] ?? item['file_url'])?.toString().trim() ?? '';
      if (url.isNotEmpty) {
        result.add(
          FileAnswerItem(url, item['comment']?.toString().trim() ?? ''),
        );
      }
    } else if (item != null && item.toString().trim().isNotEmpty) {
      result.add(FileAnswerItem(item.toString().trim()));
    }
  }
  return result;
}

/// A File/Image answer as a list of URLs (see [fileAnswerItems]).
List<String> fileAnswerUrls(dynamic value) => [
  for (final item in fileAnswerItems(value)) item.url,
];

/// [value] with [url] added, keeping every existing item exactly as it was
/// (a web `{url, comment}` object stays an object). No change if [url] is
/// already there.
List<dynamic> withAttachment(dynamic value, String url) {
  final items = _rawItems(value);
  if (!fileAnswerUrls(items).contains(url)) items.add(url);
  return items;
}

/// [value] without the item whose link is [url]; the rest are kept exactly
/// as they were.
List<dynamic> withoutAttachment(dynamic value, String url) => [
  for (final item in _rawItems(value))
    if (fileAnswerUrls([item]).firstOrNull != url) item,
];

List<dynamic> _rawItems(dynamic value) {
  if (value == null) return [];
  if (value is List) return [...value];
  if (value is String) {
    final text = value.trim();
    if (text.isEmpty) return [];
    if (text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is List) return [...decoded];
      } catch (_) {}
    }
    return [text];
  }
  return [value];
}

/// Absolute URL for a stored attachment, to be loaded with
/// `sdk.api.requestHeaders` so the auth header rides along.
///
/// [stream] asks the download endpoint for the bytes inline instead of a
/// redirect to a presigned object-storage URL. A device needs that: the
/// presigned host comes from the server's `s3_endpoint`, which on a LAN
/// bench is `127.0.0.1` — on a phone that resolves to the phone itself, so
/// the redirect leads nowhere and the image fails with no visible reason.
/// Streaming keeps the bytes on the origin the app already talks to. A
/// deployment whose object storage is reachable from the handset can drop
/// the flag and get the redirect (and its offload) back.
String absoluteFileUrl(String url, {bool stream = false}) {
  final wantsStream =
      stream && url.contains(_downloadPath) && !url.contains('stream=');
  final full = wantsStream
      ? '$url${url.contains('?') ? '&' : '?'}stream=1'
      : url;

  if (full.startsWith('http://') || full.startsWith('https://')) return full;

  final base = sdk.baseUrl.endsWith('/')
      ? sdk.baseUrl.substring(0, sdk.baseUrl.length - 1)
      : sdk.baseUrl;
  return '$base${full.startsWith('/') ? full : '/$full'}';
}

/// Display name for an attachment URL. The download endpoint carries the
/// original name in a `filename` query parameter; a plain path falls back
/// to its last segment. Without this a download URL renders as the whole
/// `...files.download?file=<hash>&filename=<name>` string.
String fileNameFromUrl(String url) => _namedFile(url) ?? 'Attachment';

/// The file's own name, when the link says it: the download endpoint's
/// `filename` parameter, or the last path segment of a plain file path.
/// Null for a download link without a `filename` (older uploads send only
/// `?file=<id>`), where the endpoint's own name is all the path holds.
String? _namedFile(String url) {
  final uri = Uri.tryParse(url);

  final fromQuery = uri?.queryParameters['filename']?.trim();
  if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;

  if (url.contains(_downloadPath)) return null;

  final segments = uri?.pathSegments ?? const <String>[];
  if (segments.isNotEmpty && segments.last.isNotEmpty) return segments.last;

  final last = url.split('/').last.trim();
  return last.isEmpty ? null : last;
}

const _imageExtensions = {
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'bmp',
};

/// Whether [url] is a photo, judged by its file name: true or false when
/// the link names the file, null when it doesn't and only loading the file
/// can tell.
bool? isImageUrl(String url) {
  final name = _namedFile(url);
  if (name == null) return null;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  return _imageExtensions.contains(name.substring(dot + 1).toLowerCase());
}
