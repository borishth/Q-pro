import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart' show NetworkException;

import 'package:http/http.dart' as http;

import '../services/connectivity_service.dart';
import 'infrive_api.dart';
import 'session.dart';

/// Uploads one attachment, returning its `file_url`. Injected into
/// [OutboxSync] so tests can stand in for the network.
typedef AttachmentUploader = Future<String> Function(
  File file, {
  required String submission,
  String? clientFileId,
});

/// Uploads [file] as an attachment of [submission] and returns its
/// `file_url`.
///
/// Deliberately not `sdk.api.attachment.uploadFile`. That sends the legacy
/// `dt`/`dn` field names, but `/api/method/upload_file` reads `doctype`
/// and `docname` — so it ignores them and creates the File row with no
/// `attached_to_doctype`. The upload looks like it worked, and the
/// uploader can even see their own image, because
/// `infrive_app.api.files.download` lets an owner through. Everyone else
/// is refused: with nothing attached there is no submission to authorize
/// against, so an approver opening the form gets a broken image. The web
/// frontend sends the modern names; this matches it.
Future<String> uploadAttachment(
  File file, {
  required String submission,
  String? clientFileId,
}) async {
  final base = sdk.baseUrl.endsWith('/')
      ? sdk.baseUrl.substring(0, sdk.baseUrl.length - 1)
      : sdk.baseUrl;

  final request = http.MultipartRequest(
    'POST',
    Uri.parse('$base/api/method/upload_file'),
  )
    // Accept plus the auth header or session cookie. No Content-Type among
    // them, so the multipart boundary this request sets for itself stands.
    ..headers.addAll(sdk.api.requestHeaders)
    ..fields['is_private'] = '1'
    ..fields['folder'] = 'Home'
    ..fields['doctype'] = 'Form Submission'
    ..fields['docname'] = submission
    ..files.add(await http.MultipartFile.fromPath('file', file.path));
  if (InfriveApi.sendRequestIds && clientFileId != null) {
    request.fields['client_file_id'] = clientFileId;
  }

  // A minute, plus time for the file itself at a slow ~100 KB/s.
  final size = await file.length();
  final limit = Duration(seconds: 60 + size ~/ (100 * 1024));
  final http.Response response;
  try {
    response = await http.Response.fromStream(
      await request.send().timeout(limit),
    ).timeout(limit);
  } on TimeoutException {
    reportConnectionFailure();
    throw NetworkException('The upload took too long');
  } on SocketException {
    reportConnectionFailure();
    throw NetworkException('No internet connection');
  } on http.ClientException catch (e) {
    reportConnectionFailure();
    throw NetworkException('Upload failed: ${e.message}');
  }
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw UploadRejected(
      response.statusCode,
      _serverReason(response.body),
    );
  }

  final body = jsonDecode(response.body);
  final message = body is Map ? body['message'] : null;
  final url = message is Map ? message['file_url']?.toString() : null;
  if (url == null || url.isEmpty) {
    throw const FormatException('Upload did not return a file URL.');
  }
  return url;
}

/// The server answered an upload with an error status. Carries the status so
/// the outbox can tell a refusal (4xx: the file or request is wrong, retrying
/// won't help) from a temporary fault (5xx, 408, 429), and the server's own
/// reason so the user sees why.
class UploadRejected implements Exception {
  const UploadRejected(this.statusCode, this.reason);

  final int statusCode;
  final String reason;

  @override
  String toString() {
    final why = switch (statusCode) {
      413 => 'The file is too large for the server to accept',
      _ => reason.isEmpty ? 'The server refused the file' : reason,
    };
    return '$why (upload, HTTP $statusCode)';
  }
}

/// The readable part of a Frappe error body: the first `_server_messages`
/// entry, else `exception`, else `message`, else the start of the body.
String _serverReason(String body) {
  try {
    final json = jsonDecode(body);
    if (json is Map) {
      final serverMessages = json['_server_messages'];
      if (serverMessages is String) {
        final list = jsonDecode(serverMessages);
        if (list is List && list.isNotEmpty) {
          final first = list.first;
          final inner = first is String ? jsonDecode(first) : first;
          final msg = inner is Map ? inner['message'] : inner;
          if (msg != null && '$msg'.trim().isNotEmpty) return _plain('$msg');
        }
      }
      for (final key in ['exception', 'message']) {
        final v = json[key];
        if (v is String && v.trim().isNotEmpty) return _plain(v);
      }
    }
  } catch (_) {
    // Not JSON (an nginx or Cloudflare error page): fall through.
  }
  final text = _plain(body);
  return text.length > 160 ? '${text.substring(0, 160)}…' : text;
}

/// Strips HTML tags and collapses whitespace.
String _plain(String s) => s
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
