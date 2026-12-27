import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/mobile_camera_service.dart';
import '../theme/obs_theme.dart';

/// Bottom sheet for streaming the phone's live camera over local Wi-Fi (MJPEG)
/// and adding it straight into an OBS Studio scene with zero internet & zero PC software.
class MobileCameraSheet extends StatefulWidget {
  final MobileCameraService cameraService;
  final String targetSceneName;
  final Future<void> Function(String streamUrl, String sourceName, bool useBrowserSource) onAddToObs;

  const MobileCameraSheet({
    super.key,
    required this.cameraService,
    required this.targetSceneName,
    required this.onAddToObs,
  });

  @override
  State<MobileCameraSheet> createState() => _MobileCameraSheetState();
}

class _MobileCameraSheetState extends State<MobileCameraSheet> {
  final _nameCtrl = TextEditingController(text: 'Mobile Camera');
  MobileCameraStatus _status = const MobileCameraStatus();
  Uint8List? _previewBytes;
  Timer? _pollTimer;
  bool _busy = false;
  String _error = '';

  String _resolution = '720p'; // 360p | 720p | 1080p
  int _fps = 24;
  int _rotation = 0;
  bool _front = false;
  bool _useBrowser = false;

  @override
  void initState() {
    super.initState();
    _syncStatus();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _nameCtrl.dispose();
    super.dispose();
  }

  (int, int, int) _preset() {
    switch (_resolution) {
      case '360p':
        return (640, 360, 58);
      case '1080p':
        return (1920, 1080, 68);
      default:
        return (1280, 720, 65);
    }
  }

  Future<void> _syncStatus() async {
    final st = await widget.cameraService.getStatus();
    if (!mounted) return;
    setState(() {
      _status = st;
      _front = st.facingFront;
      _rotation = st.rotation;
    });
    if (st.running) _startPreviewPoll();
  }

  bool _pollingSnapshot = false;

  void _startPreviewPoll() {
    _pollTimer?.cancel();
    _pollTimer = Timer(const Duration(milliseconds: 220), () async {
      if (!mounted || _pollingSnapshot) return;
      _pollingSnapshot = true;
      try {
        final st = await widget.cameraService.getStatus();
        final bytes = st.running ? await widget.cameraService.getSnapshot() : null;
        if (!mounted) return;
        setState(() {
          _status = st;
          if (bytes != null) _previewBytes = bytes;
        });
        if (st.running) _startPreviewPoll();
      } finally {
        _pollingSnapshot = false;
      }
    });
  }

