/// Folders that group workouts and blocks in their lists. One set serves both
/// lists; each workout or block is in one folder or none. A folder shows as a
/// heading you can fold away, and an empty one is removed by the API.
library;

export '../models/folder.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../models/folder.dart';
import '../providers.dart';
import '../storage_keys.dart';

final foldersProvider = FutureProvider<List<Folder>>((ref) async {
  final json = await ref.watch(apiClientProvider).get('/folders') as List;
  return [for (final f in json) Folder.fromJson(f as Map<String, dynamic>)];
});

/// Everything that shows folders, after one changes.
void refreshFolders(WidgetRef ref) {
  ref.invalidate(foldersProvider);
  ref.invalidate(fetchedWorkoutsProvider);
  ref.invalidate(blocksProvider);
  ref.invalidate(workoutProvider);
}

/// What [pickFolder] picked: a folder, or none.
typedef FolderChoice = ({Folder? folder});

/// Ask which folder to file something in, with "New folder…" at the end.
/// Returns null if cancelled.
Future<FolderChoice?> pickFolder(
  BuildContext context,
  WidgetRef ref, {
  String? currentId,
}) => showDialog<FolderChoice>(
  context: context,
  builder: (context) => _FolderPicker(currentId: currentId),
);

class _FolderPicker extends ConsumerWidget {
  const _FolderPicker({this.currentId});

  final String? currentId;

