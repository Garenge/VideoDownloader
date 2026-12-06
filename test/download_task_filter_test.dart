import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videodownloader/source_parser/download_queue_controller.dart';
import 'package:videodownloader/source_parser/download_queue_panel.dart';
import 'package:videodownloader/source_parser/source_resource.dart';

DownloadTask taskFor(DownloadStatus status) => DownloadTask(
  id: status.name,
  resource: const SourceResource(
    title: 'test',
    url: 'https://example.com/video.mp4',
    type: SourceResourceType.video,
    platform: SourcePlatform.other,
    host: 'example.com',
    sizeHint: '',
  ),
  fileName: '${status.name}.mp4',
)..status = status;

void main() {
  testWidgets(
    'filters every status and updates counts without losing selection',
    (tester) async {
      final tasks = DownloadStatus.values.map(taskFor).toList();
      late StateSetter refresh;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                return SingleChildScrollView(
                  child: DownloadQueuePanel(
                    tasks: tasks,
                    onCancel: (_) {},
                    onRetry: (_) {},
                    onOpenFolder: (_) {},
                    onCopyLogs: (_) {},
                  ),
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('全部 (5)'), findsOneWidget);
      for (final status in DownloadStatus.values) {
        await tester.tap(
          find.byKey(ValueKey('download-filter-${status.name}')),
        );
        await tester.pump();
        for (final task in tasks) {
          expect(
            find.text(task.fileName),
            task.status == status ? findsOneWidget : findsNothing,
          );
        }
      }
      await tester.tap(find.byKey(const ValueKey('download-filter-pending')));
      refresh(() => tasks.first.status = DownloadStatus.completed);
      await tester.pump();
      expect(find.text('等待中 (0)'), findsOneWidget);
      expect(find.text('已完成 (2)'), findsOneWidget);
      expect(find.text('暂无符合条件的下载任务'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('download-filter-pending')),
            )
            .selected,
        isTrue,
      );
    },
  );

  testWidgets('only completed tasks open and retry keeps its own action', (
    tester,
  ) async {
    final completed = taskFor(DownloadStatus.completed)
      ..filePath = '/video.mp4';
    final failed = taskFor(DownloadStatus.failed);
    final opened = <DownloadTask>[];
    final retried = <DownloadTask>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadQueuePanel(
            tasks: [completed, failed],
            onCancel: (_) {},
            onRetry: retried.add,
            onOpenFolder: (_) {},
            onCopyLogs: (_) {},
            onOpen: opened.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text(failed.fileName));
    expect(opened, isEmpty);
    await tester.tap(find.text(completed.fileName));
    expect(opened, [completed]);
    await tester.tap(find.byTooltip('播放或预览'));
    expect(opened, [completed, completed]);
    await tester.tap(find.byTooltip('重试'));
    expect(retried, [failed]);
    expect(opened.length, 2);
  });
}
