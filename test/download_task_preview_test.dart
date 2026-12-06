import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videodownloader/source_parser/download_history_store.dart';
import 'package:videodownloader/source_parser/download_queue_panel.dart';
import 'package:videodownloader/source_parser/download_task_preview.dart';
import 'package:videodownloader/source_parser/player/local_image_page.dart';
import 'package:videodownloader/source_parser/player/local_video_page.dart';

void main() {
  testWidgets('history opens images and videos in the existing media pages', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('task-preview-');
    addTearDown(() => directory.deleteSync(recursive: true));
    for (final extension in ['jpg', 'mp4']) {
      final file = File('${directory.path}/preview.$extension')
        ..writeAsBytesSync([0]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => DownloadHistoryPanel(
                records: [
                  DownloadHistoryRecord(
                    fileName: 'preview.$extension',
                    filePath: file.path,
                    sourceUrl: 'https://example.com',
                    completedAt: DateTime(2026),
                  ),
                ],
                onOpenFolder: (_) {},
                onConvertToMp4: (_) {},
                onClear: () {},
                onOpen: (record) =>
                    openDownloadTaskPreview(context, record.filePath),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('preview.$extension'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byType(extension == 'jpg' ? LocalImagePage : LocalVideoPage),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });

  testWidgets('missing files show feedback and keep the task page open', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openDownloadTaskPreview(
                context,
                '/missing-download-task/file.mp4',
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(find.textContaining('文件已被移动或删除'), findsOneWidget);
    expect(find.byType(LocalVideoPage), findsNothing);
    expect(find.text('打开'), findsOneWidget);
  });
}
