import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'download_file_naming.dart';
import 'ios/x_public_video_resolver.dart';
import 'parse_failure_message.dart';
import 'source_resource.dart';
import 'x_login_bridge.dart';
import 'x_media_url.dart';
import 'x_third_party_api_resolver.dart';

/// X / Twitter 多策略兜底解析器。
///
/// 策略顺序遵循「先无 Cookie 公开源，后登录态会话」原则，逐个尝试并自动切换：
/// 1. X 官方公开 Syndication 接口（无 Cookie）
/// 2. fxtwitter 公开接口（无 Cookie）
/// 3. vxtwitter 公开接口（无 Cookie）
/// 4. 原生 WebView 登录态会话解析（需要已登录 auth_token，支持 iOS 与 macOS）
class XFallbackResolver {
  XFallbackResolver({
    XPublicVideoResolver? publicResolver,
    XThirdPartyApiResolver? fxTwitterResolver,
    XThirdPartyApiResolver? vxTwitterResolver,
    Future<List<String>?> Function(Uri)? sessionResolver,
  }) : this._internal(
         publicResolver: publicResolver ?? XPublicVideoResolver(),
         fxTwitterResolver: fxTwitterResolver,
         vxTwitterResolver: vxTwitterResolver,
         sessionResolver: sessionResolver,
       );

  XFallbackResolver._internal({
    required XPublicVideoResolver publicResolver,
    XThirdPartyApiResolver? fxTwitterResolver,
    XThirdPartyApiResolver? vxTwitterResolver,
    Future<List<String>?> Function(Uri)? sessionResolver,
  }) : _publicResolver = publicResolver,
       _fxTwitterResolver =
           fxTwitterResolver ??
           XThirdPartyApiResolver(
             provider: XThirdPartyApiProvider.fxtwitter,
             requestTimeout: publicResolver.requestTimeout,
           ),
       _vxTwitterResolver =
           vxTwitterResolver ??
           XThirdPartyApiResolver(
             provider: XThirdPartyApiProvider.vxtwitter,
             requestTimeout: publicResolver.requestTimeout,
           ),
       _sessionResolver = sessionResolver ?? XLoginBridge.resolveSessionMedia;

  final XPublicVideoResolver _publicResolver;
  final XThirdPartyApiResolver _fxTwitterResolver;
  final XThirdPartyApiResolver _vxTwitterResolver;
  final Future<List<String>?> Function(Uri) _sessionResolver;

  Future<List<SourceResource>> resolve(http.Client client, Uri page) async {
    final errors = <String>[];
    String? networkFailureMessage;

    // 阶段一：无 Cookie 公开方案依次尝试。
    final cookieFreeStrategies =
        <({String name, Future<List<SourceResource>> Function() run})>[
          (
            name: 'syndication',
            run: () => _publicResolver.resolve(client, page),
          ),
          (
            name: 'fxtwitter',
            run: () => _fxTwitterResolver.resolve(client, page),
          ),
          (
            name: 'vxtwitter',
            run: () => _vxTwitterResolver.resolve(client, page),
          ),
        ];

    for (final strategy in cookieFreeStrategies) {
      try {
        final resources = await strategy.run();
        if (resources.isNotEmpty) {
          debugPrint(
            'lib/source_parser/x_fallback_resolver.dart#resolve: '
            '策略 ${strategy.name} 成功，返回 ${resources.length} 个资源',
          );
          return resources;
        }
      } on Object catch (error) {
        final message = parseFailureMessage(error);
        errors.add('${strategy.name}: $message');
        if (networkFailureMessage == null &&
            (message.contains('超时') || message.contains('无法连接'))) {
          networkFailureMessage = message;
        }
        debugPrint(
          'lib/source_parser/x_fallback_resolver.dart#resolve: '
          '无 Cookie 策略 ${strategy.name} 失败，切换下一方案：$message',
        );
      }
    }

    // 阶段二：全部无 Cookie 方案失败后，再尝试需要登录态（auth_token）的原生 WebView 解析。
    try {
      final sessionUrls = await _sessionResolver(page);
      if (sessionUrls != null) {
        final resources = withAttachmentSources(
          _buildSessionResources(sessionUrls),
          page,
        );
        if (resources.isNotEmpty) {
          debugPrint(
            'lib/source_parser/x_fallback_resolver.dart#resolve: '
            '登录态会话策略成功，返回 ${resources.length} 个资源',
          );
          return resources;
        }
        throw const SourceParserException(
          '当前账号未能读取此帖子的图片或 MP4，请检查登录状态或帖子访问权限。',
        );
      }
    } on SourceParserException {
      rethrow;
    } on Object catch (error, stack) {
      final detail = error is PlatformException
          ? 'code=${error.code} message=${error.message} details=${error.details}'
          : parseFailureMessage(error);
      debugPrint(
        'lib/source_parser/x_fallback_resolver.dart#resolve: '
        '登录态会话策略失败 $detail\n$stack',
      );
      throw SourceParserException(parseFailureMessage(error));
    }

    debugPrint(
      'lib/source_parser/x_fallback_resolver.dart#resolve: '
      '所有公开策略均失败且当前未登录 X：${errors.join(' | ')}',
    );
    if (networkFailureMessage != null) {
      throw SourceParserException(networkFailureMessage);
    }
    throw const SourceParserException(
      'X 公开接口均未能解析出图片或 MP4（可能受敏感内容、年龄墙或访问权限限制）。请通过右上角账号入口登录 X 后重试。',
    );
  }

  List<SourceResource> _buildSessionResources(List<String> sessionUrls) {
    final urls = sessionUrls
        .where((url) => xMediaType(url) != null)
        .map(
          (url) => xMediaType(url) == SourceResourceType.image
              ? originalXImageUrl(url)
              : url,
        )
        .toSet()
        .toList();

    return [
      for (var index = 0; index < urls.length; index++)
        _sessionResource(urls[index], index + 1),
    ];
  }

  SourceResource _sessionResource(String url, int index) {
    final type = xMediaType(url)!;
    final isGif = type == SourceResourceType.video && isTwitterGifUrl(url);
    final label = isGif ? '动图' : type.displayName;
    final sizeHint = isGif ? 'X 登录会话动图 (MP4) · 可转真 GIF' : 'X 登录会话 · 应用内下载';

    return SourceResource(
      title: 'X $label · $index',
      url: url,
      type: type,
      platform: SourcePlatform.x,
      host: Uri.parse(url).host,
      sizeHint: sizeHint,
    );
  }
}
