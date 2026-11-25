import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/network/file_urls.dart';
import 'package:q_pro/core/network/session.dart';

/// A real answer URL as the server now writes it, from a submission whose
/// image was stored in object storage.
const _downloadUrl =
    '/api/method/infrive_app.api.files.download'
    '?file=e602edc453&filename=scaled_2c459228-bd5e-4984-8ada-d901.jpg';

void main() {
  setUpAll(() => sdk = FrappeSDK(baseUrl: 'http://10.0.0.5:8800/'));

  group('fileAnswerUrls', () {
    test('reads the list the server now sends', () {
      expect(fileAnswerUrls([_downloadUrl, '/private/files/b.pdf']), [
        _downloadUrl,
        '/private/files/b.pdf',
      ]);
    });

    test('still reads a bare string from before the list change', () {
      expect(fileAnswerUrls('/private/files/a.png'), ['/private/files/a.png']);
    });

    test('treats empty, blank and null as no attachment', () {
      expect(fileAnswerUrls(null), isEmpty);
      expect(fileAnswerUrls(''), isEmpty);
      expect(fileAnswerUrls('   '), isEmpty);
      expect(fileAnswerUrls(const []), isEmpty);
      expect(fileAnswerUrls(const ['', '  ', null]), isEmpty);
    });
  });

  group('absoluteFileUrl', () {
    test('joins a relative path onto the base without doubling the slash', () {
      expect(
        absoluteFileUrl('/private/files/a.png'),
        'http://10.0.0.5:8800/private/files/a.png',
      );
    });

    test('adds stream=1 so the bytes come from the origin, not a redirect', () {
      expect(
        absoluteFileUrl(_downloadUrl, stream: true),
        endsWith('&stream=1'),
      );
    });

    test('never adds stream twice', () {
      final once = absoluteFileUrl(_downloadUrl, stream: true);
      expect(absoluteFileUrl(once, stream: true), once);
    });

    test('leaves a plain file path alone — only the endpoint streams', () {
      expect(
        absoluteFileUrl('/private/files/a.png', stream: true),
        isNot(contains('stream')),
      );
    });

    test('passes an already-absolute URL straight through', () {
      expect(
        absoluteFileUrl('https://cdn.test/a.png'),
        'https://cdn.test/a.png',
      );
    });
  });

  group('fileNameFromUrl', () {
    test('prefers the filename the download endpoint carries', () {
      expect(
        fileNameFromUrl(_downloadUrl),
        'scaled_2c459228-bd5e-4984-8ada-d901.jpg',
      );
    });

    test('falls back to the last path segment for a stored file', () {
      expect(
        fileNameFromUrl('/private/files/site-photo.png'),
        'site-photo.png',
      );
    });

    test('never renders the whole endpoint as the name', () {
      expect(fileNameFromUrl(_downloadUrl), isNot(contains('files.download')));
    });
  });

  group('isImageUrl', () {
    const unnamed =
        '/api/method/infrive_app.api.files.download?file=47859093abcd';

    test('a named photo is an image', () {
      expect(
        isImageUrl(
          '/api/method/infrive_app.api.files.download?file=x&filename=site.JPG',
        ),
        isTrue,
      );
      expect(isImageUrl('/private/files/beam.heic'), isTrue);
      expect(isImageUrl('/private/files/slab.png'), isTrue);
    });

    test('a named document is not', () {
      expect(isImageUrl('/private/files/report.pdf'), isFalse);
      expect(
        isImageUrl(
          '/api/method/infrive_app.api.files.download?file=x&filename=a.xlsx',
        ),
        isFalse,
      );
    });

    test('a download link without a name is unknown until loaded', () {
      expect(isImageUrl(unnamed), isNull);
    });

    test('an unnamed download link is called Attachment, not the link', () {
      expect(fileNameFromUrl(unnamed), 'Attachment');
    });
  });

  group('answers saved by the web form', () {
    // Exactly what the web form stores for a File/Image question.
    const webAnswer = [
      {
        'url': '/api/method/infrive_app.api.files.download?file=47859093b8&filename=logo.png',
        'comment': '',
      },
      {
        'url': '/api/method/infrive_app.api.files.download?file=24887a1612&filename=Layout-Challenge-Specs.png',
        'comment': 'North face',
      },
    ];

    test('objects read as their real links, not as text', () {
      final items = fileAnswerItems(webAnswer);
      expect(items.map((i) => i.url), [
        webAnswer[0]['url'],
        webAnswer[1]['url'],
      ]);
      expect(items[1].comment, 'North face');
      expect(fileAnswerUrls(webAnswer).first, startsWith('/api/method/'));
    });

    test('their filename marks them as photos', () {
      for (final url in fileAnswerUrls(webAnswer)) {
        expect(isImageUrl(url), isTrue, reason: url);
      }
      expect(
        fileNameFromUrl(fileAnswerUrls(webAnswer)[1]),
        'Layout-Challenge-Specs.png',
      );
    });

    test('the same list stored as JSON text reads the same', () {
      const asText =
          '[{"url": "/api/method/infrive_app.api.files.download?file=a&filename=x.jpg", "comment": ""}]';
      expect(fileAnswerUrls(asText), [
        '/api/method/infrive_app.api.files.download?file=a&filename=x.jpg',
      ]);
    });

    test('plain links and mixed lists still work', () {
      expect(fileAnswerUrls('/private/files/a.png'), ['/private/files/a.png']);
      expect(
        fileAnswerUrls([
          '/f/1.png',
          {'url': '/f/2.png'},
          '',
          null,
        ]),
        ['/f/1.png', '/f/2.png'],
      );
    });

    test('adding a photo keeps the web objects as they are', () {
      final updated = withAttachment(webAnswer, '/f/new.jpg');
      expect(updated, hasLength(3));
      expect(updated[0], webAnswer[0]);
      expect(updated[1], webAnswer[1]);
      expect(updated[2], '/f/new.jpg');
      expect(withAttachment(updated, '/f/new.jpg'), hasLength(3));
    });

    test('removing one leaves the others untouched', () {
      final updated = withoutAttachment(
        webAnswer,
        webAnswer[0]['url'] as String,
      );
      expect(updated, [webAnswer[1]]);
    });
  });
}
