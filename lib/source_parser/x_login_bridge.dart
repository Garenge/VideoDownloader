import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class XLoginBridge {
  XLoginBridge._();

  static const MethodChannel _channel = MethodChannel(
    'videodownloader/x_login',
  );

  static Future<bool> openLogin() async {
    return await _channel.invokeMethod<bool>('login') ?? false;
  }

  static Future<bool?> isAuthenticated() async {
    try {
      return await _channel.invokeMethod<bool>('isAuthenticated');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> accountStatus() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('accountStatus');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> logout() async {
    await _channel.invokeMethod<void>('logout');
  }

  static Future<void> configureIosProxy(String? spec) async {
    if (!Platform.isIOS) return;
    await _channel.invokeMethod<void>('configureProxy', spec);
  }

  static Future<List<String>?> resolveIosVideo(Uri page) =>
      resolveSessionMedia(page);

  /// 使用已登录的原生 WebView 会话解析 X 帖子媒体（支持 iOS 与 macOS）。
  /// 未登录或当前平台不支持时返回 `null`，由上层决定是否继续降级。
  static Future<List<String>?> resolveSessionMedia(Uri page) async {
    if (!(Platform.isIOS || Platform.isMacOS)) return null;
    final authenticated = await isAuthenticated().timeout(
      const Duration(milliseconds: 500),
      onTimeout: () => null,
    );
    if (authenticated != true) return null;
    try {
      return await _channel.invokeListMethod<String>(
        'resolveVideo',
        page.toString(),
      );
    } on MissingPluginException {
      return null;
    }
  }

  static Future<String> publicMediaToken(String statusId) async {
    final token = await _channel.invokeMethod<String>('xToken', statusId);
    if (token == null || token.isEmpty) {
      throw StateError('X 公开媒体解析模块未就绪');
    }
    return token;
  }

  static Future<String> fetchLikesJson({String? cursor}) async {
    final response = await _channel.invokeMethod<String>('fetchLikes', {
      'cursor': ?cursor,
    });
    if (response == null || response.isEmpty) {
      throw StateError('X 点赞页面没有返回数据');
    }
    return response;
  }

  static Future<void> cancelLikes() async {
    try {
      await _channel.invokeMethod<void>('cancelLikes');
    } on MissingPluginException {
      // The likes entry is only enabled on supported platforms.
    } on PlatformException catch (error) {
      debugPrint(
        'x_login_bridge.dart#cancelLikes: cancel failed code=${error.code}',
      );
    }
  }

  static Future<T?> withCookieFile<T>(
    Future<T> Function(String cookieFilePath) action,
  ) async {
    String? cookieText;
    try {
      cookieText = await _channel.invokeMethod<String>('exportCookies');
    } on MissingPluginException {
      return null;
    } on FlutterError {
      return null;
    }
    final hasCookie = cookieText
        ?.split('\n')
        .any(
          (line) =>
              line.startsWith('#HttpOnly_') ||
              (line.isNotEmpty && !line.startsWith('#')),
        );
    if (cookieText == null || hasCookie != true) {
      return null;
    }

    final directory = await Directory.systemTemp.createTemp(
      'videodownloader-x-',
    );
    final cookieFile = File('${directory.path}/cookies.txt');
    try {
      await cookieFile.create(exclusive: true);
      await cookieFile.writeAsString(cookieText, flush: true);
      return await action(cookieFile.path);
    } finally {
      await directory.delete(recursive: true);
    }
  }

  static Future<String> readCookieFile(String path) async {
    return File(path).readAsString();
  }
}
