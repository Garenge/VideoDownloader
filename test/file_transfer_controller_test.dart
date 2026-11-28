import 'package:flutter_test/flutter_test.dart';
import 'package:videodownloader/source_parser/file_transfer/file_transfer_progress.dart';

import 'file_transfer_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TransferFixture fixture;

  setUp(() async {
    fixture = TransferFixture();
    await fixture.initialize();
  });
  tearDown(() => fixture.dispose());

  test('transfer preserves sources until an explicit cleanup action', () async {
    final controller = fixture.controller();
    try {
      await controller.selectDirectory();
      await controller.start();
      expect(controller.completed, isTrue);
      expect(await fixture.source.exists(), isTrue);
      expect(controller.sourcesDeleted, isFalse);
      expect(fixture.queue.history, hasLength(1));
      await controller.deleteSources();
      expect(await fixture.source.exists(), isFalse);
      expect(controller.sourcesDeleted, isTrue);
      expect(controller.deleteErrors, isEmpty);
      expect(fixture.queue.history, isEmpty);
    } finally {
      controller.dispose();
    }
  });

  test(
    'failure, cancellation and incomplete receipts cannot delete sources',
    () async {
      for (final status in ['failed', 'cancelled', 'completed']) {
        fixture.resultStatus = status;
        fixture.omitReceipt = status == 'completed';
        final controller = fixture.controller();
        try {
          await controller.selectDirectory();
          await controller.start();
          expect(controller.completed, isFalse);
          await controller.deleteSources();
          expect(await fixture.source.exists(), isTrue);
          expect(controller.cleanup.removed, isEmpty);
        } finally {
          controller.dispose();
        }
      }
    },
  );

  test('source changed during manual inspection is preserved', () async {
    final controller = fixture.controller();
    try {
      await controller.selectDirectory();
      await controller.start();
      await fixture.source.writeAsBytes([5, 6, 7, 8, 9]);
      await controller.deleteSources();
      expect(await fixture.source.exists(), isTrue);
      expect(controller.sourcesDeleted, isFalse);
      expect(controller.deleteErrors.single, contains('已发生变化'));
    } finally {
      controller.dispose();
    }
  });

  test('main progress uses bytes and safely handles an empty batch size', () {
    const large = FileTransferProgress(
      bytes: 900,
      total: 1000,
      completed: 1,
      count: 10,
    );
    expect(large.fraction, 0.9);
    const empty = FileTransferProgress(total: 0, count: 2, completed: 1);
    expect(empty.fraction, 0.5);
  });
}
