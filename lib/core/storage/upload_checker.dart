import 'package:flutter/foundation.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import '../network/infrive_api.dart';

/// Finds a file an earlier upload already put on the server, so a lost
/// reply doesn't turn into a second copy.
///
/// The backend can't recognise a repeated upload, and with S3 storage
/// Frappe's own duplicate check never finds the earlier copy (it only
/// looks on the server's disk, which S3 empties). So before an upload whose
/// earlier try went unanswered is sent again, this reads Frappe's standard
/// File list — `/api/resource/File`, no backend change — for files
/// attached to the submission, and looks for one by this user with the
/// same name.
///
/// The name is what identifies it: files queued from this phone have a
/// unique name (the attachment store prefixes the time, to the
/// microsecond). Frappe keeps the name, except when a file of that name
/// already sits on its disk, when it adds six characters before the
/// extension — allowed for. Size and content hash can't be relied on:
/// Frappe may strip a photo's EXIF data, which changes both.
class UploadChecker {
  UploadChecker(this._api);

  final InfriveApi _api;

  /// The link of a file already uploaded as [fileName] to [submission] by
  /// [me], or null when there's none — or when the server won't let this
  /// user list files, in which case the upload is sent again (a possible
  /// duplicate is accepted rather than a photo left unsent). Throws when
  /// the server can't be reached, or the session has expired.
  Future<String?> findUploaded({
    required String submission,
    required String fileName,
    required String? me,
  }) async {
    final List<Map<String, dynamic>> files;
    try {
      files = await _api.uploadedFiles(submission);
    } on NetworkException {
      rethrow;
    } on FrappeException catch (e) {
      if (e.statusCode == 401) rethrow;
      debugPrint("Can't check earlier uploads (${e.statusCode}): $e");
      return null;
    }
    return match(files, fileName: fileName, me: me);
  }

  /// The oldest of [files] that is [fileName] uploaded by [me].
  @visibleForTesting
  static String? match(
    List<Map<String, dynamic>> files, {
    required String fileName,
    required String? me,
  }) {
    for (final f in files) {
      final owner = f['owner']?.toString().trim().toLowerCase();
      if (me != null && owner != null && owner != me) continue;
      final name = f['file_name']?.toString() ?? '';
      final url = f['file_url']?.toString() ?? '';
      if (url.isEmpty) continue;
      if (sameName(name, fileName)) return url;
    }
    return null;
  }

  /// [stored] is [sent], or [sent] with Frappe's six-character suffix
  /// before the extension.
  @visibleForTesting
  static bool sameName(String stored, String sent) {
    if (stored == sent) return true;
    final dot = sent.lastIndexOf('.');
    final stem = dot > 0 ? sent.substring(0, dot) : sent;
    final ext = dot > 0 ? sent.substring(dot) : '';
    return stored.length == stem.length + 6 + ext.length &&
        stored.startsWith(stem) &&
        stored.endsWith(ext);
  }
}
