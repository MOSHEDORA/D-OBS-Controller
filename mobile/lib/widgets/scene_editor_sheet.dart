import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../services/obs_client.dart';
import '../theme/obs_theme.dart';

const kObsFilterPresets = <(String kind, String label)>[
  ('color_filter_v2', 'Color Correction'),
  ('chroma_key_filter_v2', 'Chroma Key'),
  ('luma_key_filter_v2', 'Luma Key'),
  ('sharpness_filter_v2', 'Sharpen'),
  ('crop_filter', 'Crop / Pad'),
  ('scroll_filter', 'Scroll'),
  ('mask_filter_v2', 'Image Mask / Blend'),
  ('color_key_filter_v2', 'Color Key'),
  ('gain_filter', 'Gain'),
  ('noise_suppress_filter_v2', 'Noise Suppression'),
  ('noise_gate_filter', 'Noise Gate'),
  ('compressor_filter', 'Compressor'),
  ('expander_filter', 'Expander'),
  ('limiter_filter', 'Limiter'),
  ('basic_eq_filter', '3-Band Equalizer'),
];

/// Reusable desktop-style OBS Filters Manager (works on Sources, Scenes, & Audio Inputs).
class ObsFiltersSheet extends StatefulWidget {
  final ObsClientBase client;
  final String sourceName;
  final void Function(String msg, {bool error, bool success}) onNotify;

  const ObsFiltersSheet({
    super.key,
    required this.client,
    required this.sourceName,
    required this.onNotify,
  });

  @override
  State<ObsFiltersSheet> createState() => _ObsFiltersSheetState();
}

