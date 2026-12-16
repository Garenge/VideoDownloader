import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videodownloader/source_parser/download_history_store.dart';
import 'package:videodownloader/source_parser/ios/x_public_video_resolver.dart';
import 'package:videodownloader/source_parser/media_conversion_controller.dart';
import 'package:videodownloader/source_parser/source_parser_service.dart';

void main() {
  test(
    'prefers cookie-free syndication before third-party APIs and session',
    () async {
      final hosts = <String>[];
      var sessionCalled = false;

      final parser = SourceParserService(
        useNativeDownloads: true,
        xPublicVideoResolver: XPublicVideoResolver(
          tokenGenerator: (_) async => 'token',
        ),
        xSessionResolver: (_) async {
          sessionCalled = true;
          return ['https://video.twimg.com/from-session.mp4'];
        },
        client: MockClient((request) async {
          hosts.add(request.url.host);
          return http.Response(
            jsonEncode({
              'mediaDetails': [
                {
                  'type': 'photo',
                  'media_url_https': 'https://pbs.twimg.com/media/public.jpg',
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(parser.dispose);

      final result = await parser.parse('https://x.com/demo/status/123456');
      expect(hosts, ['cdn.syndication.twimg.com']);
      expect(sessionCalled, isFalse);
      expect(
        result.resources.single.url,
        'https://pbs.twimg.com/media/public.jpg?name=orig',
      );
    },
  );

  test(
    'falls back from syndication to fxtwitter when syndication fails',
    () async {
      final hosts = <String>[];
      var sessionCalled = false;

      final parser = SourceParserService(
        useNativeDownloads: false,
        xPublicVideoResolver: XPublicVideoResolver(
          tokenGenerator: (_) async => 'token',
        ),
        xSessionResolver: (_) async {
          sessionCalled = true;
          return null;
        },
        client: MockClient((request) async {
          hosts.add(request.url.host);
          if (request.url.host == 'cdn.syndication.twimg.com') {
            return http.Response('rate limited', 429);
          }
          if (request.url.host == 'api.fxtwitter.com') {
            expect(request.url.path, '/demo/status/123456');
            return http.Response(
              jsonEncode({
                'tweet': {
                  'author': {'screen_name': 'demo'},
                  'media': {
                    'all': [
                      {
                        'type': 'photo',
                        'url':
                            'https://pbs.twimg.com/media/fxphoto.jpg?name=small',
                      },
                      {
                        'type': 'gif',
                        'url': 'https://video.twimg.com/tweet_video/demo.mp4',
                      },
                      {
                        'type': 'video',
                        'url': 'https://video.twimg.com/low.mp4',
                        'variants': [
                          {
                            'content_type': 'video/mp4',
                            'url': 'https://video.twimg.com/low.mp4',
                            'bitrate': 100,
                          },
                          {
                            'content_type': 'video/mp4',
                            'url': 'https://video.twimg.com/high.mp4',
                            'bitrate': 900,
                          },
                        ],
                      },
                    ],
                  },
                },
              }),
              200,
            );
          }
          fail('Unexpected host ${request.url.host}');
        }),
      );
      addTearDown(parser.dispose);

      final result = await parser.parse('https://x.com/demo/status/123456');
      expect(hosts, ['cdn.syndication.twimg.com', 'api.fxtwitter.com']);
      expect(sessionCalled, isFalse);
      expect(result.resources.map((r) => r.url), [
        'https://pbs.twimg.com/media/fxphoto.jpg?name=orig',
        'https://video.twimg.com/tweet_video/demo.mp4',
        'https://video.twimg.com/high.mp4',
      ]);
      expect(result.resources[1].isTwitterGif, isTrue);
      expect(
        result.resources[1].workflowHints,
        contains('Twitter 动图 (可转 GIF)'),
      );
    },
  );

  test(
    'falls back from fxtwitter to vxtwitter and normalizes :orig image urls',
    () async {
      final hosts = <String>[];

      final parser = SourceParserService(
        useNativeDownloads: true,
        xPublicVideoResolver: XPublicVideoResolver(
          tokenGenerator: (_) async => 'token',
        ),
        xSessionResolver: (_) async =>
            fail('Should not call session when vxtwitter succeeds'),
        client: MockClient((request) async {
          hosts.add(request.url.host);
          if (request.url.host == 'cdn.syndication.twimg.com') {
            return http.Response('{}', 403);
          }
          if (request.url.host == 'api.fxtwitter.com') {
            return http.Response('unavailable', 503);
          }
          if (request.url.host == 'api.vxtwitter.com') {
            return http.Response(
              jsonEncode({
                'user_screen_name': 'demo',
                'media_extended': [
                  {
                    'type': 'image',
                    'url': 'https://pbs.twimg.com/media/vxphoto.jpg:orig',
                  },
                  {
                    'type': 'gif',
                    'url': 'https://video.twimg.com/tweet_video/vx.mp4',
                  },
                ],
              }),
              200,
            );
          }
          fail('Unexpected host ${request.url.host}');
        }),
      );
      addTearDown(parser.dispose);

      final result = await parser.parse('https://twitter.com/demo/status/999');
      expect(hosts, [
        'cdn.syndication.twimg.com',
        'api.fxtwitter.com',
        'api.vxtwitter.com',
      ]);
      expect(result.resources.map((r) => r.url), [
        'https://pbs.twimg.com/media/vxphoto.jpg?name=orig',
        'https://video.twimg.com/tweet_video/vx.mp4',
      ]);
      expect(result.resources[1].isTwitterGif, isTrue);
    },
  );

  test('desktop falls back to authenticated session before yt-dlp', () async {
    final hosts = <String>[];
    var sessionCalled = false;

    final parser = SourceParserService(
      useNativeDownloads: false,
      xPublicVideoResolver: XPublicVideoResolver(
        tokenGenerator: (_) async => 'token',
      ),
      xSessionResolver: (_) async {
        sessionCalled = true;
        return ['https://video.twimg.com/ext_tw_video/auth.mp4'];
      },
      client: MockClient((request) async {
        hosts.add(request.url.host);
        return http.Response('{}', 403);
      }),
    );
    addTearDown(parser.dispose);

    final result = await parser.parse('https://x.com/demo/status/777');
    expect(hosts, [
      'cdn.syndication.twimg.com',
      'api.fxtwitter.com',
      'api.vxtwitter.com',
    ]);
    expect(sessionCalled, isTrue);
    expect(
      result.resources.single.url,
      'https://video.twimg.com/ext_tw_video/auth.mp4',
    );
    expect(result.resources.single.requiresYtDlp, isFalse);
  });

  test(
    'desktop falls back to yt-dlp task when all cookie-free and session strategies fail',
    () async {
      final parser = SourceParserService(
        useNativeDownloads: false,
        xPublicVideoResolver: XPublicVideoResolver(
          tokenGenerator: (_) async => 'token',
        ),
        xSessionResolver: (_) async => null,
        client: MockClient((request) async => http.Response('{}', 403)),
      );
      addTearDown(parser.dispose);

      final result = await parser.parse('https://x.com/demo/status/888');
      expect(result.resources, hasLength(1));
      expect(result.resources.single.requiresYtDlp, isTrue);
    },
  );

  test(
    'MediaConversionController converts MP4 Twitter GIF to real GIF with palette filter',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'gif-conversion-test-',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final inputFile = File('${tempDir.path}/tweet_gif.mp4')
        ..writeAsBytesSync([0, 1, 2, 3]);

      final recorded = <DownloadHistoryRecord>[];
      List<String>? capturedArgs;

      final controller = MediaConversionController(
        historyRecorder: (record) async => recorded.add(record),
        processStarter: (executable, arguments) async {
          expect(executable, 'ffmpeg');
          capturedArgs = arguments;
          final outputPath = arguments.last;
          await File(outputPath).writeAsBytes([71, 73, 70, 56, 57, 97]);
          return Process.start('sh', ['-c', 'echo progress=end']);
        },
      );
      addTearDown(controller.dispose);

      final record = DownloadHistoryRecord(
        fileName: 'tweet_gif.mp4',
        filePath: inputFile.path,
        sourceUrl: 'https://video.twimg.com/tweet_video/demo.mp4',
        completedAt: DateTime.now(),
      );
      expect(record.isTwitterGif, isTrue);

      final task = controller.enqueueMp4ToGif(record);
      expect(task.targetFormat, MediaConversionFormat.gif);
      expect(task.outputFileName, 'tweet_gif.gif');

      for (
        var i = 0;
        i < 40 && task.status != MediaConversionStatus.completed;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(task.status, MediaConversionStatus.completed);
      expect(capturedArgs, isNotNull);
      expect(
        capturedArgs!.join(' '),
        contains('palettegen[p];[s1][p]paletteuse'),
      );
      expect(recorded, hasLength(1));
      expect(recorded.single.fileName, 'tweet_gif.gif');
    },
  );
}
