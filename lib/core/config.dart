/// The deployed backend, so a plain `flutter run` or release build lands on the
/// real site with no flags. Override at launch with
/// `--dart-define=API_BASE_URL=...` to point at a local bench — e.g.
/// `http://10.0.2.2:8800/` for the Android emulator, which can't reach the
/// dev machine's LAN IP the way a real phone on the same WiFi can.
///
/// Site root only: the SDK appends `/api/method/...` itself, so a `/api`
/// suffix here would double up.
///
/// Its own file so the background sync task, which starts without `main`,
/// talks to the same server.
const apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://erp.infriveprojects.com/',
);
