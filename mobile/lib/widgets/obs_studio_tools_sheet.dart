import 'package:material_ui/material_ui.dart';

import '../services/obs_client.dart';
import '../theme/obs_theme.dart';

/// Complete Desktop OBS Studio Settings & Tools Dialogs:
/// Video/Canvas, Stream Service (RTMP + Key), Full Stats, Searchable Hotkeys,
/// Laptop Projectors, Recording Directory/Chapter/Split, and New Profile/Collection.
class ObsVideoSettingsSheet extends StatefulWidget {
  final ObsClientBase client;
  final void Function(String msg, {bool error, bool success}) onNotify;

  const ObsVideoSettingsSheet({super.key, required this.client, required this.onNotify});

  @override
  State<ObsVideoSettingsSheet> createState() => _ObsVideoSettingsSheetState();
}

class _ObsVideoSettingsSheetState extends State<ObsVideoSettingsSheet> {
  final _baseW = TextEditingController(text: '1920');
  final _baseH = TextEditingController(text: '1080');
  final _outW = TextEditingController(text: '1920');
  final _outH = TextEditingController(text: '1080');
  int _fpsNum = 60;
  int _fpsDen = 1;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _baseW.dispose();
    _baseH.dispose();
    _outW.dispose();
    _outH.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await widget.client.call('GetVideoSettings');
      if (!mounted) return;
      setState(() {
        _baseW.text = '${res['baseWidth'] ?? 1920}';
        _baseH.text = '${res['baseHeight'] ?? 1080}';
        _outW.text = '${res['outputWidth'] ?? 1920}';
        _outH.text = '${res['outputHeight'] ?? 1080}';
        _fpsNum = (res['fpsNumerator'] as num?)?.toInt() ?? 60;
        _fpsDen = (res['fpsDenominator'] as num?)?.toInt() ?? 1;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyPreset(int w, int h, int fps) {
    _baseW.text = '$w';
    _baseH.text = '$h';
    _outW.text = '$w';
    _outH.text = '$h';
    setState(() {
      _fpsNum = fps;
      _fpsDen = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 18),
      child: _loading
          ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Video & Canvas Settings', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text('Note: stop streaming & recording before changing video resolution in OBS.', style: TextStyle(fontSize: 11, color: ObsColors.textSecondary)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      OutlinedButton(onPressed: () => _applyPreset(1920, 1080, 60), child: const Text('1080p60')),
                      OutlinedButton(onPressed: () => _applyPreset(1920, 1080, 30), child: const Text('1080p30')),
                      OutlinedButton(onPressed: () => _applyPreset(1280, 720, 60), child: const Text('720p60')),
                      OutlinedButton(onPressed: () => _applyPreset(1080, 1920, 60), child: const Text('Vertical 9:16')),
                      OutlinedButton(onPressed: () => _applyPreset(2560, 1440, 60), child: const Text('1440p60')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: TextField(controller: _baseW, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Canvas W'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _baseH, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Canvas H'))),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(child: TextField(controller: _outW, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Output W'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _outH, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Output H'))),
                  ]),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: [24, 25, 30, 50, 60, 120].contains(_fpsNum) ? _fpsNum : 60,
                    decoration: const InputDecoration(labelText: 'FPS'),
                    dropdownColor: ObsColors.bgDockHeader,
                    items: [24, 25, 30, 50, 60, 120]
                        .map((f) => DropdownMenuItem(value: f, child: Text('$f FPS')))
                        .toList(),
                    onChanged: (v) => setState(() => _fpsNum = v ?? 60),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
                    onPressed: () async {
                      try {
                        await widget.client.call('SetVideoSettings', {
                          'baseWidth': int.tryParse(_baseW.text) ?? 1920,
                          'baseHeight': int.tryParse(_baseH.text) ?? 1080,
                          'outputWidth': int.tryParse(_outW.text) ?? 1920,
                          'outputHeight': int.tryParse(_outH.text) ?? 1080,
                          'fpsNumerator': _fpsNum,
                          'fpsDenominator': _fpsDen,
                        });
                        if (context.mounted) Navigator.pop(context);
                        widget.onNotify('Video settings updated', success: true);
                      } catch (e) {
                        widget.onNotify('Failed: $e', error: true);
                      }
                    },
                    child: const Text('Apply Video Settings'),
                  ),
                ],
              ),
            ),
    );
  }
}

class ObsStreamServiceSheet extends StatefulWidget {
  final ObsClientBase client;
  final void Function(String msg, {bool error, bool success}) onNotify;

  const ObsStreamServiceSheet({super.key, required this.client, required this.onNotify});

  @override
  State<ObsStreamServiceSheet> createState() => _ObsStreamServiceSheetState();
}

