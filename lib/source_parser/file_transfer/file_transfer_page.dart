import 'package:flutter/material.dart';

import '../download_queue_controller.dart';
import '../downloaded_file_store.dart';
import 'file_transfer_controller.dart';
import 'file_transfer_progress.dart';
import 'file_transfer_result_card.dart';
import 'file_transfer_source_cleanup.dart';
import 'file_transfer_status_card.dart';

class FileTransferPage extends StatefulWidget {
  const FileTransferPage({
    super.key,
    required this.files,
    required this.store,
    required this.queue,
  });

  final List<DownloadedFile> files;
  final DownloadedFileStore store;
  final DownloadQueueController queue;

  @override
  State<FileTransferPage> createState() => _FileTransferPageState();
}

class _FileTransferPageState extends State<FileTransferPage> {
  late final _controller = FileTransferController(
    files: List.unmodifiable(widget.files),
    cleanup: FileTransferSourceCleanup(
      store: widget.store,
      queue: widget.queue,
    ),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认已检查硬盘文件？'),
        content: const Text('确认硬盘中的文件全部正常后，将删除本次传输的源文件及对应下载记录。此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除源文件'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _controller.deleteSources();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => PopScope(
      // 传输或删除期间保留页面，避免丢失回执或出现后台继续写入。
      canPop: !_controller.busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('移动到硬盘')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '已选 ${widget.files.length} 个文件 · '
              '${transferSize(widget.files.fold<int>(0, (sum, file) => sum + file.size))}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            const Text(
              '先将文件传到硬盘，检查后再手动删除源文件。'
              '目标目录有同名文件时，会在新文件传输并校验通过后覆盖。'
              '请选择外接硬盘的普通文件夹；传输期间保持 App 在前台，不要拔出硬盘。',
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _controller.busy || _controller.completed
                  ? null
                  : _controller.selectDirectory,
              icon: const Icon(Icons.folder_open),
              label: Text(_controller.selecting ? '正在选择…' : '选择硬盘目标目录'),
            ),
            if (_controller.directory != null)
              SelectableText('目标：${_controller.directory}'),
            if (!_controller.completed) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _controller.busy || _controller.directory == null
                    ? null
                    : _controller.start,
                child: Text(_controller.status == null ? '开始传输' : '重新传输全部文件'),
              ),
              if (_controller.status != null)
                const Text('重新传输会覆盖目标目录中的同名文件，不再新增编号副本。'),
            ],
            if (_controller.running || _controller.status != null)
              FileTransferStatusCard(controller: _controller),
            if (_controller.running)
              TextButton(
                onPressed: _controller.stopping ? null : _controller.cancel,
                child: const Text('停止传输，保留源文件'),
              ),
            if (_controller.error != null) ...[
              const SizedBox(height: 12),
              Text(
                _controller.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              Text(
                '源文件全部保留。硬盘中已完成 ${_controller.receipts.length} 个文件，当前未完成文件会尽量清理。',
              ),
            ],
            if (_controller.completed)
              FileTransferResultCard(
                controller: _controller,
                onDelete: _confirmDelete,
              ),
          ],
        ),
      ),
    ),
  );
}
