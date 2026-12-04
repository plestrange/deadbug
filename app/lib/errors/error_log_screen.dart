import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'error_log.dart';

/// What went wrong on this phone, newest first, to copy into a message.
class ErrorLogScreen extends StatefulWidget {
  const ErrorLogScreen({super.key, this.log});

  /// The phone's own log unless given another.
  final ErrorLog? log;

  @override
  State<ErrorLogScreen> createState() => _ErrorLogScreenState();
}

class _ErrorLogScreenState extends State<ErrorLogScreen> {
  ErrorLog get _log => widget.log ?? errorLog;
  late Future<List<LoggedError>> _entries = _log.entries();

  static String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  Future<void> _copy(List<LoggedError> entries) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(
      ClipboardData(
        text: [for (final e in entries.reversed) e.describe()].join('\n'),
      ),
    );
    messenger.showSnackBar(const SnackBar(content: Text('Error log copied')));
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the error log?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _log.clear();
    setState(() => _entries = _log.entries());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _entries,
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const <LoggedError>[];
        return Scaffold(
          appBar: AppBar(
            title: const Text('Error log'),
            actions: [
              if (entries.isNotEmpty) ...[
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy),
                  onPressed: () => _copy(entries),
                ),
                IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _clear,
                ),
              ],
            ],
          ),
          body: !snapshot.hasData
              ? const Center(child: CircularProgressIndicator())
              : entries.isEmpty
              ? const Center(child: Text('Nothing logged'))
              : ListView(
                  children: [
                    for (final e in entries.reversed) _Entry(e, _when(e.time)),
                  ],
                ),
        );
      },
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.entry, this.when);

  final LoggedError entry;
  final String when;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = [
      when,
      if (entry.route != null) entry.route!,
      if (entry.count > 1) '×${entry.count}',
    ].join(' · ');
    final title = Text(
      entry.message,
      maxLines: entry.opened ? 2 : 3,
      overflow: TextOverflow.ellipsis,
    );
    final icon = Icon(
      entry.opened ? Icons.restart_alt : Icons.error_outline,
      color: entry.opened ? scheme.onSurfaceVariant : scheme.error,
    );
    if (entry.opened) {
      return ListTile(leading: icon, title: title, subtitle: Text(when));
    }
    return ExpansionTile(
      leading: icon,
      title: title,
      subtitle: Text(subtitle),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          '${entry.message}\n\n${entry.stack ?? 'No stack trace'}',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
      ],
    );
  }
}