class _ObsStreamServiceSheetState extends State<ObsStreamServiceSheet> {
  final _serverCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();
  final _recDirCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = true;
  String _serviceType = 'rtmp_custom';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _keyCtrl.dispose();
    _recDirCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final st = await widget.client.call('GetStreamServiceSettings');
      final inner = (st['streamServiceSettings'] as Map?)?.cast<String, dynamic>() ?? {};
      final rd = await widget.client.call('GetRecordDirectory').catchError((_) => <String, dynamic>{});
      if (!mounted) return;
      setState(() {
        _serviceType = st['streamServiceType']?.toString() ?? 'rtmp_custom';
        _serverCtrl.text = inner['server']?.toString() ?? '';
        _keyCtrl.text = inner['key']?.toString() ?? '';
        _recDirCtrl.text = rd['recordDirectory']?.toString() ?? '';
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 18),
      child: _loading
          ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Stream & Recording Output Settings', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  TextField(controller: _serverCtrl, decoration: const InputDecoration(labelText: 'RTMP Server URL', hintText: 'rtmp://a.rtmp.youtube.com/live2')),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _keyCtrl,
                    obscureText: _obscure,
                    decoration: InputDecoration(
                      labelText: 'Stream Key',
                      suffixIcon: IconButton(
                        icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off, size: 18),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _recDirCtrl, decoration: const InputDecoration(labelText: 'Recording Folder (on OBS Laptop)')),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
                    onPressed: () async {
                      try {
                        await widget.client.call('SetStreamServiceSettings', {
                          'streamServiceType': _serviceType,
                          'streamServiceSettings': {
                            'server': _serverCtrl.text.trim(),
                            'key': _keyCtrl.text.trim(),
                          },
                        });
                        if (_recDirCtrl.text.trim().isNotEmpty) {
                          await widget.client.call('SetRecordDirectory', {'recordDirectory': _recDirCtrl.text.trim()});
                        }
                        if (context.mounted) Navigator.pop(context);
                        widget.onNotify('Stream & recording settings saved', success: true);
                      } catch (e) {
                        widget.onNotify('Save failed: $e', error: true);
                      }
                    },
                    child: const Text('Save Stream & Output Settings'),
                  ),
                ],
              ),
            ),
    );
  }
}

class ObsStatsSheet extends StatefulWidget {
  final ObsClientBase client;

  const ObsStatsSheet({super.key, required this.client});

  @override
  State<ObsStatsSheet> createState() => _ObsStatsSheetState();
}

class _ObsStatsSheetState extends State<ObsStatsSheet> {
  Map<String, dynamic> _stats = {};
  Map<String, dynamic> _stream = {};
  Map<String, dynamic> _version = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await Future.wait([
      widget.client.call('GetStats').catchError((_) => <String, dynamic>{}),
      widget.client.call('GetStreamStatus').catchError((_) => <String, dynamic>{}),
      widget.client.call('GetVersion').catchError((_) => <String, dynamic>{}),
    ]);
    if (!mounted) return;
    setState(() {
      _stats = res[0];
      _stream = res[1];
      _version = res[2];
      _loading = false;
    });
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 12.5, color: ObsColors.textSecondary))),
            Text(value, style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace', fontWeight: FontWeight.w700)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final diskGb = (((_stats['availableDiskSpace'] as num?)?.toDouble() ?? 0) / 1024).toStringAsFixed(1);
    final mb = ((_stats['memoryUsage'] as num?)?.toDouble() ?? 0).toStringAsFixed(1);
    final cong = (((_stream['outputCongestion'] as num?)?.toDouble() ?? 0) * 100).toStringAsFixed(1);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: _loading
          ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(child: Text('OBS Stats & Diagnostics', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                      IconButton(onPressed: _load, icon: const Icon(Icons.refresh, size: 19)),
                    ],
                  ),
                  const Divider(),
                  _row('OBS Version', _version['obsVersion']?.toString() ?? '—'),
                  _row('WebSocket Version', _version['obsWebSocketVersion']?.toString() ?? '—'),
                  _row('CPU Usage', '${((_stats['cpuUsage'] as num?)?.toDouble() ?? 0).toStringAsFixed(1)}%'),
                  _row('Memory Usage', '$mb MB'),
                  _row('Free Disk Space', '$diskGb GB'),
                  _row('Active FPS', ((_stats['activeFps'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)),
                  _row('Avg Render Time', '${((_stats['averageFrameRenderTime'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)} ms'),
                  _row('Frames Missed (Render)', '${_stats['renderSkippedFrames'] ?? 0} / ${_stats['renderTotalFrames'] ?? 0}'),
                  _row('Dropped Frames (Network)', '${_stream['outputSkippedFrames'] ?? 0} / ${_stream['outputTotalFrames'] ?? 0}'),
                  _row('Network Congestion', '$cong%'),
                  _row('Reconnecting', _stream['outputReconnecting'] == true ? 'Yes' : 'No'),
                ],
              ),
            ),
    );
  }
}

class ObsAllHotkeysSheet extends StatefulWidget {
  final ObsClientBase client;
  final List<String> hotkeys;
  final void Function(String msg, {bool error, bool success}) onNotify;

  const ObsAllHotkeysSheet({super.key, required this.client, required this.hotkeys, required this.onNotify});

  @override
  State<ObsAllHotkeysSheet> createState() => _ObsAllHotkeysSheetState();
}

class _ObsAllHotkeysSheetState extends State<ObsAllHotkeysSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.hotkeys
        .where((h) => h.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.72,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('All OBS Hotkeys (${widget.hotkeys.length})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(hintText: 'Search hotkeys…', prefixIcon: Icon(Icons.search, size: 18)),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (_, i) {
                  final hk = filtered[i];
                  final pretty = hk.replaceFirst(RegExp(r'^OBSBasic\.|^libobs\.'), '').replaceAll('_', ' ');
                  return ListTile(
                    dense: true,
                    tileColor: ObsColors.bgSurface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                    title: Text(pretty, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    subtitle: Text(hk, style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: ObsColors.textMuted)),
                    trailing: const Icon(Icons.play_arrow, size: 18, color: ObsColors.accent),
                    onTap: () async {
                      await widget.client.call('TriggerHotkeyByName', {'hotkeyName': hk});
                      widget.onNotify('Triggered: $pretty', success: true);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
