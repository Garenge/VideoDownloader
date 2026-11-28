import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class DiskTransferTestPage extends StatefulWidget {
  const DiskTransferTestPage({super.key});

  @override
  State<DiskTransferTestPage> createState() => _DiskTransferTestPageState();
}

class _DiskTransferTestPageState extends State<DiskTransferTestPage> {
  static const _channel = MethodChannel('videodownloader/disk_transfer_test');
  int _sizeMB = 10;
  bool _running = false;
  String _status = '尚未测试';

  Future<void> _run() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _running = true;
      _status = '请选择目标目录；选择完成后生成文件、写入并读回校验，请保持 App 在前台。';
    });
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('run', {
        'sizeMB': _sizeMB,
      });
      if (!mounted) return;
      setState(() => _status = result == null ? '已取消测试' : _describe(result));
    } on Object catch (error) {
      debugPrint('disk_transfer_test_page.dart#_run: 硬盘测试失败 error=$error');
      if (mounted) {
        setState(() {
          _status = error is PlatformException
              ? '测试失败：${error.message ?? error.code}'
              : '测试失败：$error';
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  String _describe(Map<String, dynamic> result) {
    final bytes = (result['bytes'] as num).toDouble();
    final seconds = (result['seconds'] as num).toDouble();
    final speed = bytes / 1024 / 1024 / seconds;
    return '写入成功，SHA-256 读回校验通过\n'
        '大小：${(bytes / 1024 / 1024).toStringAsFixed(0)} MiB\n'
        '写入耗时：${seconds.toStringAsFixed(3)} 秒\n'
        '平均速度：${speed.toStringAsFixed(2)} MiB/s\n\n'
        '文件保留在目标目录，可自行删除：\n${result['path']}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('移动硬盘写入测试')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '先连接硬盘，并确认能在系统“文件”中看到它。\n'
          '直接选择硬盘上的普通文件夹，测试文件将写入所选目录。',
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          initialValue: _sizeMB,
          decoration: const InputDecoration(labelText: '测试文件大小'),
          items: [
            for (final size in [1, 10, 100, 512, 1024])
              DropdownMenuItem(value: size, child: Text('$size MiB')),
          ],
          onChanged: _running
              ? null
              : (value) => setState(() => _sizeMB = value!),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _running ? null : _run,
          icon: const Icon(Icons.drive_file_move_outline),
          label: Text(_running ? '正在测试…' : '选择目录并开始测试'),
        ),
        if (_running) const LinearProgressIndicator(),
        const SizedBox(height: 20),
        SelectableText(_status),
        const SizedBox(height: 20),
        const Text(
          '速度包含复制和系统同步，不含文件生成、目录选择与读回校验。'
          '小文件受缓存影响较大，可用 100 MiB 或更大文件复测；'
          '该结果是 App 观察到的写入速度，不代表硬盘物理落盘性能。'
          '每次生成新文件，不会移动或删除现有下载。',
        ),
      ],
    ),
  );
}
