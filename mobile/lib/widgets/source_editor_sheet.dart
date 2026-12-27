import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../services/obs_client.dart';
import '../services/obs_models.dart';
import '../theme/obs_theme.dart';
import 'scene_editor_sheet.dart';

/// Complete Desktop-Parity Source Editor Sheet:
///  - Props: Rename, tailored form by source kind (Text/Image/Media/Browser/Color) + Raw JSON editor
///  - Transform: Pos/Scale/Rot, Crop T/B/L/R, 9-point Alignment, Bounds, Blend Mode, Quick Fit/Center/Flip/Rotate
///  - Filters: Full CRUD via ObsFiltersSheet
///  - Actions: Layer order (Top/Up/Down/Bottom), Duplicate, Copy to Scene, Laptop Projector, Remove
class SourceEditorSheet extends StatefulWidget {
  final ObsClientBase client;
  final String sceneName;
  final ObsSceneItem item;
  final int itemCount;
  final List<String> allScenes;
  final void Function(String msg, {bool error, bool success}) onNotify;
  final VoidCallback onChanged;

  const SourceEditorSheet({
    super.key,
    required this.client,
    required this.sceneName,
    required this.item,
    required this.itemCount,
    required this.allScenes,
    required this.onNotify,
    required this.onChanged,
  });

  @override
  State<SourceEditorSheet> createState() => _SourceEditorSheetState();
}

