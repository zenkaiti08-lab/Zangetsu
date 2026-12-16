import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../../core/hive/safe_box.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/ui/source_switcher.dart';

/// Device-local source folders, keyed by stable source IDs rather than names.
class SourceFolderStore {
  static const boxName = 'source_folders';
  static const _foldersKey = 'folders';
  static const _assignmentsKey = 'assignments';

  static Future<Box<dynamic>> _box() async =>
      Hive.isBoxOpen(boxName) ? Hive.box<dynamic>(boxName) : openBoxSafely<dynamic>(boxName);

  static const _defaultFolders = <String>[
    'Anime',
    'Movies & TV',
    'Manga',
    'NSFW',
  ];

  static Future<List<String>> folders() async {
    final box = await _box();
    final raw = box.get(_foldersKey);
    if (raw is List) return raw.whereType<String>().toList();
    // Seed once only. An intentionally emptied folder list stays empty.
    await box.put(_foldersKey, _defaultFolders);
    return List<String>.from(_defaultFolders);
  }

  static Future<Map<String, String>> assignments() async {
    final raw = (await _box()).get(_assignmentsKey);
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.key is String && e.value is String) e.key as String: e.value as String,
    };
  }

  static Future<void> create(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final current = await folders();
    if (current.any((f) => f.toLowerCase() == clean.toLowerCase())) {
      throw ArgumentError('A folder with that name already exists.');
    }
    await (await _box()).put(_foldersKey, [...current, clean]);
  }

  static Future<void> rename(String oldName, String newName) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    final current = await folders();
    if (current.any((f) => f != oldName && f.toLowerCase() == clean.toLowerCase())) {
      throw ArgumentError('A folder with that name already exists.');
    }
    final index = current.indexOf(oldName);
    if (index < 0) return;
    current[index] = clean;
    final box = await _box();
    await box.put(_foldersKey, current);
    final map = await assignments();
    for (final id in map.keys.toList()) {
      if (map[id] == oldName) map[id] = clean;
    }
    await box.put(_assignmentsKey, map);
  }

  static Future<void> delete(String name) async {
    final box = await _box();
    final current = await folders()..remove(name);
    await box.put(_foldersKey, current);
    final map = await assignments()..removeWhere((_, folder) => folder == name);
    await box.put(_assignmentsKey, map);
  }

  static Future<void> move(String sourceId, String? folder) async {
    final box = await _box();
    final map = await assignments();
    if (folder == null) {
      map.remove(sourceId);
    } else {
      map[sourceId] = folder;
    }
    await box.put(_assignmentsKey, map);
  }
}

/// Folders use categorizedSources(), so existing NSFW privacy rules still apply.
class SourceFoldersScreen extends StatefulWidget {
  const SourceFoldersScreen({super.key});

  @override
  State<SourceFoldersScreen> createState() => _SourceFoldersScreenState();
}

class _SourceFoldersScreenState extends State<SourceFoldersScreen> {
  List<String> _folders = [];
  Map<String, String> _assignments = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final folders = await SourceFolderStore.folders();
      final assignments = await SourceFolderStore.assignments();
      if (!mounted) return;
      setState(() {
        _folders = folders;
        _assignments = assignments;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load folders: $error';
      });
    }
  }

  List<({String id, String label, String? repo, String? icon})> get _sources {
    final b = categorizedSources();
    final all = [...b.anime, ...b.movies, ...b.nsfw, ...b.manga, ...b.novel];
    final unique = <String, ({String id, String label, String? repo, String? icon})>{};
    for (final source in all) {
      unique[source.id] = source;
    }
    return unique.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  }

  Future<void> _editFolder({String? oldName}) async {
    final controller = TextEditingController(text: oldName ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(oldName == null ? 'Create folder' : 'Rename folder'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(hintText: 'Folder name', counterText: ''),
          onSubmitted: (text) => Navigator.pop(dialogContext, text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(oldName == null ? 'Create' : 'Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    try {
      if (oldName == null) {
        await SourceFolderStore.create(value);
      } else {
        await SourceFolderStore.rename(oldName, value);
      }
      await _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('ArgumentError: ', ''))),
        );
      }
    }
  }

  Future<void> _deleteFolder(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete folder?'),
        content: Text('Delete "$name"? Its sources will become unfiled.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      await SourceFolderStore.delete(name);
      await _reload();
    }
  }

  Widget _sourceTile(({String id, String label, String? repo, String? icon}) source) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 8),
      title: Text(source.label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: AppText.headline.copyWith(fontSize: 14)),
      subtitle: source.repo == null ? null : Text(source.repo!),
      trailing: PopupMenuButton<String>(
        tooltip: 'Move source',
        icon: const Icon(Icons.drive_file_move_outline_rounded),
        onSelected: (value) async {
          await SourceFolderStore.move(source.id, value == '__unfiled__' ? null : value);
          await _reload();
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: '__unfiled__', child: Text('Unfiled')),
          for (final folder in _folders) PopupMenuItem(value: folder, child: Text(folder)),
        ],
      ),
    );
  }

  Widget _section(String title,
      List<({String id, String label, String? repo, String? icon})> sources,
      {String? folderName}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18)),
      child: Column(children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 8),
          child: Row(children: [
            Expanded(child: Text(title, style: AppText.headline.copyWith(fontSize: 15))),
            Text('${sources.length}', style: AppText.caption),
            if (folderName != null)
              PopupMenuButton<String>(
                tooltip: 'Folder options',
                onSelected: (value) => value == 'rename'
                    ? _editFolder(oldName: folderName)
                    : _deleteFolder(folderName),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
          ]),
        ),
        if (sources.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Align(alignment: AlignmentDirectional.centerStart,
                child: Text('No sources here yet.', style: AppText.caption)),
          )
        else
          for (var i = 0; i < sources.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.hairline),
            _sourceTile(sources[i]),
          ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    final visibleIds = sources.map((s) => s.id).toSet();
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('Custom folders'),
        backgroundColor: AppColors.bg,
        actions: [IconButton(
          tooltip: 'Create folder',
          onPressed: () => _editFolder(),
          icon: const Icon(Icons.create_new_folder_outlined),
        )],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Text('Organize installed sources into folders. Changes are saved on this device.',
                        style: AppText.caption),
                    const SizedBox(height: 16),
                    if (_folders.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text('Create your first folder, then move sources using the folder icon.',
                            style: AppText.caption),
                      ),
                    for (final folder in _folders)
                      _section(folder, sources.where((s) => _assignments[s.id] == folder).toList(),
                          folderName: folder),
                    _section('Unfiled', sources.where((s) =>
                        !_folders.contains(_assignments[s.id])).toList()),
                    if (sources.isEmpty)
                      const Padding(padding: EdgeInsets.all(20),
                          child: Text('No visible installed sources.')),
                    if (_assignments.keys.any((id) => !visibleIds.contains(id)))
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('Some saved assignments belong to sources that are disabled, unavailable, or hidden by privacy settings. They remain saved.',
                            style: AppText.caption),
                      ),
                  ],
                ),
    );
  }
}
