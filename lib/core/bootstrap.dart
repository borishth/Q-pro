import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import 'config.dart';
import 'network/infrive_api.dart';
import 'network/session.dart';
import 'storage/attachment_store.dart';
import 'storage/outbox_db.dart';
import 'storage/outbox_sync.dart';
import 'sync/prefetch_service.dart';

Future<void>? _ready;

/// Sets up what both the app and a background sync task need: the SDK and
/// its restored session, the API, attachment storage, whose drafts these
/// are, and the outbox. Safe to call more than once in one isolate — a
/// background task can run inside the already-running app, and must reuse
/// what's there rather than build it again.
Future<void> initCoreServices() => _ready ??= _init();

Future<void> _init() async {
  sdk = FrappeSDK(baseUrl: apiBaseUrl);
  // Restore the stored session ourselves rather than `initialize(true)`:
  // that also runs the SDK's own doctype/metadata sync before the first
  // frame, which this app never uses and which, offline or on a weak
  // signal, only delays startup.
  await sdk.initialize();
  await sdk.auth.restoreSession();
  infrive = InfriveApi(sdk.api);
  await AttachmentStore.instance.init();
  // Drafts belong to whoever is signed in; only theirs are shown or sent.
  await OutboxDatabase.instance.setOwner(
    sdk.isAuthenticated ? sdk.auth.currentUserInfo?.email : null,
  );
  OutboxSync.init(infrive);
  PrefetchService.init(infrive);
}
