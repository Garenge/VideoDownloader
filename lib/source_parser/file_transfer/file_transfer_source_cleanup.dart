import 'dart:io';

import 'package:flutter/foundation.dart';

import '../download_queue_controller.dart';
import '../downloaded_file_store.dart';

class FileTransferSourceCleanup {
  FileTransferSourceCleanup({required this.store, required this.queue});

  final DownloadedFileStore store;
  final DownloadQueueController queue;
  final Map<String, FileStat> _snapshots = {};
  final Set<String> removed = {};

  Future<void> capture(List<DownloadedFile> files) async {
    _snapshots.clear();
    for (final file in files) {
      final stat = await File(file.path).stat();
      if (stat.type != FileSystemEntityType.file) {
        throw FileSystemException('源文件不存在', file.path);
      }
      _snapshots[file.path] = stat;
    }
  }

  Future<List<String>> delete(
    List<DownloadedFile> files,
    VoidCallback onProgress,
  ) async {
    final errors = <String>[];
    for (final file in files) {
      if (removed.contains(file.path)) continue;
      try {
        await _deleteUnchanged(file);
        await queue.removeFileRecords(file.path);
        removed.add(file.path);
      } on Object catch (error) {
        debugPrint(
          'file_transfer_source_cleanup.dart#delete: '
          '删除源文件失败 path=${file.path} error=$error',
        );
        errors.add('${file.name}：$error');
      }
      onProgress();
    }
    return errors;
  }

  Future<void> _deleteUnchanged(DownloadedFile file) async {
    final before = _snapshots[file.path];
    final now = await File(file.path).stat();
    // 用户检查硬盘期间可能再次下载同一文件，禁止删除已经变化的源文件。
    if (now.type != FileSystemEntityType.notFound &&
        (before == null ||
            now.type != FileSystemEntityType.file ||
            before.size != now.size ||
            before.modified != now.modified ||
            before.changed != now.changed)) {
      throw const FileSystemException('源文件已发生变化，已保留，请重新传输后再删除');
    }
    await store.delete(file);
  }
}