  Future<void> _new(BuildContext context, WidgetRef ref) async {
    final name = await askFolderName(context, title: 'New folder');
    if (name == null || !context.mounted) return;
    try {
      final json = await ref.read(apiClientProvider).post('/folders', {
        'name': name,
      });
      ref.invalidate(foldersProvider);
      if (context.mounted) {
        Navigator.pop(context, (
          folder: Folder.fromJson(json as Map<String, dynamic>),
        ));
      }
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.statusCode == 0 ? 'No signal: not saved.' : e.message,
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(foldersProvider);
    Widget option(Folder? f) {
      final selected = f?.id == currentId;
      return ListTile(
        leading: Icon(
          f == null ? Icons.folder_off_outlined : Icons.folder_outlined,
        ),
        title: Text(f?.name ?? 'No folder'),
        trailing: selected ? const Icon(Icons.check) : null,
        selected: selected,
        onTap: () => Navigator.pop(context, (folder: f)),
      );
    }

    return AlertDialog(
      title: const Text('Folder'),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: SizedBox(
        width: 400,
        child: switch (folders) {
          AsyncData(:final value) => ListView(
            shrinkWrap: true,
            children: [
              for (final f in value) option(f),
              option(null),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('New folder…'),
                onTap: () => _new(context, ref),
              ),
            ],
          ),
          AsyncError() => const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Folders need signal. Try again when you have some.'),
          ),
          _ => const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// Ask for a folder's name; null if cancelled or left empty.
Future<String?> askFolderName(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        maxLength: 60,
        decoration: const InputDecoration(hintText: 'e.g. PT, Strength'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// The editor's Folder row: shows where it's filed; tap to change.
class FolderField extends ConsumerWidget {
  const FolderField({super.key, required this.folder, required this.onChanged});

  final Folder? folder;
  final ValueChanged<Folder?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.folder_outlined),
    title: const Text('Folder'),
    subtitle: Text(folder?.name ?? 'No folder'),
    trailing: const Icon(Icons.arrow_drop_down),
    onTap: () async {
      final choice = await pickFolder(context, ref, currentId: folder?.id);
      if (choice != null) onChanged(choice.folder);
    },
  );
}

/// Items grouped under folder headings, A to Z, then the ones in no folder.
/// With no folders at all it's just the items. Which headings are folded is
/// remembered on this device, separately for each list ([list]).
class FolderSections<T> extends ConsumerStatefulWidget {
  const FolderSections({
    super.key,
    required this.list,
    required this.items,
    required this.folderOf,
    required this.itemBuilder,
    this.first,
    this.manage = true,
    this.prefs,
  });

  /// "workouts" or "blocks".
  final String list;
  final List<T> items;
  final Folder? Function(T) folderOf;
  final Widget Function(T) itemBuilder;

  /// A folder's id to list first and open, even if it's folded: the folder of
  /// the workout a block is being picked for. Opening it isn't remembered.
  final String? first;

  /// Folder headings offer Rename and Delete; off in a picker.
  final bool manage;

  /// For tests.
  final SharedPreferencesAsync? prefs;

  @override
  ConsumerState<FolderSections<T>> createState() => _FolderSectionsState<T>();
}

/// The key for "Not in a folder" in the folded set.
const _none = '';

class _FolderSectionsState<T> extends ConsumerState<FolderSections<T>> {
  Set<String> _folded = {};

  /// [FolderSections.first] until its heading is tapped.
  late String? _open = widget.first;

  bool _isFolded(String id) => id != _open && _folded.contains(id);

  SharedPreferencesAsync get _prefs => widget.prefs ?? SharedPreferencesAsync();
  String get _key => '$foldedFoldersPrefix${widget.list}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final saved = await _prefs.getStringList(_key);
      if (mounted && saved != null) setState(() => _folded = saved.toSet());
    } catch (_) {
      // Nothing remembered: everything starts open.
    }
  }

  void _toggle(String id) {
    setState(() {
      if (id == _open) {
        // Shown open whatever was remembered, so a tap folds it.
        _open = null;
        _folded.add(id);
      } else if (!_folded.remove(id)) {
        _folded.add(id);
      }
    });
    _prefs.setStringList(_key, _folded.toList()).catchError((_) {});
  }

  Future<void> _rename(Folder f) async {
    final name = await askFolderName(
      context,
      title: 'Rename folder',
      initial: f.name,
    );
    if (name == null || name == f.name || !mounted) return;
    await _send(
      () =>
          ref.read(apiClientProvider).patch('/folders/${f.id}', {'name': name}),
    );
  }

  Future<void> _delete(Folder f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete the ${f.name} folder?'),
        content: const Text(
          'Only the folder goes. Its workouts and blocks move to Not in a '
          'folder.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete folder'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _send(() => ref.read(apiClientProvider).delete('/folders/${f.id}'));
  }

  Future<void> _send(Future<dynamic> Function() call) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await call();
      refreshFolders(ref);
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.statusCode == 0 ? 'No signal: not saved.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final byFolder = <String, (Folder, List<T>)>{};
    final loose = <T>[];
    for (final item in widget.items) {
      final f = widget.folderOf(item);
      if (f == null) {
        loose.add(item);
      } else {
        byFolder.putIfAbsent(f.id, () => (f, <T>[])).$2.add(item);
      }
    }
    if (byFolder.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final item in loose) widget.itemBuilder(item)],
      );
    }
    final sections = byFolder.values.toList()
      ..sort(
        (a, b) => (a.$1.id == widget.first) != (b.$1.id == widget.first)
            ? (a.$1.id == widget.first ? -1 : 1)
            : a.$1.name.toLowerCase().compareTo(b.$1.name.toLowerCase()),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (folder, items) in sections) ...[
          _Heading(
            name: folder.name,
            count: items.length,
            folded: _isFolded(folder.id),
            onToggle: () => _toggle(folder.id),
            onRename: widget.manage ? () => _rename(folder) : null,
            onDelete: widget.manage ? () => _delete(folder) : null,
          ),
          if (!_isFolded(folder.id))
            for (final item in items) widget.itemBuilder(item),
        ],
        if (loose.isNotEmpty) ...[
          _Heading(
            name: 'Not in a folder',
            count: loose.length,
            folded: _folded.contains(_none),
            onToggle: () => _toggle(_none),
          ),
          if (!_folded.contains(_none))
            for (final item in loose) widget.itemBuilder(item),
        ],
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.name,
    required this.count,
    required this.folded,
    required this.onToggle,
    this.onRename,
    this.onDelete,
  });

  final String name;
  final int count;
  final bool folded;
  final VoidCallback onToggle;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Icon(
                  folded ? Icons.chevron_right : Icons.expand_more,
                  semanticLabel: folded ? 'Show' : 'Hide',
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: name,
                      style: text.titleMedium,
                      children: [
                        TextSpan(
                          text: '  $count',
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (onRename != null)
                  PopupMenuButton<String>(
                    tooltip: 'Folder options',
                    icon: const Icon(Icons.more_horiz),
                    onSelected: (v) =>
                        v == 'rename' ? onRename!() : onDelete!(),
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete folder'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