  Future<void> _startStream() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final (w, h, q) = _preset();
      final st = await widget.cameraService.start(
        front: _front,
        width: w,
        height: h,
        fps: _fps,
        quality: q,
        rotation: _rotation,
      );
      if (!mounted) return;
      setState(() {
        _status = st;
        _busy = false;
      });
      _startPreviewPoll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _stopStream() async {
    _pollTimer?.cancel();
    await widget.cameraService.stop();
    if (!mounted) return;
    setState(() {
      _status = const MobileCameraStatus();
      _previewBytes = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final running = _status.running;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(context).viewInsets.bottom + 18),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.videocam, color: ObsColors.accent, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Mobile Camera (Wi-Fi LAN)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: running ? ObsColors.liveRed : ObsColors.bgSurface,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    running ? 'LIVE · ${_status.fps} FPS' : 'OFF',
                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Streams directly over local Wi-Fi (MJPEG) into OBS Studio — zero internet, zero PC plugins.',
              style: TextStyle(fontSize: 11.5, color: ObsColors.textSecondary),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(
                height: 150,
                color: ObsColors.bgCanvas,
                child: _previewBytes != null
                    ? Image.memory(_previewBytes!, fit: BoxFit.contain, gaplessPlayback: true)
                    : Center(
                        child: Text(
                          running ? 'Opening camera feed…' : 'Camera preview will appear here',
                          style: const TextStyle(fontSize: 11.5, color: ObsColors.textMuted),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: running ? ObsColors.liveRed : ObsColors.accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(40),
                    ),
                    onPressed: _busy ? null : (running ? _stopStream : _startStream),
                    icon: Icon(running ? Icons.stop : Icons.play_arrow, size: 18),
                    label: Text(_busy ? 'Starting…' : running ? 'Stop Camera' : 'Start Camera Stream'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Switch Front / Back Camera',
                  style: IconButton.styleFrom(
                    backgroundColor: ObsColors.bgSurface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: const BorderSide(color: ObsColors.border)),
                  ),
                  onPressed: () async {
                    final next = !_front;
                    setState(() => _front = next);
                    if (running) {
                      final st = await widget.cameraService.switchCamera(front: next);
                      if (mounted) setState(() => _status = st);
                    }
                  },
                  icon: const Icon(Icons.cameraswitch_outlined),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Toggle Flash / Torch',
                  style: IconButton.styleFrom(
                    backgroundColor: _status.torch ? ObsColors.warnAmber.withValues(alpha: 0.25) : ObsColors.bgSurface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: const BorderSide(color: ObsColors.border)),
                  ),
                  onPressed: (!running || _front)
                      ? null
                      : () async {
                          final st = await widget.cameraService.setTorch(!_status.torch);
                          if (mounted) setState(() => _status = st);
                        },
                  icon: Icon(_status.torch ? Icons.flash_on : Icons.flash_off),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _resolution,
                    decoration: const InputDecoration(labelText: 'Quality'),
                    dropdownColor: ObsColors.bgDockHeader,
                    items: const [
                      DropdownMenuItem(value: '360p', child: Text('360p Fast')),
                      DropdownMenuItem(value: '720p', child: Text('720p Balanced')),
                      DropdownMenuItem(value: '1080p', child: Text('1080p HD')),
                    ],
                    onChanged: running ? null : (v) => setState(() => _resolution = v ?? '720p'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _fps,
                    decoration: const InputDecoration(labelText: 'FPS'),
                    dropdownColor: ObsColors.bgDockHeader,
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 FPS')),
                      DropdownMenuItem(value: 24, child: Text('24 FPS')),
                      DropdownMenuItem(value: 30, child: Text('30 FPS')),
                    ],
                    onChanged: (v) async {
                      final next = v ?? 24;
                      setState(() => _fps = next);
                      if (running) await widget.cameraService.setConfig(fps: next);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _rotation,
                    decoration: const InputDecoration(labelText: 'Rotate'),
                    dropdownColor: ObsColors.bgDockHeader,
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('0°')),
                      DropdownMenuItem(value: 90, child: Text('90°')),
                      DropdownMenuItem(value: 180, child: Text('180°')),
                      DropdownMenuItem(value: 270, child: Text('270°')),
                    ],
                    onChanged: (v) async {
                      final deg = v ?? 0;
                      setState(() => _rotation = deg);
                      if (running) await widget.cameraService.setRotation(deg);
                    },
                  ),
                ),
              ],
            ),
            if (running && _status.streamUrl.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: ObsColors.bgInput,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: ObsColors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_status.streamUrl, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: ObsColors.demoBlue)),
                          Text('${_status.width}×${_status.height} · ${_status.clients} viewer(s) connected', style: const TextStyle(fontSize: 10, color: ObsColors.textMuted)),
                        ],
                      ),
                    ),
                    IconButton(
                      iconSize: 18,
                      tooltip: 'Copy stream URL',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _status.streamUrl));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Camera URL copied')),
                        );
                      },
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
              ),
            ],
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_error, style: const TextStyle(fontSize: 11.5, color: Color(0xFFFF8080))),
            ],
            const SizedBox(height: 10),
            TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'OBS Source Name')),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _useBrowser,
              title: const Text('Use Browser Source instead of Media Source (optional)', style: TextStyle(fontSize: 11.5)),
              onChanged: (v) => setState(() => _useBrowser = v ?? false),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: ObsColors.previewGreen,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(40),
              ),
              onPressed: running && _status.streamUrl.isNotEmpty
                  ? () async {
                      final name = _nameCtrl.text.trim().isEmpty ? 'Mobile Camera' : _nameCtrl.text.trim();
                      await widget.onAddToObs(_status.streamUrl, name, _useBrowser);
                      if (context.mounted) Navigator.pop(context);
                    }
                  : null,
              icon: const Icon(Icons.add_to_queue, size: 18),
              label: Text('Add to "${widget.targetSceneName}"'),
            ),
          ],
        ),
      ),
    );
  }
}
