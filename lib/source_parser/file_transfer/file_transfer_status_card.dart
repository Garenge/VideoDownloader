import 'package:flutter/material.dart';

import 'file_transfer_controller.dart';
import 'file_transfer_progress.dart';

class FileTransferStatusCard extends StatelessWidget {
  const FileTransferStatusCard({super.key, required this.controller});

  final FileTransferController controller;

  @override
  Widget build(BuildContext context) {
    final progress = controller.progress;
    final verifying = progress.phase == 'verifying';
    final seconds = controller.elapsed.elapsed.inSeconds;
    final elapsed = '${seconds ~/ 60} 分 ${seconds % 60} 秒';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              controller.running
                  ? controller.stopping
                        ? '正在停止…'
                        : verifying
                        ? '正在读回校验'
                        : '正在传输'
                  : controller.completed
                  ? '全部传输并校验完成'
                  : '传输已停止',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: progress.fraction),
            const SizedBox(height: 8),
            Text(
              '写入进度 ${(progress.fraction * 100).toStringAsFixed(1)}% · '
              '${transferSize(progress.bytes)} / ${transferSize(progress.total)}',
            ),
            Text('已校验 ${progress.completed} / ${controller.files.length} 个文件'),
            if (progress.name.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('第 ${progress.index} 个：${progress.name}'),
            ],
            if (verifying)
              Text('当前文件已校验 ${transferSize(progress.verifiedBytes)}'),
            const SizedBox(height: 8),
            Text('平均写入速度：${transferSize(progress.speed)}/s · 已用 $elapsed'),
            const Text('速度包含读源文件、写入与同步，不含目标读回校验。'),
          ],
        ),
      ),
    );
  }
}
