import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videodownloader/source_parser/downloaded_file_store.dart';
import 'package:videodownloader/source_parser/downloaded_file_tile.dart';
import 'package:videodownloader/source_parser/file_transfer/file_transfer_page.dart';

import 'file_transfer_test_support.dart';

void main() {
  testWidgets('selection mode keeps the file thumbnail visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadedFileTile(
            file: DownloadedFile('/Documents/photo.jpg', 4, DateTime(2026)),
            selecting: true,
            selected: false,
            onToggle: () {},
            onOpen: () {},
            onShare: () {},
            onDelete: () {},
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('move menu opens the transfer action without deleting', (
    tester,
  ) async {
    var moved = false;
    var deleted = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadedFileTile(
            file: DownloadedFile('/Documents/video.mp4', 4, DateTime(2026)),
            onOpen: () {},
            onShare: () {},
            onDelete: () => deleted = true,
            onMove: () => moved = true,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('文件操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到硬盘'));
    await tester.pumpAndSettle();
    expect(moved, isTrue);
    expect(deleted, isFalse);
  });

  testWidgets('deletion requires inspection action and a second confirmation', (
    tester,
  ) async {
    final fixture = TransferFixture();
    await tester.runAsync(fixture.initialize);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: FileTransferPage(
            files: fixture.files,
            store: fixture.store,
            queue: fixture.queue,
          ),
        ),
      );
      expect(find.text('我已检查，删除源文件'), findsNothing);
      await tester.tap(find.text('选择硬盘目标目录'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('开始传输'));
        await _until(
          () => find.text('传输完成，源文件已保留').evaluate().isNotEmpty,
          pump: () => tester.pump(),
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('传输完成，源文件已保留'), findsOneWidget);
      expect(fixture.source.existsSync(), isTrue);
      await tester.ensureVisible(find.text('我已检查，删除源文件'));
      await tester.tap(find.text('我已检查，删除源文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(fixture.source.existsSync(), isTrue);
      await tester.tap(find.text('我已检查，删除源文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除源文件'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => _until(
          () => find.text('移动完成，源文件已删除').evaluate().isNotEmpty,
          pump: () => tester.pump(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('移动完成，源文件已删除'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(fixture.dispose);
    }
  });
}

Future<void> _until(
  bool Function() condition, {
  Future<void> Function()? pump,
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw TimeoutException('等待测试文件操作超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
    await pump?.call();
  }
}
