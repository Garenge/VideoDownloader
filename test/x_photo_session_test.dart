import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:videodownloader/source_parser/ios/x_public_video_resolver.dart';
import 'package:videodownloader/source_parser/source_parser_service.dart';
import 'package:videodownloader/source_parser/source_resource.dart';

void main() {
  for (final mixed in [false, true]) {
    test(
      'X authenticated photos with mixed=$mixed retain attachment order after cookie-free fallback',
      () async {
        final requestedHosts = <String>[];
        final parser = SourceParserService(
          useNativeDownloads: true,
          xPublicVideoResolver: XPublicVideoResolver(
            tokenGenerator: (_) async => 'token',
          ),
          xSessionResolver: (_) async => [
            'https://pbs.twimg.com/media/first.jpg?name=small',
            'https://pbs.twimg.com/media/second?format=png&name=large',
            'https://pbs.twimg.com/media/first.jpg?name=large',
            if (mixed) 'https://video.twimg.com/clip.mp4',
            'https://pbs.twimg.com/profile_images/avatar.jpg',
            'https://pbs.twimg.com/tweet_video_thumb/cover.jpg',
            'https://pbs.twimg.com.evil.example/media/bad.jpg',
            'https://pbs.twimg.com/media/bad.html',
            'https://video.twimg.com/playlist.m3u8',
            'http://pbs.twimg.com/media/insecure.jpg',
          ],
          client: MockClient((request) async {
            requestedHosts.add(request.url.host);
            return http.Response('{}', 403);
          }),
        );
        addTearDown(parser.dispose);
        final result = await parser.parse('https://x.com/demo/status/123');
        expect(requestedHosts, [
          'cdn.syndication.twimg.com',
          'api.fxtwitter.com',
          'api.vxtwitter.com',
        ]);
        expect(result.resources.map((r) => r.url), [
          'https://pbs.twimg.com/media/first.jpg?name=orig',
          'https://pbs.twimg.com/media/second.png?name=orig',
          if (mixed) 'https://video.twimg.com/clip.mp4',
        ]);
        expect(result.resourcesOf(SourceResourceType.image), hasLength(2));
        expect(
          result.resources.map((r) => r.attachmentIndex),
          mixed ? [1, 2, 3] : [1, 2],
        );
        expect(
          result.resources.every(
            (r) =>
                r.sourcePageUrl == 'https://x.com/demo/status/123' &&
                r.attachmentCount == (mixed ? 3 : 2),
          ),
          isTrue,
        );
        expect(
          result.resourcesOf(SourceResourceType.video),
          hasLength(mixed ? 1 : 0),
        );
      },
    );
  }
}
