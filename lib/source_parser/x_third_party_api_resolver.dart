import 'dart:convert';

import 'package:http/http.dart' as http;

import 'download_file_naming.dart';
import 'source_resource.dart';
import 'x_media_url.dart';

enum XThirdPartyApiProvider {
  fxtwitter('api.fxtwitter.com', 'fxtwitter'),
  vxtwitter('api.vxtwitter.com', 'vxtwitter');

  const XThirdPartyApiProvider(this.host, this.label);

  final String host;
  final String label;
}

/// 无需登录 Cookie 的第三方 X 公开接口解析器（fxtwitter / vxtwitter）。
///
/// 复用调用方传入的 [http.Client]，自动继承应用内代理配置。
class XThirdPartyApiResolver {
  const XThirdPartyApiResolver({
    required this.provider,
    Duration requestTimeout = const Duration(seconds: 15),
  }) : _requestTimeout = requestTimeout;

  final XThirdPartyApiProvider provider;
  final Duration _requestTimeout;

  Future<List<SourceResource>> resolve(http.Client client, Uri page) async {
    final canonicalPath = _canonicalStatusPath(page);
    if (canonicalPath == null) {
      throw const SourceParserException('请输入 X / Twitter 帖子详情链接');
    }
    final statusId = _extractStatusId(canonicalPath)!;
    final apiUri = Uri.https(provider.host, canonicalPath);

    final response = await client
        .get(apiUri, headers: const {'User-Agent': 'VideoDownloader/1.0'})
        .timeout(_requestTimeout);

    if (response.statusCode == 429) {
      throw SourceParserException('${provider.label} 请求过于频繁（HTTP 429）');
    }
    if (response.statusCode != 200) {
      throw SourceParserException(
        '${provider.label} 解析失败：HTTP ${response.statusCode}',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw SourceParserException('${provider.label} 返回了无法解析的 JSON');
    }

    if (decoded is! Map) {
      throw SourceParserException('${provider.label} 返回了无法识别的数据结构');
    }

    final resources = switch (provider) {
      XThirdPartyApiProvider.fxtwitter => _extractFxTwitter(decoded, statusId),
      XThirdPartyApiProvider.vxtwitter => _extractVxTwitter(decoded, statusId),
    };

    if (resources.isEmpty) {
      throw SourceParserException('${provider.label} 未返回可下载的图片或 MP4');
    }

    final seen = <String>{};
    return withAttachmentSources(
      resources.where((item) => seen.add(item.url)).toList(),
      page,
    );
  }

  List<SourceResource> _extractFxTwitter(Map decoded, String statusId) {
    final data = decoded['data'];
    final tweet =
        _asMap(decoded['tweet']) ??
        _asMap(data is Map ? data['tweet'] : null) ??
        _asMap(data) ??
        decoded;
    final authorMap = _asMap(tweet['author']) ?? _asMap(tweet['user']);
    final screenName =
        authorMap?['screen_name']?.toString().trim() ??
        tweet['user_screen_name']?.toString().trim();

    final mediaNode = tweet['media'];
    final List<Object?> mediaItems;
    if (mediaNode is Map) {
      final all = mediaNode['all'];
      final photos = mediaNode['photos'];
      final videos = mediaNode['videos'];
      if (all is List) {
        mediaItems = all;
      } else {
        mediaItems = [
          if (photos is List) ...photos,
          if (videos is List) ...videos,
        ];
      }
    } else if (mediaNode is List) {
      mediaItems = mediaNode;
    } else {
      mediaItems = const [];
    }

    final resources = <SourceResource>[];
    for (final item in mediaItems.whereType<Map>()) {
      final rawType = item['type']?.toString().toLowerCase() ?? '';
      final url = _pickFxMediaUrl(item, rawType);
      if (url == null) continue;

      final resourceType = xMediaType(url);
      if (resourceType == null) continue;

      final normalizedUrl = resourceType == SourceResourceType.image
          ? originalXImageUrl(url)
          : url;
      final isGif =
          resourceType == SourceResourceType.video &&
          (rawType == 'gif' || isTwitterGifUrl(normalizedUrl));

      resources.add(
        _buildResource(
          url: normalizedUrl,
          type: resourceType,
          statusId: statusId,
          index: resources.length + 1,
          screenName: screenName,
          isGif: isGif,
        ),
      );
    }
    return resources;
  }

  String? _pickFxMediaUrl(Map item, String rawType) {
    if (rawType == 'photo' || rawType == 'image') {
      return item['url']?.toString();
    }
    // 若包含多码率 variants，优先选择码率最高的受信任 MP4。
    final variants = item['variants'];
    if (variants is List) {
      final mp4s =
          variants
              .whereType<Map>()
              .where(
                (v) =>
                    v['content_type'] == 'video/mp4' &&
                    xMediaType(v['url']?.toString() ?? '') ==
                        SourceResourceType.video,
              )
              .toList()
            ..sort(
              (a, b) => ((b['bitrate'] as num?)?.toInt() ?? 0).compareTo(
                (a['bitrate'] as num?)?.toInt() ?? 0,
              ),
            );
      if (mp4s.isNotEmpty) {
        return mp4s.first['url']?.toString();
      }
    }
    return item['url']?.toString();
  }

  List<SourceResource> _extractVxTwitter(Map decoded, String statusId) {
    final screenName = decoded['user_screen_name']?.toString().trim();
    final mediaItems = decoded['media_extended'];
    if (mediaItems is! List) return const [];

    final resources = <SourceResource>[];
    for (final item in mediaItems.whereType<Map>()) {
      final rawType = item['type']?.toString().toLowerCase() ?? '';
      final rawUrl = item['url']?.toString();
      if (rawUrl == null || rawUrl.isEmpty) continue;

      // vxtwitter 可能返回 `.jpg:orig`，先规范化再做安全域名校验。
      final candidateUrl = rawType == 'image' || rawType == 'photo'
          ? _safeNormalizeImageUrl(rawUrl)
          : rawUrl;
      final resourceType = xMediaType(candidateUrl);
      if (resourceType == null) continue;

      final normalizedUrl = resourceType == SourceResourceType.image
          ? originalXImageUrl(candidateUrl)
          : candidateUrl;
      final isGif =
          resourceType == SourceResourceType.video &&
          (rawType == 'gif' || isTwitterGifUrl(normalizedUrl));

      resources.add(
        _buildResource(
          url: normalizedUrl,
          type: resourceType,
          statusId: statusId,
          index: resources.length + 1,
          screenName: screenName,
          isGif: isGif,
        ),
      );
    }
    return resources;
  }

  SourceResource _buildResource({
    required String url,
    required SourceResourceType type,
    required String statusId,
    required int index,
    required String? screenName,
    required bool isGif,
  }) {
    final label = isGif ? '动图' : type.displayName;
    final subject = screenName != null && screenName.isNotEmpty
        ? '@$screenName/$statusId'
        : statusId;
    final sizeHint = isGif
        ? '${provider.label} 公开动图 (MP4) · 可转真 GIF'
        : '${provider.label} 公开${type.displayName} · 应用内下载';

    return SourceResource(
      title: 'X $label：$subject · $index',
      url: url,
      type: type,
      platform: SourcePlatform.x,
      host: Uri.parse(url).host,
      sizeHint: sizeHint,
    );
  }

  static String _safeNormalizeImageUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return rawUrl;
    final cleanedPath = uri.path.replaceFirst(RegExp(r':[a-zA-Z0-9_]+$'), '');
    return uri.replace(path: cleanedPath).toString();
  }

  static String? _canonicalStatusPath(Uri page) {
    final segments = page.pathSegments.where((s) => s.isNotEmpty).toList();
    final statusIndex = segments.indexOf('status');
    if (statusIndex < 0 || statusIndex + 1 >= segments.length) {
      return null;
    }
    final statusId = segments[statusIndex + 1];
    if (!RegExp(r'^\d+$').hasMatch(statusId)) {
      return null;
    }
    final handle = statusIndex > 0 ? segments.first.trim() : '';
    final normalizedHandle =
        handle.isEmpty || handle == 'i' || handle == 'status' ? 'i' : handle;
    return '/$normalizedHandle/status/$statusId';
  }

  static String? _extractStatusId(String canonicalPath) {
    return RegExp(r'/status/(\d+)').firstMatch(canonicalPath)?.group(1);
  }

  static Map? _asMap(Object? value) => value is Map ? value : null;
}