class _ObsFiltersSheetState extends State<ObsFiltersSheet> {
  List<Map<String, dynamic>> _filters = [];
  String _selectedKind = kObsFilterPresets.first.$1;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.client.call('GetSourceFilterList', {'sourceName': widget.sourceName});
      final raw = (res['filters'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _filters = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editFilter(Map<String, dynamic> f) async {
    final oldName = f['filterName']?.toString() ?? '';
    final nameCtrl = TextEditingController(text: oldName);
    Map<String, dynamic> curSettings = Map<String, dynamic>.from((f['filterSettings'] as Map?) ?? {});
    try {
      final full = await widget.client.call('GetSourceFilter', {
        'sourceName': widget.sourceName,
        'filterName': oldName,
      });
      if (full['filterSettings'] is Map) {
        curSettings = Map<String, dynamic>.from(full['filterSettings'] as Map);
      }
    } catch (_) {}

    final jsonCtrl = TextEditingController(text: const JsonEncoder.withIndent('  ').convert(curSettings));
    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Filter: $oldName', style: const TextStyle(fontSize: 14)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Filter Name')),
              const SizedBox(height: 10),
              TextField(
                controller: jsonCtrl,
                maxLines: 8,
                style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
                decoration: const InputDecoration(labelText: 'Filter Settings (JSON)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
            onPressed: () async {
              final newName = nameCtrl.text.trim();
              try {
                final parsed = jsonDecode(jsonCtrl.text) as Map<String, dynamic>;
                await widget.client.call('SetSourceFilterSettings', {
                  'sourceName': widget.sourceName,
                  'filterName': oldName,
                  'filterSettings': parsed,
                  'overlay': false,
                });
                if (newName.isNotEmpty && newName != oldName) {
                  await widget.client.call('SetSourceFilterName', {
                    'sourceName': widget.sourceName,
                    'filterName': oldName,
                    'newFilterName': newName,
                  });
                }
                if (ctx.mounted) Navigator.pop(ctx);
                widget.onNotify('Filter updated', success: true);
                _load();
              } catch (e) {
                widget.onNotify('Invalid JSON or error: $e', error: true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 18),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Filters: ${widget.sourceName}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            if (_loading)
              const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2)))
            else if (_filters.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('No filters applied yet.', textAlign: TextAlign.center, style: TextStyle(color: ObsColors.textMuted)),
              )
            else
              ...List.generate(_filters.length, (i) {
                final f = _filters[i];
                final name = f['filterName']?.toString() ?? '';
                final enabled = f['filterEnabled'] == true;
                return Container(
                  margin: const EdgeInsets.only(bottom: 5),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: ObsColors.bgSurface,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Row(
                    children: [
                      Checkbox(
                        value: enabled,
                        visualDensity: VisualDensity.compact,
                        onChanged: (v) async {
                          await widget.client.call('SetSourceFilterEnabled', {
                            'sourceName': widget.sourceName,
                            'filterName': name,
                            'filterEnabled': v == true,
                          });
                          setState(() => f['filterEnabled'] = v == true);
                        },
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                            Text(f['filterKind']?.toString() ?? '', style: const TextStyle(fontSize: 10, color: ObsColors.textMuted)),
                          ],
                        ),
                      ),
                      IconButton(
                        iconSize: 17,
                        visualDensity: VisualDensity.compact,
                        onPressed: i == 0
                            ? null
                            : () async {
                                await widget.client.call('SetSourceFilterIndex', {
                                  'sourceName': widget.sourceName,
                                  'filterName': name,
                                  'filterIndex': i - 1,
                                });
                                _load();
                              },
                        icon: const Icon(Icons.arrow_upward),
                      ),
                      IconButton(
                        iconSize: 17,
                        visualDensity: VisualDensity.compact,
                        onPressed: i == _filters.length - 1
                            ? null
                            : () async {
                                await widget.client.call('SetSourceFilterIndex', {
                                  'sourceName': widget.sourceName,
                                  'filterName': name,
                                  'filterIndex': i + 1,
                                });
                                _load();
                              },
                        icon: const Icon(Icons.arrow_downward),
                      ),
                      IconButton(
                        iconSize: 17,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _editFilter(f),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        iconSize: 17,
                        visualDensity: VisualDensity.compact,
                        color: const Color(0xFFFF8080),
                        onPressed: () async {
                          await widget.client.call('RemoveSourceFilter', {
                            'sourceName': widget.sourceName,
                            'filterName': name,
                          });
                          _load();
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                );
              }),
            const Divider(height: 20),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _selectedKind,
                    decoration: const InputDecoration(labelText: 'Add Filter'),
                    dropdownColor: ObsColors.bgDockHeader,
                    items: kObsFilterPresets
                        .map((p) => DropdownMenuItem(value: p.$1, child: Text(p.$2, style: const TextStyle(fontSize: 12.5))))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedKind = v ?? _selectedKind),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
                  onPressed: () async {
                    final label = kObsFilterPresets.firstWhere((p) => p.$1 == _selectedKind).$2;
                    final filterName = '$label ${_filters.length + 1}';
                    try {
                      await widget.client.call('CreateSourceFilter', {
                        'sourceName': widget.sourceName,
                        'filterName': filterName,
                        'filterKind': _selectedKind,
                      });
                      widget.onNotify('Added $filterName', success: true);
                      _load();
                    } catch (e) {
                      widget.onNotify('Failed: $e', error: true);
                    }
                  },
                  child: const Text('+ Add'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Full Scene Edit & Management Sheet (Rename, Duplicate with sources,
/// Transition Override, Scene Filters, Preview/Program, Projector, Delete).
class SceneEditorSheet extends StatefulWidget {
  final ObsClientBase client;
  final String sceneName;
  final List<String> transitions;
  final bool canDelete;
  final void Function(String msg, {bool error, bool success}) onNotify;
  final VoidCallback onChanged;

  const SceneEditorSheet({
    super.key,
    required this.client,
    required this.sceneName,
    required this.transitions,
    required this.canDelete,
    required this.onNotify,
    required this.onChanged,
  });

  @override
  State<SceneEditorSheet> createState() => _SceneEditorSheetState();
}

class _SceneEditorSheetState extends State<SceneEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _durCtrl;
  String _overrideTransition = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.sceneName);
    _durCtrl = TextEditingController(text: '300');
    _loadOverride();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _durCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadOverride() async {
    try {
      final res = await widget.client.call('GetSceneSceneTransitionOverride', {
        'sceneName': widget.sceneName,
      });
      if (!mounted) return;
      setState(() {
        _overrideTransition = res['transitionName']?.toString() ?? '';
        final d = (res['transitionDuration'] as num?)?.toInt();
        if (d != null) _durCtrl.text = '$d';
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _duplicateScene() async {
    final copyName = '${widget.sceneName} (Copy)';
    try {
      await widget.client.call('CreateScene', {'sceneName': copyName});
      final itemsRes = await widget.client.call('GetSceneItemList', {'sceneName': widget.sceneName});
      final items = (itemsRes['sceneItems'] as List?) ?? [];
      for (final raw in items) {
        final m = raw as Map;
        await widget.client.call('DuplicateSceneItem', {
          'sceneName': widget.sceneName,
          'sceneItemId': m['sceneItemId'],
          'destinationSceneName': copyName,
        });
      }
      widget.onChanged();
      if (mounted) Navigator.pop(context);
      widget.onNotify('Duplicated scene as "$copyName"', success: true);
    } catch (e) {
      widget.onNotify('Duplicate failed: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final transChoices = ['', ...widget.transitions];
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 18),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.edit_note, color: ObsColors.accent, size: 22),
                const SizedBox(width: 6),
                Expanded(child: Text('Edit Scene: ${widget.sceneName}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Scene Name'))),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
                  onPressed: () async {
                    final newName = _nameCtrl.text.trim();
                    if (newName.isEmpty || newName == widget.sceneName) return;
                    try {
                      await widget.client.call('SetSceneName', {'sceneName': widget.sceneName, 'newSceneName': newName});
                      widget.onChanged();
                      if (context.mounted) Navigator.pop(context);
                      widget.onNotify('Scene renamed to "$newName"', success: true);
                    } catch (e) {
                      widget.onNotify('Rename failed: $e', error: true);
                    }
                  },
                  child: const Text('Rename'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_loading) ...[
              const Text('TRANSITION OVERRIDE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary)),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: transChoices.contains(_overrideTransition) ? _overrideTransition : '',
                      decoration: const InputDecoration(labelText: 'Transition'),
                      dropdownColor: ObsColors.bgDockHeader,
                      items: transChoices
                          .map((t) => DropdownMenuItem(value: t, child: Text(t.isEmpty ? 'None (use global)' : t, style: const TextStyle(fontSize: 12.5))))
                          .toList(),
                      onChanged: (v) => setState(() => _overrideTransition = v ?? ''),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 86,
                    child: TextField(controller: _durCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(suffixText: 'ms')),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: () async {
                      await widget.client.call('SetSceneSceneTransitionOverride', {
                        'sceneName': widget.sceneName,
                        'transitionName': _overrideTransition,
                        if (_overrideTransition.isNotEmpty) 'transitionDuration': int.tryParse(_durCtrl.text) ?? 300,
                      });
                      widget.onNotify('Transition override saved', success: true);
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
            const Divider(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    widget.client.call('SetCurrentPreviewScene', {'sceneName': widget.sceneName});
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('Send to Preview'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    widget.client.call('SetCurrentProgramScene', {'sceneName': widget.sceneName});
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.live_tv, size: 16),
                  label: const Text('Send to Program'),
                ),
                OutlinedButton.icon(
                  onPressed: _duplicateScene,
                  icon: const Icon(Icons.copy_all, size: 16),
                  label: const Text('Duplicate Scene'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => ObsFiltersSheet(
                        client: widget.client,
                        sourceName: widget.sceneName,
                        onNotify: widget.onNotify,
                      ),
                    );
                  },
                  icon: const Icon(Icons.auto_fix_high, size: 16),
                  label: const Text('Scene Filters'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await widget.client.call('OpenSourceProjector', {'sourceName': widget.sceneName});
                    widget.onNotify('Opened projector on laptop for "${widget.sceneName}"', success: true);
                  },
                  icon: const Icon(Icons.cast_connected, size: 16),
                  label: const Text('Laptop Projector'),
                ),
                if (widget.canDelete)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFFF8080), side: const BorderSide(color: ObsColors.liveRed)),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Text('Delete Scene?'),
                          content: Text('Delete "${widget.sceneName}"?'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: ObsColors.liveRed, foregroundColor: Colors.white),
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await widget.client.call('RemoveScene', {'sceneName': widget.sceneName});
                        widget.onChanged();
                        if (context.mounted) Navigator.pop(context);
                        widget.onNotify('Deleted "${widget.sceneName}"');
                      }
                    },
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Delete'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