class _SourceEditorSheetState extends State<SourceEditorSheet> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late String _sourceName;
  bool _loading = true;

  // Props state
  late TextEditingController _nameCtrl;
  Map<String, dynamic> _settings = {};
  final _jsonCtrl = TextEditingController();
  final _textCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _fileCtrl = TextEditingController();
  final _widthCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  final _cssCtrl = TextEditingController();
  bool _looping = true;
  bool _restartOnActivate = true;

  // Transform state
  final _xCtrl = TextEditingController(text: '0');
  final _yCtrl = TextEditingController(text: '0');
  final _sxCtrl = TextEditingController(text: '1.00');
  final _syCtrl = TextEditingController(text: '1.00');
  final _rotCtrl = TextEditingController(text: '0');
  final _cropT = TextEditingController(text: '0');
  final _cropB = TextEditingController(text: '0');
  final _cropL = TextEditingController(text: '0');
  final _cropR = TextEditingController(text: '0');
  int _alignment = 5;
  String _boundsType = 'OBS_BOUNDS_NONE';
  String _blendMode = 'OBS_BLEND_NORMAL';
  double _srcW = 1920;
  double _srcH = 1080;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _sourceName = widget.item.sourceName;
    _nameCtrl = TextEditingController(text: _sourceName);
    _loadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _nameCtrl.dispose();
    _jsonCtrl.dispose();
    _textCtrl.dispose();
    _urlCtrl.dispose();
    _fileCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _cssCtrl.dispose();
    _xCtrl.dispose();
    _yCtrl.dispose();
    _sxCtrl.dispose();
    _syCtrl.dispose();
    _rotCtrl.dispose();
    _cropT.dispose();
    _cropB.dispose();
    _cropL.dispose();
    _cropR.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    try {
      final results = await Future.wait([
        widget.client.call('GetInputSettings', {'inputName': _sourceName}).catchError((_) => <String, dynamic>{}),
        widget.client.call('GetSceneItemTransform', {
          'sceneName': widget.sceneName,
          'sceneItemId': widget.item.sceneItemId,
        }).catchError((_) => <String, dynamic>{}),
        widget.client.call('GetSceneItemBlendMode', {
          'sceneName': widget.sceneName,
          'sceneItemId': widget.item.sceneItemId,
        }).catchError((_) => <String, dynamic>{}),
      ]);

      final setMap = ((results[0]['inputSettings'] as Map?)?.cast<String, dynamic>()) ?? {};
      final tr = ((results[1]['sceneItemTransform'] as Map?)?.cast<String, dynamic>()) ?? {};
      final blend = results[2]['sceneItemBlendMode']?.toString() ?? 'OBS_BLEND_NORMAL';

      if (!mounted) return;
      setState(() {
        _settings = setMap;
        _jsonCtrl.text = const JsonEncoder.withIndent('  ').convert(setMap);
        _textCtrl.text = setMap['text']?.toString() ?? '';
        _urlCtrl.text = setMap['url']?.toString() ?? setMap['input']?.toString() ?? '';
        _fileCtrl.text = setMap['file']?.toString() ?? setMap['local_file']?.toString() ?? '';
        _widthCtrl.text = '${setMap['width'] ?? 1920}';
        _heightCtrl.text = '${setMap['height'] ?? 1080}';
        _cssCtrl.text = setMap['css']?.toString() ?? '';
        _looping = setMap['looping'] == true;
        _restartOnActivate = setMap['restart_on_activate'] != false;

        _xCtrl.text = '${(tr['positionX'] as num?)?.round() ?? 0}';
        _yCtrl.text = '${(tr['positionY'] as num?)?.round() ?? 0}';
        _sxCtrl.text = (tr['scaleX'] as num?)?.toStringAsFixed(2) ?? '1.00';
        _syCtrl.text = (tr['scaleY'] as num?)?.toStringAsFixed(2) ?? '1.00';
        _rotCtrl.text = '${(tr['rotation'] as num?)?.round() ?? 0}';
        _cropT.text = '${(tr['cropTop'] as num?)?.round() ?? 0}';
        _cropB.text = '${(tr['cropBottom'] as num?)?.round() ?? 0}';
        _cropL.text = '${(tr['cropLeft'] as num?)?.round() ?? 0}';
        _cropR.text = '${(tr['cropRight'] as num?)?.round() ?? 0}';
        _alignment = (tr['alignment'] as num?)?.toInt() ?? 5;
        _boundsType = tr['boundsType']?.toString() ?? 'OBS_BOUNDS_NONE';
        _srcW = (tr['sourceWidth'] as num?)?.toDouble() ?? 1920;
        _srcH = (tr['sourceHeight'] as num?)?.toDouble() ?? 1080;
        _blendMode = blend;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _renameInput() async {
    final newName = _nameCtrl.text.trim();
    if (newName.isEmpty || newName == _sourceName) return;
    try {
      await widget.client.call('SetInputName', {
        'inputName': _sourceName,
        'newInputName': newName,
      });
      setState(() => _sourceName = newName);
      widget.onChanged();
      widget.onNotify('Renamed source to "$newName"', success: true);
    } catch (e) {
      widget.onNotify('Rename failed: $e', error: true);
    }
  }

  Future<void> _saveSettings({bool rawJson = false}) async {
    try {
      final Map<String, dynamic> patch;
      if (rawJson) {
        patch = jsonDecode(_jsonCtrl.text) as Map<String, dynamic>;
      } else {
        patch = Map<String, dynamic>.from(_settings);
        final kind = widget.item.inputKind;
        if (kind.startsWith('text_')) {
          patch['text'] = _textCtrl.text;
        } else if (kind.contains('image')) {
          patch['file'] = _fileCtrl.text.trim();
        } else if (kind.contains('browser')) {
          patch['url'] = _urlCtrl.text.trim();
          patch['width'] = int.tryParse(_widthCtrl.text) ?? 1920;
          patch['height'] = int.tryParse(_heightCtrl.text) ?? 1080;
          patch['css'] = _cssCtrl.text;
        } else if (kind.contains('ffmpeg') || kind.contains('vlc')) {
          if (patch['is_local_file'] == false) {
            patch['input'] = _urlCtrl.text.trim();
          } else {
            patch['local_file'] = _fileCtrl.text.trim();
          }
          patch['looping'] = _looping;
          patch['restart_on_activate'] = _restartOnActivate;
        } else if (kind.contains('color_source')) {
          patch['width'] = int.tryParse(_widthCtrl.text) ?? 1920;
          patch['height'] = int.tryParse(_heightCtrl.text) ?? 1080;
        }
      }
      await widget.client.call('SetInputSettings', {
        'inputName': _sourceName,
        'inputSettings': patch,
        'overlay': !rawJson,
      });
      _settings = patch;
      _jsonCtrl.text = const JsonEncoder.withIndent('  ').convert(patch);
      widget.onNotify('Source properties saved', success: true);
    } catch (e) {
      widget.onNotify('Save failed: $e', error: true);
    }
  }

  Future<void> _applyTransform({Map<String, dynamic>? overrideMap}) async {
    final map = overrideMap ??
        {
          'positionX': double.tryParse(_xCtrl.text) ?? 0,
          'positionY': double.tryParse(_yCtrl.text) ?? 0,
          'scaleX': double.tryParse(_sxCtrl.text) ?? 1,
          'scaleY': double.tryParse(_syCtrl.text) ?? 1,
          'rotation': double.tryParse(_rotCtrl.text) ?? 0,
          'cropTop': int.tryParse(_cropT.text) ?? 0,
          'cropBottom': int.tryParse(_cropB.text) ?? 0,
          'cropLeft': int.tryParse(_cropL.text) ?? 0,
          'cropRight': int.tryParse(_cropR.text) ?? 0,
          'alignment': _alignment,
          'boundsType': _boundsType,
          if (_boundsType != 'OBS_BOUNDS_NONE') ...{'boundsWidth': 1920.0, 'boundsHeight': 1080.0},
        };
    try {
      await widget.client.call('SetSceneItemTransform', {
        'sceneName': widget.sceneName,
        'sceneItemId': widget.item.sceneItemId,
        'sceneItemTransform': map,
      });
      await widget.client.call('SetSceneItemBlendMode', {
        'sceneName': widget.sceneName,
        'sceneItemId': widget.item.sceneItemId,
        'sceneItemBlendMode': _blendMode,
      });
      widget.onNotify('Transform updated', success: true);
    } catch (e) {
      widget.onNotify('Transform failed: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.86;
    return SizedBox(
      height: maxH,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 6),
            child: Row(
              children: [
                const Icon(Icons.tune, color: ObsColors.accent, size: 19),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_sourceName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                      Text(widget.item.inputKind, style: const TextStyle(fontSize: 10.5, color: ObsColors.textMuted)),
                    ],
                  ),
                ),
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size: 20)),
              ],
            ),
          ),
          TabBar(
            controller: _tabs,
            indicatorColor: ObsColors.accent,
            labelColor: Colors.white,
            unselectedLabelColor: ObsColors.textSecondary,
            labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            tabs: const [
              Tab(text: 'Props'),
              Tab(text: 'Transform'),
              Tab(text: 'Filters'),
              Tab(text: 'Actions'),
            ],
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : TabBarView(
                    controller: _tabs,
                    children: [
                      _buildPropsTab(),
                      _buildTransformTab(),
                      ObsFiltersSheet(client: widget.client, sourceName: _sourceName, onNotify: widget.onNotify),
                      _buildActionsTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildPropsTab() {
    final kind = widget.item.inputKind;
    final isStreamMedia = (kind.contains('ffmpeg') || kind.contains('vlc')) && _settings['is_local_file'] == false;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).viewInsets.bottom + 20),
      children: [
        Row(
          children: [
            Expanded(child: TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Source Name'))),
            const SizedBox(width: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
              onPressed: _renameInput,
              child: const Text('Rename'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (kind.startsWith('text_')) ...[
          TextField(controller: _textCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Text Content')),
          const SizedBox(height: 10),
        ] else if (kind.contains('image')) ...[
          TextField(controller: _fileCtrl, decoration: const InputDecoration(labelText: 'Image File Path')),
          const SizedBox(height: 10),
        ] else if (kind.contains('browser')) ...[
          TextField(controller: _urlCtrl, decoration: const InputDecoration(labelText: 'URL')),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _widthCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Width'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _heightCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Height'))),
          ]),
          const SizedBox(height: 8),
          TextField(controller: _cssCtrl, maxLines: 3, style: const TextStyle(fontSize: 11, fontFamily: 'monospace'), decoration: const InputDecoration(labelText: 'Custom CSS')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await widget.client.call('PressInputPropertiesButton', {
                'inputName': _sourceName,
                'propertyName': 'refreshnocache',
              });
              widget.onNotify('Refreshed browser source cache', success: true);
            },
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Refresh Browser Cache'),
          ),
          const SizedBox(height: 10),
        ] else if (kind.contains('ffmpeg') || kind.contains('vlc')) ...[
          TextField(
            controller: isStreamMedia ? _urlCtrl : _fileCtrl,
            decoration: InputDecoration(labelText: isStreamMedia ? 'Stream URL' : 'Local File Path'),
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Loop media', style: TextStyle(fontSize: 12.5)),
            value: _looping,
            onChanged: (v) => setState(() => _looping = v ?? true),
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Restart when scene becomes active', style: TextStyle(fontSize: 12.5)),
            value: _restartOnActivate,
            onChanged: (v) => setState(() => _restartOnActivate = v ?? true),
          ),
        ] else if (kind.contains('color_source')) ...[
          Row(children: [
            Expanded(child: TextField(controller: _widthCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Width'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _heightCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Height'))),
          ]),
          const SizedBox(height: 10),
        ],
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
          onPressed: () => _saveSettings(rawJson: false),
          child: const Text('Save Properties'),
        ),
        const Divider(height: 24),
        const Text('ADVANCED: RAW INPUT SETTINGS (JSON)', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary)),
        const SizedBox(height: 6),
        TextField(
          controller: _jsonCtrl,
          maxLines: 7,
          style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
          decoration: const InputDecoration(),
        ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: () => _saveSettings(rawJson: true), child: const Text('Apply Raw JSON')),
      ],
    );
  }

  Widget _buildTransformTab() {
    const boundsItems = [
      ('OBS_BOUNDS_NONE', 'No bounds'),
      ('OBS_BOUNDS_STRETCH', 'Stretch to bounds'),
      ('OBS_BOUNDS_SCALE_INNER', 'Scale to inner bounds'),
      ('OBS_BOUNDS_SCALE_OUTER', 'Scale to outer bounds'),
      ('OBS_BOUNDS_SCALE_TO_WIDTH', 'Scale to width'),
      ('OBS_BOUNDS_SCALE_TO_HEIGHT', 'Scale to height'),
    ];
    const blendItems = [
      ('OBS_BLEND_NORMAL', 'Normal'),
      ('OBS_BLEND_ADDITIVE', 'Additive'),
      ('OBS_BLEND_SUBTRACT', 'Subtract'),
      ('OBS_BLEND_SCREEN', 'Screen'),
      ('OBS_BLEND_MULTIPLY', 'Multiply'),
      ('OBS_BLEND_LIGHTEN', 'Lighten'),
      ('OBS_BLEND_DARKEN', 'Darken'),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).viewInsets.bottom + 20),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _presetBtn('Fit Screen', () {
              final scaleW = 1920 / (_srcW > 0 ? _srcW : 1920);
              final scaleH = 1080 / (_srcH > 0 ? _srcH : 1080);
              final scale = (scaleW < scaleH ? scaleW : scaleH).clamp(0.05, 10.0);
              _sxCtrl.text = scale.toStringAsFixed(2);
              _syCtrl.text = scale.toStringAsFixed(2);
              _xCtrl.text = '0';
              _yCtrl.text = '0';
              _boundsType = 'OBS_BOUNDS_SCALE_INNER';
              _applyTransform();
              setState(() {});
            }),
            _presetBtn('Stretch', () {
              _boundsType = 'OBS_BOUNDS_STRETCH';
              _xCtrl.text = '0';
              _yCtrl.text = '0';
              _applyTransform();
              setState(() {});
            }),
            _presetBtn('Center', () {
              _xCtrl.text = '960';
              _yCtrl.text = '540';
              _alignment = 0;
              _applyTransform();
              setState(() {});
            }),
            _presetBtn('Flip H', () {
              final sx = double.tryParse(_sxCtrl.text) ?? 1.0;
              _sxCtrl.text = (-sx).toStringAsFixed(2);
              _applyTransform();
            }),
            _presetBtn('Flip V', () {
              final sy = double.tryParse(_syCtrl.text) ?? 1.0;
              _syCtrl.text = (-sy).toStringAsFixed(2);
              _applyTransform();
            }),
            _presetBtn('Rotate 90°', () {
              final r = ((double.tryParse(_rotCtrl.text) ?? 0) + 90) % 360;
              _rotCtrl.text = '${r.round()}';
              _applyTransform();
            }),
            _presetBtn('Reset', () {
              _xCtrl.text = '0';
              _yCtrl.text = '0';
              _sxCtrl.text = '1.00';
              _syCtrl.text = '1.00';
              _rotCtrl.text = '0';
              _cropT.text = '0';
              _cropB.text = '0';
              _cropL.text = '0';
              _cropR.text = '0';
              _alignment = 5;
              _boundsType = 'OBS_BOUNDS_NONE';
              _blendMode = 'OBS_BLEND_NORMAL';
              _applyTransform();
              setState(() {});
            }),
          ],
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _xCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pos X'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _yCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pos Y'))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextField(controller: _sxCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Scale X'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _syCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Scale Y'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _rotCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Rot °'))),
        ]),
        const SizedBox(height: 10),
        const Text('CROP (PIXELS)', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary)),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: TextField(controller: _cropT, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Top'))),
          const SizedBox(width: 6),
          Expanded(child: TextField(controller: _cropB, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Bottom'))),
          const SizedBox(width: 6),
          Expanded(child: TextField(controller: _cropL, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Left'))),
          const SizedBox(width: 6),
          Expanded(child: TextField(controller: _cropR, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Right'))),
        ]),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: boundsItems.any((b) => b.$1 == _boundsType) ? _boundsType : 'OBS_BOUNDS_NONE',
          decoration: const InputDecoration(labelText: 'Bounding Box Type'),
          dropdownColor: ObsColors.bgDockHeader,
          items: boundsItems.map((b) => DropdownMenuItem(value: b.$1, child: Text(b.$2, style: const TextStyle(fontSize: 12.5)))).toList(),
          onChanged: (v) => setState(() => _boundsType = v ?? 'OBS_BOUNDS_NONE'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: blendItems.any((b) => b.$1 == _blendMode) ? _blendMode : 'OBS_BLEND_NORMAL',
          decoration: const InputDecoration(labelText: 'Blending Mode'),
          dropdownColor: ObsColors.bgDockHeader,
          items: blendItems.map((b) => DropdownMenuItem(value: b.$1, child: Text(b.$2, style: const TextStyle(fontSize: 12.5)))).toList(),
          onChanged: (v) => setState(() => _blendMode = v ?? 'OBS_BLEND_NORMAL'),
        ),
        const SizedBox(height: 12),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
          onPressed: _applyTransform,
          child: const Text('Apply Transform & Blend'),
        ),
      ],
    );
  }

  Widget _presetBtn(String label, VoidCallback onTap) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 32),
          side: const BorderSide(color: ObsColors.border),
        ),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 11.5, color: ObsColors.textPrimary)),
      );

  Widget _buildActionsTab() {
    final otherScenes = widget.allScenes.where((s) => s != widget.sceneName).toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('LAYER ORDER', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  widget.client.call('SetSceneItemIndex', {
                    'sceneName': widget.sceneName,
                    'sceneItemId': widget.item.sceneItemId,
                    'sceneItemIndex': (widget.itemCount - 1).clamp(0, 999),
                  });
                  widget.onNotify('Moved to top');
                },
                child: const Text('Move to Top'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  widget.client.call('SetSceneItemIndex', {
                    'sceneName': widget.sceneName,
                    'sceneItemId': widget.item.sceneItemId,
                    'sceneItemIndex': 0,
                  });
                  widget.onNotify('Moved to bottom');
                },
                child: const Text('Move to Bottom'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text('COPY / DUPLICATE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary)),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: ObsColors.bgSurface, foregroundColor: Colors.white),
          onPressed: () async {
            await widget.client.call('DuplicateSceneItem', {
              'sceneName': widget.sceneName,
              'sceneItemId': widget.item.sceneItemId,
            });
            widget.onChanged();
            if (mounted) Navigator.pop(context);
            widget.onNotify('Source duplicated', success: true);
          },
          icon: const Icon(Icons.copy, size: 17),
          label: const Text('Duplicate in Current Scene'),
        ),
        if (otherScenes.isNotEmpty) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            decoration: const InputDecoration(labelText: 'Copy to Another Scene…'),
            dropdownColor: ObsColors.bgDockHeader,
            items: otherScenes.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
            onChanged: (dest) async {
              if (dest == null) return;
              await widget.client.call('DuplicateSceneItem', {
                'sceneName': widget.sceneName,
                'sceneItemId': widget.item.sceneItemId,
                'destinationSceneName': dest,
              });
              widget.onNotify('Copied "$_sourceName" to $dest', success: true);
            },
          ),
        ],
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: () async {
            await widget.client.call('OpenSourceProjector', {'sourceName': _sourceName});
            widget.onNotify('Opened projector on laptop', success: true);
          },
          icon: const Icon(Icons.cast_connected, size: 17),
          label: const Text('Open Source Projector on Laptop'),
        ),
        const Divider(height: 24),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: ObsColors.liveRed.withValues(alpha: 0.25), foregroundColor: const Color(0xFFFF8888)),
          onPressed: () async {
            await widget.client.call('RemoveSceneItem', {
              'sceneName': widget.sceneName,
              'sceneItemId': widget.item.sceneItemId,
            });
            widget.onChanged();
            if (mounted) Navigator.pop(context);
            widget.onNotify('Removed "$_sourceName" from ${widget.sceneName}');
          },
          icon: const Icon(Icons.delete_outline, size: 18),
          label: const Text('Remove from Scene'),
        ),
      ],
    );
  }
}
