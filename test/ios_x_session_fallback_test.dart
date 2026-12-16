import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videodownloader/source_parser/ios/x_public_video_resolver.dart';
import 'package:videodownloader/source_parser/source_parser_service.dart';
import 'package:videodownloader/source_parser/source_resource.dart';

void main() {
  final logs = <String>[];
  late DebugPrintCallback originalDebugPrint;
  setUp(() {
    logs.clear();
    originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
  });
  tearDown(() => debugPrint = originalDebugPrint);

  test(
    'iOS resolves public media first without invoking webpage session',
    () async {
      var requests = 0;
      var sessionCalled = false;
      final parser = _parser(
        sessionResolver: (_) async {
          sessionCalled = true;
          throw PlatformException(
            code: 'x_media_unavailable',
            message: '已匹配到帖子，但未提取到媒体',
          );
        },
        handler: (request) async {
          requests++;
          expect(request.url.host, 'cdn.syndication.twimg.com');
          expect(request.url.queryParameters['id'], '123');
          return _publicMediaResponse();
        },
      );
      addTearDown(parser.dispose);

      final result = await parser.parse(
        'https://x.com/demo/status/123/video/1?s=52',
      );

      expect(requests, 1);
      expect(sessionCalled, isFalse);
      expect(result.resources.map((item) => item.url), [
        'https://pbs.twimg.com/media/photo.jpg?name=orig',
        'https://video.twimg.com/high.mp4',
      ]);
      expect(result.resources.every((item) => !item.requiresYtDlp), isTrue);
      expect(
        logs.any((line) => line.contains('status=200 bodyBytes=')),
        isTrue,
      );
      expect(logs.join('\n'), isNot(contains('PRIVATE_TOKEN')));
    },
  );

  for (final code in ['canceled', 'login_required', 'busy', 'x_network']) {
    test(
      'iOS preserves session $code after cookie-free strategies fail',
      () async {
        final parser = _parser(
          sessionResolver: (_) async => throw PlatformException(
            code: code,
            message: 'session error: $code',
          ),
          handler: (_) async => http.Response('{}', 403),
        );
        addTearDown(parser.dispose);

        await expectLater(
          parser.parse('https://x.com/demo/status/123'),
          throwsA(
            isA<SourceParserException>().having(
              (error) => error.message,
              'message',
              'session error: $code',
            ),
          ),
        );
      },
    );
  }

  test(
    'iOS reports session failure after cookie-free strategies fail with 429',
    () async {
      final parser = _parser(
        sessionResolver: (_) async => throw PlatformException(
          code: 'x_media_unavailable',
          message: '网页会话未提取到媒体',
        ),
        handler: (_) async => http.Response('{}', 429),
      );
      addTearDown(parser.dispose);

      await expectLater(
        parser.parse('https://x.com/demo/status/123'),
        throwsA(
          isA<SourceParserException>().having(
            (error) => error.message,
            'message',
            contains('网页会话未提取到媒体'),
          ),
        ),
      );
      expect(
        logs.any((line) => line.contains('status=429 bodyBytes=')),
        isTrue,
      );
    },
  );
}

SourceParserService _parser({
  required Future<List<String>?> Function(Uri) sessionResolver,
  required Future<http.Response> Function(http.Request) handler,
}) => SourceParserService(
  useNativeDownloads: true,
  xSessionResolver: sessionResolver,
  xPublicVideoResolver: XPublicVideoResolver(
    tokenGenerator: (_) async => 'PRIVATE_TOKEN',
  ),
  client: MockClient(handler),
);

http.Response _publicMediaResponse() => http.Response(
  jsonEncode({
    'mediaDetails': [
      {
        'type': 'photo',
        'media_url_https': 'https://pbs.twimg.com/media/photo.jpg',
      },
      {
        'type': 'video',
        'video_info': {
          'variants': [_variant('low.mp4', 100), _variant('high.mp4', 900)],
        },
      },
    ],
  }),
  200,
);

Map<String, Object> _variant(String name, int bitrate) => {
  'content_type': 'video/mp4',
  'url': 'https://video.twimg.com/$name',
  'bitrate': bitrate,
};
