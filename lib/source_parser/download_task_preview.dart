import 'dart:io';

import 'package:flutter/material.dart';

import 'downloaded_file_actions.dart';
import 'downloaded_file_store.dart';
import 'player/local_image_page.dart';
import 'player/local_video_page.dart';

Future<void> openDownloadTaskPreview(BuildContext context, String path) async {
  try {
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file) {
      throw const FileSystemException('文件已被移动或删除');
    }
    if (!context.mounted) return;
    final file = DownloadedFile(path, stat.size, stat.modified);
    await _openMedia(context, file);
  } on Object catch (error) {
    debugPrint(
      'download_task_preview.dart#openDownloadTaskPreview: 打开下载文件失败 error=$error',
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('无法打开文件：$error')));
  }
}

Future<void> _openMedia(BuildContext context, DownloadedFile file) async {
  if (!file.isVideo && !file.isImage) {
    await DownloadedFileActions.open(file);
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => file.isVideo
          ? LocalVideoPage(file: file)
          : LocalImagePage(file: file),
    ),
  );
}
