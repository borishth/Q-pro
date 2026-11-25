import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/core/widgets/attachment_view.dart';

void main() {
  testWidgets('a named document stays a file row with its name', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: AttachmentTile(
            url: '/private/files/cube-test-report.pdf',
            rowWidth: 300,
          ),
        ),
      ),
    );
    expect(find.byType(AttachmentFileRow), findsOneWidget);
    expect(find.text('cube-test-report.pdf'), findsOneWidget);
    expect(find.byType(AttachmentImage), findsNothing);
  });

  group('attachmentLoadProblem', () {
    NetworkImageLoadException http(int code) => NetworkImageLoadException(
      statusCode: code,
      uri: Uri.parse('https://example.invalid/f'),
    );

    test('says why the server refused the file', () {
      expect(attachmentLoadProblem(http(403)), contains('no permission'));
      expect(attachmentLoadProblem(http(404)), contains('not found'));
      expect(attachmentLoadProblem(http(401)), contains('sign in'));
      expect(attachmentLoadProblem(http(500)), contains('server error (500)'));
      expect(attachmentLoadProblem(http(418)), contains('HTTP 418'));
    });

    test('no connection is named as such', () {
      expect(
        attachmentLoadProblem(const SocketException('down')),
        contains('no connection'),
      );
    });

    test('a file that loaded but is not a picture has no problem', () {
      expect(attachmentLoadProblem(Exception('Invalid image data')), isNull);
    });
  });

  testWidgets('the reason shows under the file name', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: AttachmentFileRow(
            url: '/api/method/infrive_app.api.files.download?file=4785',
            note: "Couldn't open: file not found on the server",
          ),
        ),
      ),
    );
    expect(find.text('Attachment'), findsOneWidget);
    expect(
      find.text("Couldn't open: file not found on the server"),
      findsOneWidget,
    );
  });
}
