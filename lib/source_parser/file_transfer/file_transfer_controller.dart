import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../downloaded_file_store.dart';
import 'file_transfer_progress.dart';
import 'file_transfer_source_cleanup.dart';

class FileTransferController extends ChangeNotifier {
  FileTransferController({required this.files, required this.cleanup}) {
    _channel.setMethodCallHandler((call) async {
      if (!_disposed && running && call.method == 'progress') {
        progress = FileTransferProgress.fromMap(call.arguments as Map);
        notifyListeners();
      }
    });
  }

  final List<DownloadedFile> files;
  final FileTransferSourceCleanup cleanup;
  final _channel = const MethodChannel('videodownloader/file_transfer');
  final Stopwatch elapsed = Stopwatch();
  Timer? _timer;
  bool _disposed = false;
  bool selecting = false;
  bool running = false;
  bool deleting = false;
  bool stopping = false;
  String? directory;
  String? status;
  String? error;
  List<Map<String, dynamic>> receipts = [];
  List<String> deleteErrors = [];
  FileTransferProgress progress = const FileTransferProgress();

  bool get busy => selecting || running || deleting;
  bool get completed => status == 'completed';
  bool get sourcesDeleted =>
      completed && cleanup.removed.length == files.length;

  Future<void> selectDirectory() async {
    if (busy || completed) return;
    selecting = true;
    error = null;
    notifyListeners();
    try {
      directory =
          await _channel.invokeMethod<String>('selectDirectory') ?? directory;
    } on Object catch (exception) {
      error = _message(exception);
    } finally {
      selecting = false;
      notifyListeners();
    }
  }

  Future<void> start() async {
    if (busy || completed || directory == null) return;
    running = true;
    stopping = false;
    error = status = null;
    receipts = [];
    progress = const FileTransferProgress();
    elapsed.reset();
    elapsed.start();
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    notifyListeners();
    try {
      await cleanup.capture(files);
      final result = await _channel.invokeMapMethod<String, dynamic>('start', {
        'paths': files.map((file) => file.path).toList(),
      });
      if (result == null) throw StateError('未收到传输结果');
      receipts = (result['files'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final expected = files.map((file) => file.path).toSet();
      final received = receipts.map((item) => item['sourcePath']).toSet();
      // 删除入口必须同时满足原生整批成功与回执覆盖全部所选文件。
      status = result['status'] as String;
      if (completed &&
          (receipts.length != files.length || !setEquals(expected, received))) {
        throw StateError('传输回执不完整，源文件已保留');
      }
      if (!completed) error = result['message'] as String?;
    } on Object catch (exception) {
      status = 'failed';
      error = _message(exception);
    } finally {
      elapsed.stop();
      _timer?.cancel();
      running = false;
      notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (!running || stopping) return;
    stopping = true;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>('cancel');
    } on Object catch (exception) {
      error = _message(exception);
      stopping = false;
      notifyListeners();
    }
  }

  Future<void> deleteSources() async {
    if (!completed || busy || sourcesDeleted) return;
    deleting = true;
    notifyListeners();
    try {
      deleteErrors = await cleanup.delete(files, notifyListeners);
    } finally {
      deleting = false;
      notifyListeners();
    }
  }

  String _message(Object value) => value is PlatformException
      ? value.message ?? value.code
      : value.toString();

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _channel.setMethodCallHandler(null);
    unawaited(_release());
    super.dispose();
  }

  Future<void> _release() async {
    try {
      await _channel.invokeMethod<void>('release');
    } on Object catch (error) {
      debugPrint(
        'file_transfer_controller.dart#_release: 释放目录权限失败 error=$error',
      );
    }
  }
}
