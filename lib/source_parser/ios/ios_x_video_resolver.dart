import 'package:http/http.dart' as http;

import '../source_resource.dart';
import '../x_fallback_resolver.dart';
import '../x_third_party_api_resolver.dart';
import 'x_public_video_resolver.dart';

/// 兼容旧入口：委托给 [XFallbackResolver] 执行「无 Cookie 公开源优先 → 登录态会话兜底」策略链。
class IosXVideoResolver {
  IosXVideoResolver({
    required XPublicVideoResolver publicResolver,
    XThirdPartyApiResolver? fxTwitterResolver,
    XThirdPartyApiResolver? vxTwitterResolver,
    Future<List<String>?> Function(Uri)? sessionResolver,
  }) : _fallbackResolver = XFallbackResolver(
         publicResolver: publicResolver,
         fxTwitterResolver: fxTwitterResolver,
         vxTwitterResolver: vxTwitterResolver,
         sessionResolver: sessionResolver,
       );

  final XFallbackResolver _fallbackResolver;

  Future<List<SourceResource>> resolve(http.Client client, Uri page) {
    return _fallbackResolver.resolve(client, page);
  }
}
