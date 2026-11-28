import 'package:flutter/material.dart';

import 'file_transfer_controller.dart';

class FileTransferResultCard extends StatelessWidget {
  const FileTransferResultCard({
    super.key,
    required this.controller,
    required this.onDelete,
  });

  final FileTransferController controller;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            controller.sourcesDeleted ? '移动完成，源文件已删除' : '传输完成，源文件已保留',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          const Text(
            '请主动打开系统“文件”App，进入硬盘目标文件夹，检查文件数量和内容。'
            '确认全部正常后，再回来删除源文件。',
          ),
          const SizedBox(height: 12),
          SelectableText('目标目录：${controller.directory}'),
          const SizedBox(height: 12),
          if (!controller.sourcesDeleted)
            FilledButton.icon(
              onPressed: controller.busy ? null : onDelete,
              icon: const Icon(Icons.delete_outline),
              label: Text(
                controller.deleting
                    ? '正在删除 ${controller.cleanup.removed.length} / ${controller.files.length}'
                    : controller.deleteErrors.isEmpty
                    ? '我已检查，删除源文件'
                    : '重试删除剩余源文件',
              ),
            ),
          if (controller.deleteErrors.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('以下源文件未完成删除：\n${controller.deleteErrors.join('\n')}'),
          ],
          ExpansionTile(
            title: Text('查看硬盘中的 ${controller.receipts.length} 个目标文件'),
            children: [
              for (final item in controller.receipts)
                ListTile(
                  dense: true,
                  title: SelectableText(
                    Uri.file(item['targetPath'] as String).pathSegments.last,
                  ),
                ),
            ],
          ),
          if (!controller.sourcesDeleted)
            const Text('也可以返回并保留源文件。退出本页后，可在文件列表中自行删除。'),
        ],
      ),
    ),
  );
}
