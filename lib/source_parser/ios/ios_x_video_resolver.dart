import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../parse_failure_message.dart';
import '../source_resource.dart';
import '../download_file_naming.dart';
import '../x_login_bridge.dart';
import '../x_media_url.dart';
import 'x_public_video_resolver.dart';

/// A logged-in webpage uses its own on-device cookies; no session secrets enter Dart.
class IosXVideoResolver {
  IosXVideoResolver({
    required XPublicVideoResolver publicResolver,
    Future<List<String>?> Function(Uri)? sessionResolver,
  }) : _publicResolver = publicResolver,
       _sessionResolver = sessionResolver ?? XLoginBridge.resolveIosVideo;

  final XPublicVideoResolver _publicResolver;
  final Future<List<String>?> Function(Uri) _sessionResolver;

  Future<List<SourceResource>> resolve(http.Client client, Uri page) async {
    try {
      final sessionUrls = await _resolveSessionUrls(page);
      if (sessionUrls == null) {
        return await _resolvePublicMedia(client, page);
      }
      final urls = sessionUrls
          .where((url) => xMediaType(url) != null)
          .map(
            (url) => xMediaType(url) == SourceResourceType.image
                ? originalXImageUrl(url)
                : url,
          )
          .toSet()
          .toList();
      if (urls.isEmpty) {
        throw const SourceParserException(
          '当前账号未能读取此帖子的图片或 MP4，请检查登录状态或帖子访问权限。',
        );
      }
      return withAttachmentSources([
        for (var index = 0; index < urls.length; index++)
          SourceResource(
            title: 'X ${xMediaType(urls[index])!.displayName} · ${index + 1}',
            url: urls[index],
            type: xMediaType(urls[index])!,
            platform: SourcePlatform.x,
            host: Uri.parse(urls[index]).host,
            sizeHint: 'X 登录会话 · 应用内下载',
          ),
      ], page);
    } on Object catch (error, stack) {
      final detail = error is PlatformException
          ? 'code=${error.code} message=${error.message} details=${error.details}'
          : parseFailureMessage(error);
      debugPrint(
        'lib/source_parser/ios/ios_x_video_resolver.dart#resolve: '
        '解析失败 $detail\n$stack',
      );
      throw SourceParserException(parseFailureMessage(error));
    }
  }

  Future<List<String>?> _resolveSessionUrls(Uri page) async {
    try {
      return await _sessionResolver(page);
    } on PlatformException catch (error) {
      if (error.code != 'x_media_unavailable') rethrow;
      debugPrint(
        'lib/source_parser/ios/ios_x_video_resolver.dart#_resolveSessionUrls: '
        '网页会话未提取到媒体，尝试公开接口 code=${error.code} '
        'message=${error.message} details=${error.details}',
      );
      return null;
    }
  }

  Future<List<SourceResource>> _resolvePublicMedia(
    http.Client client,
    Uri page,
  ) async {
    final timer = Stopwatch()..start();
    const label =
        'lib/source_parser/ios/ios_x_video_resolver.dart#_resolvePublicMedia';
    debugPrint('$label: 公开接口回退开始');
    try {
      final resources = await _publicResolver.resolve(client, page);
      final images = resources
          .where((item) => item.type == SourceResourceType.image)
          .length;
      debugPrint(
        '$label: 公开接口回退成功 images=$images videos=${resources.length - images} '
        'elapsedMs=${timer.elapsedMilliseconds}',
      );
      return resources;
    } on Object catch (error) {
      debugPrint(
        '$label: 公开接口回退失败 errorType=${error.runtimeType} '
        'elapsedMs=${timer.elapsedMilliseconds}',
      );
      rethrow;
    }
  }
}
