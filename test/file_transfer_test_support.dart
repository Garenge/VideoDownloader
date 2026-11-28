import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videodownloader/source_parser/download_history_store.dart';
import 'package:videodownloader/source_parser/download_queue_controller.dart';
import 'package:videodownloader/source_parser/download_queue_store.dart';
import 'package:videodownloader/source_parser/downloaded_file_store.dart';
import 'package:videodownloader/source_parser/file_transfer/file_transfer_controller.dart';
import 'package:videodownloader/source_parser/file_transfer/file_transfer_source_cleanup.dart';

class TransferFixture {
  late final Directory root;
  late final File source;
  late final DownloadedFileStore store;
  late final DownloadQueueController queue;
  late final List<DownloadedFile> files;
  int nativeStarts = 0;
  String resultStatus = 'completed';
  bool omitReceipt = false;
  static const channel = MethodChannel('videodownloader/file_transfer');

  Future<void> initialize() async {
    root = await Directory.systemTemp.createTemp('transfer_test_');
    source = await File('${root.path}/video.mp4').writeAsBytes([1, 2, 3, 4]);
    store = DownloadedFileStore(
      directories: () async => [root],
      activePaths: () => {},
    );
    files = await store.scan();
    final history = DownloadHistoryStore(
      fileResolver: () async => File('${root.path}/history.json'),
    );
    await history.add(
      DownloadHistoryRecord(
        fileName: 'video.mp4',
        filePath: source.path,
        sourceUrl: 'https://example.com/video.mp4',
        completedAt: DateTime(2026),
      ),
    );
    queue = DownloadQueueController(
      downloadQueueStore: _QueueStore(),
      downloadHistoryStore: history,
    );
    await queue.ready;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'selectDirectory':
              return '/Volumes/Test';
            case 'start':
              nativeStarts++;
              return {
                'status': resultStatus,
                'message': '模拟传输结果',
                'files': [
                  if (!omitReceipt)
                    {
                      'sourcePath': source.path,
                      'targetPath': '/Volumes/Test/video.mp4',
                    },
                ],
              };
            default:
              return null;
          }
        });
  }

  FileTransferController controller() => FileTransferController(
    files: files,
    cleanup: FileTransferSourceCleanup(store: store, queue: queue),
  );

  Future<void> dispose() async {
    queue.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  }
}

class _QueueStore extends DownloadQueueStore {
  @override
  Future<List<DownloadTask>> load() async => [];
  @override
  Future<void> save(List<DownloadTask> tasks) async {}
}
