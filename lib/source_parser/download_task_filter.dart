import 'package:flutter/material.dart';

import 'download_queue_controller.dart';

class DownloadTaskFilter extends StatefulWidget {
  const DownloadTaskFilter({
    super.key,
    required this.tasks,
    required this.builder,
  });

  final List<DownloadTask> tasks;
  final Widget Function(BuildContext, List<DownloadTask>) builder;

  @override
  State<DownloadTaskFilter> createState() => _DownloadTaskFilterState();
}

class _DownloadTaskFilterState extends State<DownloadTaskFilter> {
  DownloadStatus? _status;

  @override
  Widget build(BuildContext context) {
    final visible = widget.tasks
        .where((task) => _status == null || task.status == _status)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _chip(null),
            for (final status in DownloadStatus.values) _chip(status),
          ],
        ),
        const SizedBox(height: 10),
        widget.builder(context, visible),
      ],
    );
  }

  Widget _chip(DownloadStatus? status) {
    final count = widget.tasks
        .where((task) => status == null || task.status == status)
        .length;
    final label = status == DownloadStatus.failed
        ? '已失败'
        : status?.displayName ?? '全部';
    return ChoiceChip(
      key: ValueKey('download-filter-${status?.name ?? 'all'}'),
      label: Text('$label ($count)'),
      selected: _status == status,
      onSelected: (_) => setState(() => _status = status),
    );
  }
}
