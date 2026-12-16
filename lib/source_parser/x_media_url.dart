import 'source_resource.dart';

/// Accept only X attachment hosts and paths, excluding avatars and previews.
SourceResourceType? xMediaType(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return null;
  }
  if (uri.host == 'video.twimg.com' || uri.host.endsWith('.video.twimg.com')) {
    return uri.path.toLowerCase().endsWith('.mp4')
        ? SourceResourceType.video
        : null;
  }
  if (uri.host == 'pbs.twimg.com' && uri.path.startsWith('/media/')) {
    final format =
        uri.queryParameters['format'] ?? uri.path.split('.').last.toLowerCase();
    if (const {'jpg', 'jpeg', 'png', 'webp', 'gif'}.contains(format)) {
      return SourceResourceType.image;
    }
  }
  return null;
}

bool isTwitterGifUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return false;
  }
  final isVideoHost =
      uri.host == 'video.twimg.com' || uri.host.endsWith('.video.twimg.com');
  if (!isVideoHost) {
    return false;
  }
  final lowerPath = uri.path.toLowerCase();
  return lowerPath.endsWith('.mp4') &&
      (lowerPath.contains('tweet_video') || lowerPath.contains('animated_gif'));
}

String originalXImageUrl(String value) {
  final uri = Uri.parse(value);
  final query = Map<String, String>.of(uri.queryParameters);
  final format = query.remove('format');
  // 兼容 vxtwitter 等接口可能返回的 `.jpg:orig` / `.png:large` 形式后缀。
  final cleanedPath = uri.path.replaceFirst(RegExp(r':[a-zA-Z0-9_]+$'), '');
  final path = format != null && !cleanedPath.split('/').last.contains('.')
      ? '$cleanedPath.$format'
      : cleanedPath;
  return uri
      .replace(path: path, queryParameters: {...query, 'name': 'orig'})
      .toString();
}
