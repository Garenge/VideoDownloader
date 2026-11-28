class FileTransferProgress {
  const FileTransferProgress({
    this.phase = 'preparing',
    this.index = 0,
    this.count = 0,
    this.name = '',
    this.bytes = 0,
    this.total = 0,
    this.speed = 0,
    this.verifiedBytes = 0,
    this.completed = 0,
  });

  factory FileTransferProgress.fromMap(Map<dynamic, dynamic> value) =>
      FileTransferProgress(
        phase: value['phase'] as String,
        index: (value['index'] as num).toInt(),
        count: (value['count'] as num).toInt(),
        name: value['name'] as String,
        bytes: (value['bytes'] as num).toInt(),
        total: (value['total'] as num).toInt(),
        speed: (value['speed'] as num).toDouble(),
        verifiedBytes: (value['verifiedBytes'] as num).toInt(),
        completed: (value['completed'] as num).toInt(),
      );

  final String phase;
  final int index;
  final int count;
  final String name;
  final int bytes;
  final int total;
  final double speed;
  final int verifiedBytes;
  final int completed;

  double get fraction =>
      (total > 0
              ? bytes / total
              : count > 0
              ? completed / count
              : 0.0)
          .clamp(0.0, 1.0);
}

String transferSize(num bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
}
