import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Keeps every photo, signature and document waiting to upload in the
/// app's own documents folder, which the OS never clears on its own.
///
/// The camera, gallery and file pickers all hand back files in the cache
/// folder, and so does the geo-stamper and the signature pad. Android may
/// empty that folder whenever storage runs low — before this, a photo
/// queued offline could vanish before it was ever sent, and the queue
/// would drop it without a word.
///
/// Paths are stored relative to the documents folder (`attachments/...`)
/// so a moved app container still finds them. A path that starts with `/`
/// is an absolute one, either from before this store existed or from a
/// test, and is used as-is.
class AttachmentStore {
  AttachmentStore._();
  static final AttachmentStore instance = AttachmentStore._();

  static const _folder = 'attachments';

  /// The documents folder, once [init] has run. Null until then, and in
  /// tests that never call it — every method then passes paths through
  /// unchanged, which is what the existing widget tests rely on.
  String? _root;

  /// Folders whose files are scratch copies the app may delete once
  /// they've been adopted.
  final List<String> _tempRoots = [];

  Future<void> init() async {
    _root = (await getApplicationDocumentsDirectory()).path;
    _tempRoots
      ..clear()
      ..add((await getTemporaryDirectory()).path)
      ..add(Directory.systemTemp.path);
  }

  @visibleForTesting
  void setRootForTesting(String? root, {List<String> tempRoots = const []}) {
    _root = root;
    _tempRoots
      ..clear()
      ..addAll(tempRoots);
  }

  /// Copies [source] into this draft's folder and returns the copy. The
  /// original is deleted when it was only a scratch copy in a temp folder;
  /// a file the user picked from elsewhere on the phone is left alone.
  Future<File> adopt(File source, {required String draftLocalId}) async {
    final root = _root;
    if (root == null) return source;
    if (source.path.startsWith('$root/')) return source;

    final dir = Directory('$root/$_folder/${_safe(draftLocalId)}');
    await dir.create(recursive: true);
    final name = source.uri.pathSegments.last;
    final target = File(
      '${dir.path}/${DateTime.now().microsecondsSinceEpoch}_$name',
    );
    await source.copy(target.path);
    if (_isTemp(source.path)) {
      try {
        await source.delete();
      } catch (_) {}
    }
    return target;
  }

  /// The form a path takes in the database: relative when it is inside
  /// the store.
  String toStored(String path) {
    final root = _root;
    if (root != null && path.startsWith('$root/')) {
      return path.substring(root.length + 1);
    }
    return path;
  }

  /// The real location of a path read from the database.
  String resolve(String stored) {
    final root = _root;
    if (root == null || stored.startsWith('/')) return stored;
    return '$root/$stored';
  }

  /// The folder every kept file lives under, once [init] has run.
  Directory? get attachmentsDir {
    final root = _root;
    return root == null ? null : Directory('$root/$_folder');
  }

  /// Removes everything kept for a discarded draft.
  Future<void> deleteForDraft(String draftLocalId) async {
    final root = _root;
    if (root == null) return;
    final dir = Directory('$root/$_folder/${_safe(draftLocalId)}');
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  bool _isTemp(String path) =>
      _tempRoots.any((t) => t.isNotEmpty && path.startsWith('$t/'));

  /// Whether [path] sits in a temp folder the OS may clear: a queued file
  /// left there by an older version of the app needs adopting.
  bool isTemp(String path) => _isTemp(path);

  static String _safe(String id) =>
      id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
}
