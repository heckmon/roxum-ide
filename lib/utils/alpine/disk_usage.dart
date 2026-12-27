import 'package:material_ui/material_ui.dart';

import '../functions.dart';
import '../themes.dart';
import 'alpine.dart';

class AlpineDiskDialog extends StatefulWidget {
  final AppTheme theme;
  const AlpineDiskDialog({super.key, required this.theme});

  @override
  State<AlpineDiskDialog> createState() => AlpineDiskDialogState();
}

class AlpineDiskDialogState extends State<AlpineDiskDialog> {
  late final Future<_DiskInfo> _info = _load();
  bool _busy = false;

  Future<_DiskInfo> _load() async {
    final usage = await Alpine.readDiskUsage();
    final fileBytes = await Alpine.imageFileBytes();
    final blocker = await Alpine.expansionBlocker();
    return _DiskInfo(usage, fileBytes, blocker);
  }

  Future<void> _expand() async {
    setState(() => _busy = true);
    await Alpine.expandDisk(Alpine.expandStepBytes);
    if (!mounted) return;
    Navigator.pop(context);
    messengerKey.currentState?.showSnackBar(const SnackBar(
      content: Text('Disk expanded. It takes effect the next time Alpine starts.'),
    ));
  }

  String _fmt(int bytes) {
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
    return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final textColor = t.selectScreenCardTextColor;

    return AlertDialog(
      backgroundColor: t.editorPageDrawerBg,
      title: Text('Alpine disk', style: TextStyle(color: textColor)),
      content: FutureBuilder<_DiskInfo>(
        future: _info,
        builder: (context, snap) {
          if (snap.hasError) {
            return Text('Could not read disk: ${snap.error}',
                style: TextStyle(color: textColor));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final info = snap.data!;
          final total = info.usage.totalBytes;
          final used = total - info.usage.freeBytes;
          final pending = info.fileBytes > total;
          final blocker = info.blocker;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${_fmt(used)} used of ${_fmt(total)}',
                  style: TextStyle(color: textColor)),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: used / total),
              if (pending) ...[
                const SizedBox(height: 8),
                Text('Expanded to ${_fmt(info.fileBytes)}. Applies on next start.',
                    style: TextStyle(color: textColor.withAlpha(200))),
              ],
              if (blocker != null) ...[
                const SizedBox(height: 8),
                Text(blocker, style: const TextStyle(color: Colors.orange)),
              ],
              const SizedBox(height: 8),
              Text(
                '''
Expanding stops all Alpine terminals. Open sessions will close.

Note: The ${_fmt(total)} is the allowed size limit of alpine, not the occupied space. The actual disk usage is ${_fmt(used)}.
                ''',
                style: TextStyle(fontSize: 12, color: textColor.withAlpha(160)),
              ),
            ],
          );
        },
      ),
      actions: [
        ElevatedButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.white,
            padding: .symmetric(horizontal: 8),
            shape: RoundedRectangleBorder(
              borderRadius: .circular(8)
            )
          ),
          child: const Text('Close'),
        ),
        Padding(
          padding: const .only(left: 8),
          child: FutureBuilder<_DiskInfo>(
            future: _info,
            builder: (context, snap) {
              final blocked = !snap.hasData || snap.data!.blocker != null;
              return ElevatedButton(
                onPressed: (blocked || _busy) ? null : _expand,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade600,
                  foregroundColor: Colors.white,
                  padding: .symmetric(horizontal: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: .circular(8)
                  )
                ),
                child: _busy
                  ? const SizedBox(
                    width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                  : Text('Expand +${Alpine.expandStepBytes >> 30} GB'),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DiskInfo {
  final DiskUsage usage;
  final int fileBytes;
  final String? blocker;
  _DiskInfo(this.usage, this.fileBytes, this.blocker);
}