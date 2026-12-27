import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/demo_obs_client.dart';
import '../services/lan_discovery.dart';
import '../services/mobile_camera_service.dart';
import '../services/obs_client.dart';
import '../services/obs_models.dart';
import '../services/phone_media_server.dart';
import '../services/wifi_network_service.dart';
import '../theme/obs_theme.dart';
import '../widgets/mobile_camera_sheet.dart';
import '../widgets/obs_monitor.dart';
import '../widgets/obs_studio_tools_sheet.dart';
import '../widgets/scene_editor_sheet.dart';
import '../widgets/source_editor_sheet.dart';
import '../widgets/vu_meter.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _discovery = LanDiscoveryService();
  final _wifi = WifiNetworkService();
  final _mobileCam = MobileCameraService();
  late final PhoneMediaServer _mediaServer;

  ObsClientBase? _client;
  StreamSubscription<ObsEvent>? _eventSub;
  Timer? _previewTimer;
  Timer? _statsTimer;
  Timer? _mediaTimer;
  bool _appForeground = true;
  bool _fetchingPreview = false;
  bool _wifiOnly = true;
  WifiStatus _wifiStatus = const WifiStatus(connected: false, boundToWifi: false);
  DateTime _lastFaderSend = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTbarSend = DateTime.fromMillisecondsSinceEpoch(0);

  int _tabIndex = 0;
  bool _scenesGridView = false;
  bool _allMuted = false;
  String _serverLabel = 'Demo Studio';
  String _helperUrl = '';
  int _previewIntervalMs = 1000;

  List<String> _inputKinds = [];
  bool _studioMode = false;
  List<String> _scenes = [];
  String _programScene = '';
  String _previewScene = '';
  List<ObsSceneItem> _sceneItems = [];
  List<ObsAudioInput> _audioInputs = [];
  List<ObsMediaInput> _mediaInputs = [];
  List<String> _transitions = ['Cut', 'Fade'];
  String _currentTransition = 'Fade';
  int _transitionDuration = 300;
  List<String> _profiles = [];
  String _currentProfile = '';
  List<String> _collections = [];
  String _currentCollection = '';
  List<String> _hotkeys = [];
  List<String> _allHotkeys = [];

  bool _streaming = false;
  int _streamDuration = 0;
  int _lastBytes = 0;
  DateTime _lastBytesTs = DateTime.now();
  int _kbps = 0;
  bool _recording = false;
  bool _recordPaused = false;
  int _recordDuration = 0;
  bool _virtualCam = false;
  bool _replayBuffer = false;
  double _cpuUsage = 0;
  double _activeFps = 60;
  int _droppedFrames = 0;
  double _tbar = 0;

  final ValueNotifier<Uint8List?> _programFrame = ValueNotifier<Uint8List?>(null);
  final ValueNotifier<Uint8List?> _previewFrame = ValueNotifier<Uint8List?>(null);
  bool _previewPaused = false;
  bool _previewToggleTurn = false;
  String _previewFormat = 'webp'; // falls back automatically to 'jpg' if unsupported
  int _previewWidth = 420;
  int _statsPollCounter = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mediaServer = PhoneMediaServer(_discovery);
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (_appForeground == fg) return;
    _appForeground = fg;
    if (fg) {
      _wifi.bindToWifiOnly();
      _refreshWifiStatus();
      _startLoops();
      _refreshMonitors();
    } else {
      // Stop polling immediately in background to save Wi-Fi airtime & OBS CPU
      _stopLoops();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopLoops();
    _eventSub?.cancel();
    for (final a in _audioInputs) {
      a.dispose();
    }
    _programFrame.dispose();
    _previewFrame.dispose();
    _client?.disconnect();
    _mobileCam.stop();
    _mediaServer.stop();
    super.dispose();
  }

  Future<void> _refreshWifiStatus() async {
    final st = await _wifi.getStatus();
    if (mounted) setState(() => _wifiStatus = st);
  }

  Future<void> _bootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    _helperUrl = prefs.getString('d_obs_controller_helper_url') ?? '';
    _wifiOnly = prefs.getBool('d_obs_controller_wifi_only') ?? true;
    _previewIntervalMs = prefs.getInt('d_obs_controller_preview_ms') ?? 1000;
    _previewWidth = prefs.getInt('d_obs_controller_preview_w') ?? 420;
    await _wifi.bindToWifiOnly();
    await _refreshWifiStatus();
    await _mediaServer.ensureStarted();
    await _connectDemo();
  }

  void _stopLoops() {
    _previewTimer?.cancel();
    _statsTimer?.cancel();
    _mediaTimer?.cancel();
    _previewTimer = null;
    _statsTimer = null;
    _mediaTimer = null;
  }

  void _snack(String msg, {bool error = false, bool success = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: error
              ? const Color(0xFF4A1F22)
              : success
                  ? const Color(0xFF1A3828)
                  : const Color(0xFF232730),
          duration: const Duration(milliseconds: 2400),
        ),
      );
  }

  Future<Map<String, dynamic>?> _safeCall(
    String req, [
    Map<String, dynamic>? data,
  ]) async {
    final c = _client;
    if (c == null || !c.isConnected) return null;
    try {
      return await c.call(req, data);
    } catch (_) {
      return null;
    }
  }

  String get _editScene =>
      _studioMode && _previewScene.isNotEmpty ? _previewScene : _programScene;

  Future<void> _activateClient(ObsClientBase client, String label) async {
    _stopLoops();
    await _eventSub?.cancel();
    if (_client != null && _client != client) {
      await _client!.disconnect();
    }
    _client = client;
    _serverLabel = label;
    _programFrame.value = null;
    _previewFrame.value = null;
    _previewFormat = 'webp';

    _eventSub = client.events.listen(_handleEvent);
    await _hydrateAll();
    _startLoops();
    if (mounted) setState(() {});
  }

  Future<void> _connectDemo() async {
    final demo = DemoObsClient();
    await demo.connect();
    await _activateClient(demo, 'Demo Studio');
  }

  Future<void> _connectReal({
    required String host,
    int port = 4455,
    String password = '',
    String? name,
  }) async {
    await _wifi.bindToWifiOnly();
    final real = RealObsClient();
    final info = await real.connect(host: host, port: port, password: password, wifiOnly: _wifiOnly);
    await _discovery.saveServer(
      SavedObsServer(
        host: host,
        port: port,
        name: name ?? host,
        password: password,
        obsStudioVersion: info.obsStudioVersion,
      ),
    );
    await _activateClient(real, '${name ?? host}:$port');
    _snack('Connected to OBS ${info.obsStudioVersion}', success: true);
  }

  void _handleEvent(ObsEvent ev) {
    final d = ev.eventData;
    switch (ev.eventType) {
      case 'ConnectionClosed':
        if (mounted) setState(() => _serverLabel = 'Disconnected');
        _snack('OBS connection closed', error: true);
        break;
      case 'CurrentProgramSceneChanged':
        _programScene = d['sceneName']?.toString() ?? _programScene;
        if (!_studioMode) _refreshSceneItems();
        _refreshMonitors();
        if (mounted) setState(() {});
        break;
      case 'CurrentPreviewSceneChanged':
        _previewScene = d['sceneName']?.toString() ?? _previewScene;
        if (_studioMode) _refreshSceneItems();
        _refreshMonitors();
        if (mounted) setState(() {});
        break;
      case 'SceneCreated':
      case 'SceneRemoved':
      case 'SceneNameChanged':
        _refreshScenes();
        break;
      case 'StudioModeStateChanged':
        _studioMode = d['studioModeEnabled'] == true;
        _refreshSceneItems();
        _refreshMonitors();
        if (mounted) setState(() {});
        break;
      case 'CurrentSceneTransitionChanged':
        _currentTransition = d['transitionName']?.toString() ?? _currentTransition;
        if (mounted) setState(() {});
        break;
      case 'SceneItemCreated':
      case 'SceneItemRemoved':
      case 'SceneItemListReindexed':
        _refreshSceneItems();
        _refreshAudioInputs();
        _refreshMediaControls();
        break;
      case 'SceneItemEnableStateChanged':
        for (final it in _sceneItems) {
          if (it.sceneItemId == d['sceneItemId']) {
            it.sceneItemEnabled = d['sceneItemEnabled'] == true;
          }
        }
        if (mounted) setState(() {});
        break;
      case 'SceneItemLockStateChanged':
        for (final it in _sceneItems) {
          if (it.sceneItemId == d['sceneItemId']) {
            it.sceneItemLocked = d['sceneItemLocked'] == true;
          }
        }
        if (mounted) setState(() {});
        break;
      case 'InputMuteStateChanged':
        for (final a in _audioInputs) {
          if (a.name == d['inputName']) a.muted = d['inputMuted'] == true;
        }
        if (mounted) setState(() {});
        break;
      case 'InputVolumeChanged':
        for (final a in _audioInputs) {
          if (a.name == d['inputName']) {
            a.volumeDb = (d['inputVolumeDb'] as num?)?.toDouble() ?? a.volumeDb;
          }
        }
        if (mounted) setState(() {});
        break;
      case 'InputVolumeMeters':
        final list = d['inputs'];
        if (list is List) {
          for (final entry in list) {
            if (entry is Map) {
              final name = entry['inputName']?.toString();
              final channels = entry['inputLevelsMul'];
              double peak = 0;
              if (channels is List) {
                for (final ch in channels) {
                  if (ch is List && ch.isNotEmpty) {
                    final v = ((ch.length > 1 ? ch[1] : ch[0]) as num?)?.toDouble() ?? 0;
                    if (v > peak) peak = v;
                  }
                }
              }
              for (final a in _audioInputs) {
                if (a.name == name) {
                  a.meterNotifier.value = peak;
                }
              }
            }
          }
        }
        break;
      case 'StreamStateChanged':
        _streaming = d['outputActive'] == true;
        if (!_streaming) {
          _streamDuration = 0;
          _kbps = 0;
        }
        if (mounted) setState(() {});
        break;
      case 'RecordStateChanged':
        _recording = d['outputActive'] == true;
        if (!_recording) {
          _recordPaused = false;
          _recordDuration = 0;
        }
        if (mounted) setState(() {});
        break;
      case 'VirtualcamStateChanged':
        _virtualCam = d['outputActive'] == true;
        if (mounted) setState(() {});
        break;
      case 'ReplayBufferStateChanged':
        _replayBuffer = d['outputActive'] == true;
        if (mounted) setState(() {});
        break;
      case 'ReplayBufferSaved':
        _snack('Replay buffer saved!', success: true);
        break;
      case 'CurrentSceneCollectionChanged':
        _hydrateAll();
        break;
    }
  }

  Future<void> _hydrateAll() async {
    final kinds = await _safeCall('GetInputKindList');
    if (kinds?['inputKinds'] is List) {
      _inputKinds = (kinds!['inputKinds'] as List).map((e) => e.toString()).toList();
    }
    final sm = await _safeCall('GetStudioModeEnabled');
    _studioMode = sm?['studioModeEnabled'] == true;

    await Future.wait([
      _refreshScenes(),
      _refreshTransitions(),
      _refreshProfiles(),
      _refreshOutputs(),
      _refreshHotkeys(),
      _refreshAudioInputs(),
    ]);
    await _refreshSceneItems();
    await _refreshMediaControls();
    await _refreshMonitors();
    if (mounted) setState(() {});
  }

  Future<void> _refreshScenes() async {
    final res = await _safeCall('GetSceneList');
    if (res == null) return;
    final raw = (res['scenes'] as List?) ?? [];
    _scenes = raw.reversed
        .map((e) => ((e as Map)['sceneName'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();
    _programScene = res['currentProgramSceneName']?.toString() ?? (_scenes.isNotEmpty ? _scenes.first : '');
    _previewScene = res['currentPreviewSceneName']?.toString() ?? _programScene;
    if (mounted) setState(() {});
  }

  Future<void> _refreshSceneItems() async {
    if (_editScene.isEmpty) return;
    final res = await _safeCall('GetSceneItemList', {'sceneName': _editScene});
    if (res == null) return;
    final raw = (res['sceneItems'] as List?) ?? [];
    _sceneItems = raw.reversed.map((e) {
      final m = (e as Map).cast<String, dynamic>();
      return ObsSceneItem(
        sceneItemId: (m['sceneItemId'] as num?)?.toInt() ?? 0,
        sourceName: m['sourceName']?.toString() ?? '',
        inputKind: m['inputKind']?.toString() ?? '',
        sceneItemEnabled: m['sceneItemEnabled'] != false,
        sceneItemLocked: m['sceneItemLocked'] == true,
      );
    }).toList();
    if (mounted) setState(() {});
  }

  Future<void> _refreshTransitions() async {
    final res = await _safeCall('GetSceneTransitionList');
    if (res == null) return;
    _transitions = ((res['transitions'] as List?) ?? [])
        .map((e) => ((e as Map)['transitionName'] ?? '').toString())
        .toList();
    _currentTransition = res['currentSceneTransitionName']?.toString() ?? (_transitions.isNotEmpty ? _transitions.first : 'Fade');
    _transitionDuration = (res['currentSceneTransitionDuration'] as num?)?.toInt() ?? 300;
    if (mounted) setState(() {});
  }

  Future<void> _refreshProfiles() async {
    final p = await _safeCall('GetProfileList');
    if (p != null) {
      _profiles = ((p['profiles'] as List?) ?? []).map((e) => e.toString()).toList();
      _currentProfile = p['currentProfileName']?.toString() ?? '';
    }
    final c = await _safeCall('GetSceneCollectionList');
    if (c != null) {
      _collections = ((c['sceneCollections'] as List?) ?? []).map((e) => e.toString()).toList();
      _currentCollection = c['currentSceneCollectionName']?.toString() ?? '';
    }
    if (mounted) setState(() {});
  }

  Future<void> _refreshAudioInputs() async {
    final res = await _safeCall('GetInputList');
    final raw = (res?['inputs'] as List?) ?? [];
    const skip = {
      'image_source',
      'text_ft2_source_v2',
      'text_gdiplus_v2',
      'text_gdiplus_v3',
      'color_source_v3',
      'color_source_v2',
      'color_source',
      'v4l2_input',
    };
    final items = <ObsAudioInput>[];
    for (final e in raw) {
      final m = (e as Map).cast<String, dynamic>();
      final name = m['inputName']?.toString() ?? '';
      final kind = m['inputKind']?.toString() ?? '';
      if (skip.contains(kind) || name.isEmpty) continue;
      final vol = await _safeCall('GetInputVolume', {'inputName': name});
      final mute = await _safeCall('GetInputMute', {'inputName': name});
      if (vol != null && mute != null) {
        items.add(
          ObsAudioInput(
            name: name,
            kind: kind,
            volumeDb: (vol['inputVolumeDb'] as num?)?.toDouble() ?? 0.0,
            muted: mute['inputMuted'] == true,
          ),
        );
      }
    }
    items.sort((a, b) {
      int rank(String s) => s.contains('Mic') ? 0 : s.contains('Desktop') ? 1 : 2;
      final r = rank(a.name).compareTo(rank(b.name));
      return r != 0 ? r : a.name.compareTo(b.name);
    });
    for (final old in _audioInputs) {
      old.dispose();
    }
    _audioInputs = items;
    if (mounted) setState(() {});
  }

  Future<void> _refreshMediaControls() async {
    final res = await _safeCall('GetInputList');
    final raw = (res?['inputs'] as List?) ?? [];
    final items = <ObsMediaInput>[];
    for (final e in raw) {
      final m = (e as Map).cast<String, dynamic>();
      final kind = m['inputKind']?.toString() ?? '';
      final name = m['inputName']?.toString() ?? '';
      if (kind == 'ffmpeg_source' || kind == 'vlc_source') {
        final st = await _safeCall('GetMediaInputStatus', {'inputName': name});
        items.add(
          ObsMediaInput(
            name: name,
            kind: kind,
            state: st?['mediaState']?.toString() ?? 'OBS_MEDIA_STATE_NONE',
            durationMs: (st?['mediaDuration'] as num?)?.toInt() ?? 0,
            cursorMs: (st?['mediaCursor'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }
    _mediaInputs = items;
    if (mounted) setState(() {});
  }

  Future<void> _refreshOutputs() async {
    final st = await _safeCall('GetStreamStatus');
    if (st != null) {
      _streaming = st['outputActive'] == true;
      _streamDuration = (st['outputDuration'] as num?)?.toInt() ?? 0;
      final bytes = (st['outputBytes'] as num?)?.toInt() ?? 0;
      final now = DateTime.now();
      final dt = now.difference(_lastBytesTs).inMilliseconds / 1000.0;
      if (_streaming && dt >= 0.5 && _lastBytes > 0 && bytes >= _lastBytes) {
        _kbps = (((bytes - _lastBytes) * 8) / 1000 / dt).round();
      } else if (!_streaming) {
        _kbps = 0;
      }
      _lastBytes = bytes;
      _lastBytesTs = now;
      _droppedFrames = (st['outputSkippedFrames'] as num?)?.toInt() ?? _droppedFrames;
    }
    final rec = await _safeCall('GetRecordStatus');
    if (rec != null) {
      _recording = rec['outputActive'] == true;
      _recordPaused = rec['outputPaused'] == true;
      _recordDuration = (rec['outputDuration'] as num?)?.toInt() ?? 0;
    }
    final vc = await _safeCall('GetVirtualCamStatus');
    if (vc != null) _virtualCam = vc['outputActive'] == true;
    final rb = await _safeCall('GetReplayBufferStatus');
    if (rb != null) _replayBuffer = rb['outputActive'] == true;
  }

  Future<void> _refreshHotkeys() async {
    final res = await _safeCall('GetHotkeyList');
    final raw = ((res?['hotkeys'] as List?) ?? []).map((e) => e.toString()).toList();
    _allHotkeys = raw;
    final preferred = raw
        .where((h) => RegExp(r'SaveReplay|Screenshot|Transition|mute|StartStream|StopStream|StartRecord|StopRecord', caseSensitive: false).hasMatch(h))
        .toList();
    _hotkeys = (preferred.isNotEmpty ? preferred : raw).take(8).toList();
  }

  void _scheduleNextPreview() {
    _previewTimer?.cancel();
    if (!_appForeground || _previewPaused || _previewIntervalMs == 0 || _client == null || _client!.isDemo) {
      return;
    }
    _previewTimer = Timer(Duration(milliseconds: _previewIntervalMs), _refreshMonitors);
  }

  Future<Uint8List?> _fetchSceneFrame(String sceneName, int width, int quality) async {
    try {
      final res = await _client?.call('GetSourceScreenshot', {
        'sourceName': sceneName,
        'imageFormat': _previewFormat,
        'imageWidth': width,
        'imageCompressionQuality': quality,
      });
      final data = res?['imageData']?.toString();
      if (data != null && data.contains(',')) {
        return base64Decode(data.split(',').last);
      }
      return null;
    } catch (_) {
      // Automatically fall back from webp to jpg if this OBS build doesn't encode webp
      if (_previewFormat == 'webp') {
        _previewFormat = 'jpg';
        return _fetchSceneFrame(sceneName, width, quality);
      }
      return null;
    }
  }

  Future<void> _refreshMonitors() async {
    if (!_appForeground || _previewPaused || _fetchingPreview || _client == null || _client!.isDemo || _previewIntervalMs == 0) {
      return;
    }
    _fetchingPreview = true;
    try {
      // Fetch strictly ONE frame per tick so OBS render thread never spikes or drops frames.
      if (_studioMode && _previewScene.isNotEmpty) {
        _previewToggleTurn = !_previewToggleTurn;
        if (_previewToggleTurn && _programScene.isNotEmpty) {
          final bytes = await _fetchSceneFrame(_programScene, _previewWidth, 50);
          if (bytes != null && mounted) _programFrame.value = bytes;
        } else {
          final bytes = await _fetchSceneFrame(_previewScene, (_previewWidth * 0.8).round(), 46);
          if (bytes != null && mounted) _previewFrame.value = bytes;
        }
      } else if (_programScene.isNotEmpty) {
        final bytes = await _fetchSceneFrame(_programScene, _previewWidth, 50);
        if (bytes != null && mounted) _programFrame.value = bytes;
      }
    } finally {
      _fetchingPreview = false;
      _scheduleNextPreview();
    }
  }

  void _startLoops() {
    _stopLoops();
    _scheduleNextPreview();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!_appForeground) return;
      _statsPollCounter++;
      // Tick clocks locally every 1s for smooth display without extra Wi-Fi traffic
      if (_streaming) _streamDuration += 1000;
      if (_recording && !_recordPaused) _recordDuration += 1000;

      // Poll OBS stats & stream health every 2s so preview & control messages stay priority
      if (_statsPollCounter % 2 == 0) {
        final st = await _safeCall('GetStats');
        if (st != null) {
          _cpuUsage = (st['cpuUsage'] as num?)?.toDouble() ?? _cpuUsage;
          _activeFps = (st['activeFps'] as num?)?.toDouble() ?? _activeFps;
        }
        final ss = await _safeCall('GetStreamStatus');
        if (ss != null) {
          _streaming = ss['outputActive'] == true;
          _streamDuration = (ss['outputDuration'] as num?)?.toInt() ?? _streamDuration;
          final bytes = (ss['outputBytes'] as num?)?.toInt() ?? 0;
          final now = DateTime.now();
          final dt = now.difference(_lastBytesTs).inMilliseconds / 1000.0;
          if (_streaming && dt >= 0.5 && _lastBytes > 0 && bytes >= _lastBytes) {
            _kbps = (((bytes - _lastBytes) * 8) / 1000 / dt).round();
          } else if (!_streaming) {
            _kbps = 0;
          }
          _lastBytes = bytes;
          _lastBytesTs = now;
          _droppedFrames = (ss['outputSkippedFrames'] as num?)?.toInt() ?? _droppedFrames;
        }
      }
      if (mounted) setState(() {});
    });
    _mediaTimer = Timer.periodic(const Duration(milliseconds: 2000), (_) {
      if (_appForeground && _mediaInputs.isNotEmpty && _tabIndex == 3) _refreshMediaControls();
    });
  }

  // ---------------------------------------------------------------------------
  // Formatting helpers
  // ---------------------------------------------------------------------------

  String _fmtDuration(int ms) {
    final s = (ms / 1000).floor();
    final hh = (s ~/ 3600).toString().padLeft(2, '0');
    final mm = ((s % 3600) ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _fmtShort(int ms) {
    final s = (ms / 1000).floor();
    final mm = (s ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  String _kindBadge(String k) {
    if (k.contains('image')) return 'IMG';
    if (k.contains('ffmpeg') || k.contains('vlc')) return 'VID';
    if (k.contains('browser')) return 'WEB';
    if (k.contains('text_')) return 'TXT';
    if (k.contains('color_source')) return 'CLR';
    if (k.contains('v4l2') || k.contains('dshow') || k.contains('av_capture')) return 'CAM';
    if (k.contains('game_capture')) return 'GAM';
    if (k.contains('input_capture')) return 'MIC';
    if (k.contains('output_capture')) return 'AUD';
    return 'SRC';
  }

  String _pickTextKind() {
    if (_inputKinds.contains('text_gdiplus_v3')) return 'text_gdiplus_v3';
    if (_inputKinds.contains('text_gdiplus_v2')) return 'text_gdiplus_v2';
    return 'text_ft2_source_v2';
  }

  String _pickColorKind() {
    if (_inputKinds.contains('color_source_v3')) return 'color_source_v3';
    if (_inputKinds.contains('color_source_v2')) return 'color_source_v2';
    return 'color_source';
  }

  // ---------------------------------------------------------------------------
  // Build Root Shell
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDemo = _client?.isDemo ?? true;
    final isOffline = _client == null || !_client!.isConnected;
    final statusColor = isOffline
        ? ObsColors.liveRed
        : isDemo
            ? ObsColors.demoBlue
            : ObsColors.previewGreen;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(statusColor),
            _buildMonitorStage(isDemo),
            _buildStatsStrip(),
            Expanded(child: _buildDockBody()),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) {
          setState(() => _tabIndex = i);
          if (i == 3) _refreshMediaControls();
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.view_quilt_outlined), selectedIcon: Icon(Icons.view_quilt), label: 'Scenes'),
          NavigationDestination(icon: Icon(Icons.layers_outlined), selectedIcon: Icon(Icons.layers), label: 'Sources'),
          NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Mixer'),
          NavigationDestination(icon: Icon(Icons.perm_media_outlined), selectedIcon: Icon(Icons.perm_media), label: 'Media'),
          NavigationDestination(icon: Icon(Icons.settings_remote_outlined), selectedIcon: Icon(Icons.settings_remote), label: 'Controls'),
        ],
      ),
    );
  }

  Widget _buildTopBar(Color statusColor) {
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: ObsColors.bgDockHeader,
        border: Border(bottom: BorderSide(color: ObsColors.border)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.asset('assets/images/app_icon.png', width: 30, height: 30, fit: BoxFit.cover),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: _openConnectSheet,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'D-OBS Controller',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.1),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(width: 7, height: 7, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle)),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          _serverLabel,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: ObsColors.textSecondary),
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_down, size: 14, color: ObsColors.textSecondary),
                    ],
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            onPressed: _openAddSourceSheet,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
            tooltip: 'Add Image / Video',
            style: IconButton.styleFrom(
              backgroundColor: ObsColors.bgSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
                side: const BorderSide(color: ObsColors.border),
              ),
              minimumSize: const Size(34, 34),
            ),
          ),
          const SizedBox(width: 6),
          _chipBtn(
            label: 'Studio',
            active: _studioMode,
            onTap: () => _safeCall('SetStudioModeEnabled', {'studioModeEnabled': !_studioMode}),
          ),
          const SizedBox(width: 6),
          _chipBtn(
            icon: Icons.wifi,
            primary: true,
            onTap: _openConnectSheet,
          ),
        ],
      ),
    );
  }

  Widget _chipBtn({String? label, IconData? icon, bool active = false, bool primary = false, required VoidCallback onTap}) {
    final bg = primary || active ? ObsColors.accent : ObsColors.bgSurface;
    final border = primary || active ? const Color(0xFF4B81D1) : ObsColors.border;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(5),
        child: Container(
          height: 34,
          padding: EdgeInsets.symmetric(horizontal: label != null ? 10 : 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) Icon(icon, size: 16, color: Colors.white),
              if (label != null)
                Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
            ],
          ),
        ),
      ),
    );
  }

  void _togglePreviewPause() {
    setState(() => _previewPaused = !_previewPaused);
    if (_previewPaused) {
      _previewTimer?.cancel();
      _snack('Preview paused (0% OBS overhead)');
    } else {
      _refreshMonitors();
    }
  }

  Widget _buildMonitorStage(bool isDemo) {
    return RepaintBoundary(
      child: Container(
        color: ObsColors.bgApp,
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Column(
          children: [
            if (_studioMode)
              Row(
                children: [
                  Expanded(
                    child: ObsMonitorView(
                      tallyLabel: 'PREVIEW',
                      tallyColor: ObsColors.previewGreen,
                      borderColor: ObsColors.previewGreen.withValues(alpha: 0.7),
                      sceneName: _previewScene,
                      frameListenable: _previewFrame,
                      isDemo: isDemo,
                      previewPaused: _previewPaused,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ObsMonitorView(
                      tallyLabel: 'PROGRAM',
                      tallyColor: _streaming ? ObsColors.liveRed : const Color(0xFF5A6170),
                      borderColor: _streaming ? ObsColors.liveRed : ObsColors.border,
                      sceneName: _programScene,
                      frameListenable: _programFrame,
                      isDemo: isDemo,
                      isStreaming: _streaming,
                      isRecording: _recording,
                      isVirtualCam: _virtualCam,
                      previewPaused: _previewPaused,
                      onTogglePause: _togglePreviewPause,
                      onFullscreen: _openFullscreenMonitor,
                    ),
                  ),
                ],
              )
            else
              ObsMonitorView(
                tallyLabel: 'PROGRAM',
                tallyColor: _streaming ? ObsColors.liveRed : const Color(0xFF5A6170),
                borderColor: _streaming ? ObsColors.liveRed : ObsColors.border,
                sceneName: _programScene,
                frameListenable: _programFrame,
                isDemo: isDemo,
                isStreaming: _streaming,
                isRecording: _recording,
                isVirtualCam: _virtualCam,
                previewPaused: _previewPaused,
                onTogglePause: _togglePreviewPause,
                onFullscreen: _openFullscreenMonitor,
              ),
            if (_studioMode) _buildStudioBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildStudioBar() {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: ObsColors.bgDock,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: ObsColors.borderSubtle),
      ),
      child: Row(
        children: [
          _smallObsBtn('Cut', () async {
            final prev = _currentTransition;
            await _safeCall('SetTBarPosition', {'position': 0.0, 'release': true});
            await _safeCall('SetCurrentSceneTransition', {'transitionName': 'Cut'});
            await _safeCall('TriggerStudioModeTransition');
            if (mounted) setState(() => _tbar = 0);
            _refreshMonitors();
            if (prev != 'Cut') {
              Future.delayed(const Duration(milliseconds: 120), () {
                _safeCall('SetCurrentSceneTransition', {'transitionName': prev});
              });
            }
          }),
          const SizedBox(width: 6),
          _smallObsBtn(
            'Transition',
            () async {
              await _safeCall('SetTBarPosition', {'position': 0.0, 'release': true});
              await _safeCall('TriggerStudioModeTransition');
              if (mounted) setState(() => _tbar = 0);
              _refreshMonitors();
            },
            accent: true,
          ),
          const SizedBox(width: 8),
          Text(
            _tbar > 0.005 ? '${(_tbar * 100).round()}%' : 'T-BAR',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              color: _tbar > 0.005 ? ObsColors.demoBlue : ObsColors.textMuted,
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
              child: Slider(
                value: _tbar,
                onChanged: (v) {
                  setState(() => _tbar = v);
                  final now = DateTime.now();
                  if (now.difference(_lastTbarSend).inMilliseconds >= 33) {
                    _lastTbarSend = now;
                    _safeCall('SetTBarPosition', {'position': v, 'release': false});
                  }
                },
                onChangeEnd: (v) async {
                  if (v >= 0.98) {
                    // Dragged full: complete transition from Preview -> Program and reset T-bar
                    await _safeCall('SetTBarPosition', {'position': 1.0, 'release': true});
                    if (mounted) setState(() => _tbar = 0);
                    _refreshMonitors();
                  } else if (v <= 0.02) {
                    // Returned to start: release T-bar cleanly without transitioning
                    await _safeCall('SetTBarPosition', {'position': 0.0, 'release': true});
                    if (mounted) setState(() => _tbar = 0);
                  } else {
                    // Stay right where the user dragged it and keep OBS held at exact position
                    await _safeCall('SetTBarPosition', {'position': v, 'release': false});
                    if (mounted) setState(() => _tbar = v);
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsStrip() {
    Widget stat(String value, String label, {Color? valColor}) => RichText(
          text: TextSpan(
            style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ObsColors.textSecondary),
            children: [
              TextSpan(text: value, style: TextStyle(fontWeight: FontWeight.w700, color: valColor ?? ObsColors.textPrimary)),
              TextSpan(text: ' $label'),
            ],
          ),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: const BoxDecoration(
        color: ObsColors.bgDock,
        border: Border(
          top: BorderSide(color: ObsColors.borderSubtle),
          bottom: BorderSide(color: ObsColors.border),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 10,
        runSpacing: 2,
        children: [
          stat(_fmtDuration(_streamDuration), 'LIVE', valColor: _streaming ? const Color(0xFFFF6B6B) : null),
          stat(_fmtDuration(_recordDuration), 'REC', valColor: _recording ? const Color(0xFFFF7B7B) : null),
          stat('${_cpuUsage.toStringAsFixed(1)}%', 'CPU'),
          stat(_activeFps.toStringAsFixed(1), 'FPS'),
          stat('$_droppedFrames', 'Drop'),
          stat('$_kbps', 'kb/s'),
        ],
      ),
    );
  }

  Widget _buildDockBody() {
    switch (_tabIndex) {
      case 0:
        return _buildScenesDock();
      case 1:
        return _buildSourcesDock();
      case 2:
        return _buildMixerDock();
      case 3:
        return _buildMediaDock();
      default:
        return _buildControlsDock();
    }
  }

  Widget _dockWrapper({required String title, String? subtitle, List<Widget>? actions, required Widget child}) {
    return Container(
      margin: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: ObsColors.bgDock,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: ObsColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: ObsColors.bgDockHeader,
              border: Border(bottom: BorderSide(color: ObsColors.border)),
            ),
            child: Row(
              children: [
                Text(title, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text('· $subtitle', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: ObsColors.textSecondary)),
                  ),
                ] else
                  const Spacer(),
                ...?actions,
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _smallObsBtn(String label, VoidCallback? onTap, {bool accent = false, bool danger = false}) {
    return Material(
      color: accent
          ? ObsColors.accent
          : danger
              ? ObsColors.liveRed.withValues(alpha: 0.22)
              : ObsColors.bgSurface,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: accent
                  ? const Color(0xFF4680D1)
                  : danger
                      ? ObsColors.liveRed.withValues(alpha: 0.6)
                      : ObsColors.border,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: danger ? const Color(0xFFFF9090) : Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Dock 1: Scenes
  // ---------------------------------------------------------------------------

  Widget _buildScenesDock() {
    return _dockWrapper(
      title: 'Scenes',
      actions: [
        IconButton(
          onPressed: () => setState(() => _scenesGridView = !_scenesGridView),
          icon: Icon(_scenesGridView ? Icons.view_list : Icons.grid_view, size: 17),
          tooltip: 'Toggle List / Grid',
        ),
        _smallObsBtn('+ New', _openCreateSceneDialog),
      ],
      child: _scenes.isEmpty
          ? const Center(child: Text('No scenes found. Tap + New to create one.', style: TextStyle(color: ObsColors.textMuted)))
          : _scenesGridView
              ? GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.1,
                  ),
                  itemCount: _scenes.length,
                  itemBuilder: (_, i) => _sceneCard(_scenes[i], grid: true),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(8),
                  itemCount: _scenes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 5),
                  itemBuilder: (_, i) => _sceneCard(_scenes[i]),
                ),
    );
  }

  Widget _sceneCard(String scene, {bool grid = false}) {
    final isPgm = scene == _programScene;
    final isPvw = _studioMode && scene == _previewScene;
    final bg = isPgm
        ? ObsColors.liveRed.withValues(alpha: 0.22)
        : isPvw
            ? ObsColors.previewGreen.withValues(alpha: 0.18)
            : ObsColors.bgSurface;
    final border = isPgm
        ? ObsColors.liveRed.withValues(alpha: 0.65)
        : isPvw
            ? ObsColors.previewGreen.withValues(alpha: 0.65)
            : Colors.transparent;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: () {
          if (_studioMode) {
            _safeCall('SetCurrentPreviewScene', {'sceneName': scene});
          } else {
            _safeCall('SetCurrentProgramScene', {'sceneName': scene});
          }
        },
        onLongPress: () => _openSceneOptionsSheet(scene),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  scene,
                  maxLines: grid ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
              if (isPvw) _sceneBadge('PVW', ObsColors.previewGreen),
              if (isPgm) _sceneBadge('PGM', ObsColors.liveRed),
              GestureDetector(
                onTap: () => _openSceneOptionsSheet(scene),
                child: const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(Icons.edit_outlined, size: 17, color: ObsColors.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sceneBadge(String text, Color color) => Container(
        margin: const EdgeInsets.only(left: 4),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
        child: Text(text, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white)),
      );

  // ---------------------------------------------------------------------------
  // Dock 2: Sources
  // ---------------------------------------------------------------------------

  Widget _buildSourcesDock() {
    return _dockWrapper(
      title: 'Sources',
      subtitle: _editScene,
      actions: [
        _smallObsBtn('+ Add', _openAddSourceSheet, accent: true),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: Row(
              children: [
                Expanded(child: _quickActionTile(Icons.image_outlined, 'Add Image', () => _pickPhoneMedia(FileType.image))),
                const SizedBox(width: 6),
                Expanded(child: _quickActionTile(Icons.movie_outlined, 'Add Video', () => _pickPhoneMedia(FileType.video))),
                const SizedBox(width: 6),
                Expanded(child: _quickActionTile(Icons.videocam_outlined, 'Phone Cam', _openMobileCameraSheet)),
              ],
            ),
          ),
          Expanded(
            child: _sceneItems.isEmpty
                ? const Center(child: Text('No sources in this scene yet.', style: TextStyle(color: ObsColors.textMuted)))
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: _sceneItems.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 5),
                    itemBuilder: (_, idx) {
                      final item = _sceneItems[idx];
                      return Opacity(
                        opacity: item.sceneItemEnabled ? 1 : 0.52,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: ObsColors.bgSurface,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 28,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: ObsColors.bgInput,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(_kindBadge(item.inputKind), style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: ObsColors.textSecondary)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: InkWell(
                                  onTap: () => _openSourceInspectorSheet(item),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(item.sourceName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                                      Text(item.inputKind, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: ObsColors.textMuted)),
                                    ],
                                  ),
                                ),
                              ),
                              IconButton(
                                iconSize: 17,
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Edit source',
                                onPressed: () => _openSourceInspectorSheet(item),
                                icon: const Icon(Icons.edit_outlined, color: ObsColors.textSecondary),
                              ),
                              IconButton(
                                iconSize: 17,
                                visualDensity: VisualDensity.compact,
                                onPressed: idx == 0
                                    ? null
                                    : () {
                                        final obsIdx = _sceneItems.length - 1 - (idx - 1);
                                        _safeCall('SetSceneItemIndex', {
                                          'sceneName': _editScene,
                                          'sceneItemId': item.sceneItemId,
                                          'sceneItemIndex': obsIdx,
                                        });
                                      },
                                icon: const Icon(Icons.arrow_upward),
                              ),
                              IconButton(
                                iconSize: 17,
                                visualDensity: VisualDensity.compact,
                                onPressed: idx == _sceneItems.length - 1
                                    ? null
                                    : () {
                                        final obsIdx = _sceneItems.length - 1 - (idx + 1);
                                        _safeCall('SetSceneItemIndex', {
                                          'sceneName': _editScene,
                                          'sceneItemId': item.sceneItemId,
                                          'sceneItemIndex': obsIdx,
                                        });
                                      },
                                icon: const Icon(Icons.arrow_downward),
                              ),
                              IconButton(
                                iconSize: 18,
                                visualDensity: VisualDensity.compact,
                                color: item.sceneItemEnabled ? ObsColors.textPrimary : ObsColors.textMuted,
                                onPressed: () => _safeCall('SetSceneItemEnabled', {
                                  'sceneName': _editScene,
                                  'sceneItemId': item.sceneItemId,
                                  'sceneItemEnabled': !item.sceneItemEnabled,
                                }),
                                icon: Icon(item.sceneItemEnabled ? Icons.visibility : Icons.visibility_off),
                              ),
                              IconButton(
                                iconSize: 17,
                                visualDensity: VisualDensity.compact,
                                color: item.sceneItemLocked ? ObsColors.warnAmber : ObsColors.textSecondary,
                                onPressed: () => _safeCall('SetSceneItemLocked', {
                                  'sceneName': _editScene,
                                  'sceneItemId': item.sceneItemId,
                                  'sceneItemLocked': !item.sceneItemLocked,
                                }),
                                icon: Icon(item.sceneItemLocked ? Icons.lock : Icons.lock_open),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _quickActionTile(IconData icon, String label, VoidCallback onTap) {
    return Material(
      color: ObsColors.bgSurface,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(5),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: ObsColors.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: ObsColors.textPrimary),
              const SizedBox(width: 4),
              Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Dock 3: Audio Mixer
  // ---------------------------------------------------------------------------

  Widget _buildMixerDock() {
    return _dockWrapper(
      title: 'Audio Mixer',
      actions: [
        _smallObsBtn(_allMuted ? 'Unmute All' : 'Mute All', () async {
          _allMuted = !_allMuted;
          for (final a in _audioInputs) {
            await _safeCall('SetInputMute', {'inputName': a.name, 'inputMuted': _allMuted});
          }
          if (mounted) setState(() {});
        }),
      ],
      child: _audioInputs.isEmpty
          ? const Center(child: Text('No audio inputs found.', style: TextStyle(color: ObsColors.textMuted)))
          : ListView.separated(
              padding: const EdgeInsets.all(8),
              itemCount: _audioInputs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (_, i) {
                final a = _audioInputs[i];
                final dbText = a.volumeDb <= -59.5 ? '-∞ dB' : '${a.volumeDb.toStringAsFixed(1)} dB';
                return Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: ObsColors.bgSurface,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: ObsColors.borderSubtle),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(a.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                          Text(dbText, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: ObsColors.textSecondary)),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => ObsFiltersSheet(
                                client: _client!,
                                sourceName: a.name,
                                onNotify: _snack,
                              ),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: Icon(Icons.auto_fix_high, size: 17, color: ObsColors.textSecondary),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => _openAudioPropsSheet(a.name),
                            child: const Icon(Icons.settings, size: 17, color: ObsColors.textSecondary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      RepaintBoundary(
                        child: ValueListenableBuilder<double>(
                          valueListenable: a.meterNotifier,
                          builder: (_, peak, _) => ObsVuMeter(peakMul: peak, muted: a.muted),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Material(
                            color: a.muted ? ObsColors.liveRed.withValues(alpha: 0.25) : ObsColors.bgDock,
                            borderRadius: BorderRadius.circular(4),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(4),
                              onTap: () => _safeCall('ToggleInputMute', {'inputName': a.name}),
                              child: Container(
                                width: 36,
                                height: 30,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: a.muted ? ObsColors.liveRed : ObsColors.border),
                                ),
                                child: Icon(
                                  a.muted ? Icons.volume_off : Icons.volume_up,
                                  size: 17,
                                  color: a.muted ? const Color(0xFFFF7A7A) : Colors.white,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              min: -60,
                              max: 6,
                              value: a.volumeDb.clamp(-60, 6),
                              onChanged: (v) {
                                setState(() => a.volumeDb = v);
                                final now = DateTime.now();
                                if (now.difference(_lastFaderSend).inMilliseconds >= 40) {
                                  _lastFaderSend = now;
                                  _safeCall('SetInputVolume', {'inputName': a.name, 'inputVolumeDb': v <= -59.5 ? -100 : v});
                                }
                              },
                              onChangeEnd: (v) {
                                _safeCall('SetInputVolume', {'inputName': a.name, 'inputVolumeDb': v <= -59.5 ? -100 : v});
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  // ---------------------------------------------------------------------------
  // Dock 4: Media Controls & Phone-Hosted Media Library
  // ---------------------------------------------------------------------------

  Widget _buildMediaDock() {
    final hosted = _mediaServer.items;
    return _dockWrapper(
      title: 'Media Controls',
      actions: [
        _smallObsBtn('+ Add Media', () => _pickPhoneMedia(FileType.media), accent: true),
      ],
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          if (_mediaInputs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: Text('No active video/media sources in OBS yet.', style: TextStyle(color: ObsColors.textMuted, fontSize: 12)),
              ),
            )
          else
            ..._mediaInputs.map((m) {
              final playing = m.state == 'OBS_MEDIA_STATE_PLAYING';
              final progress = m.durationMs > 0 ? (m.cursorMs / m.durationMs).clamp(0.0, 1.0) : 0.0;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ObsColors.bgSurface,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: ObsColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(m.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: playing ? ObsColors.previewGreen.withValues(alpha: 0.22) : ObsColors.bgDock,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            playing ? 'PLAYING' : m.state.replaceFirst('OBS_MEDIA_STATE_', ''),
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: playing ? const Color(0xFF5CE096) : ObsColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text(_fmtShort(m.cursorMs), style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ObsColors.textSecondary)),
                        Expanded(
                          child: Slider(
                            value: progress,
                            onChanged: m.durationMs > 0
                                ? (v) => setState(() => m.cursorMs = (v * m.durationMs).round())
                                : null,
                            onChangeEnd: (v) async {
                              await _safeCall('SetMediaInputCursor', {
                                'inputName': m.name,
                                'mediaCursor': (v * m.durationMs).round(),
                              });
                            },
                          ),
                        ),
                        Text(_fmtShort(m.durationMs), style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ObsColors.textSecondary)),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(child: _smallObsBtn('Restart', () => _mediaAct(m.name, 'RESTART'))),
                        const SizedBox(width: 6),
                        Expanded(child: _smallObsBtn(playing ? 'Pause' : 'Play', () => _mediaAct(m.name, playing ? 'PAUSE' : 'PLAY'), accent: true)),
                        const SizedBox(width: 6),
                        Expanded(child: _smallObsBtn('Stop', () => _mediaAct(m.name, 'STOP'))),
                      ],
                    ),
                  ],
                ),
              );
            }),
          const Divider(height: 22),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'PHONE-HOSTED MEDIA SERVER',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary, letterSpacing: 0.5),
                ),
              ),
              Text(
                _mediaServer.isRunning ? _mediaServer.baseUrl : 'Starting…',
                style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: ObsColors.demoBlue),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (hosted.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ObsColors.bgInput,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: ObsColors.borderSubtle),
              ),
              child: const Text(
                'Tap "+ Add Media" to pick any photo or video from your phone. This app serves it directly over Wi-Fi right into OBS — zero PC software needed!',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: ObsColors.textSecondary),
              ),
            )
          else
            ...hosted.map(
              (item) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ObsColors.bgSurface,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: item.kind == 'image'
                          ? Image.file(File(item.localPhonePath), width: 48, height: 34, fit: BoxFit.cover)
                          : Container(
                              width: 48,
                              height: 34,
                              color: ObsColors.bgInput,
                              child: const Icon(Icons.movie_outlined, size: 18, color: ObsColors.textSecondary),
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.originalName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                          Text('${item.kind.toUpperCase()} · ${PhoneMediaServer.formatBytes(item.sizeBytes)}', style: const TextStyle(fontSize: 10.5, color: ObsColors.textMuted)),
                        ],
                      ),
                    ),
                    _smallObsBtn('Add', () => _openAddMediaConfirmSheet(item), accent: true),
                    const SizedBox(width: 4),
                    IconButton(
                      iconSize: 18,
                      onPressed: () {
                        _mediaServer.removeItem(item.filename);
                        setState(() {});
                      },
                      icon: const Icon(Icons.delete_outline, color: Color(0xFFFF8080)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _mediaAct(String name, String action) async {
    await _safeCall('TriggerMediaInputAction', {
      'inputName': name,
      'mediaAction': 'OBS_WEBSOCKET_MEDIA_INPUT_ACTION_$action',
    });
    Future.delayed(const Duration(milliseconds: 120), _refreshMediaControls);
  }

  // ---------------------------------------------------------------------------
  // Dock 5: Controls (Full Remote)
  // ---------------------------------------------------------------------------

  Widget _buildControlsDock() {
    return _dockWrapper(
      title: 'Controls',
      actions: [_smallObsBtn('Settings', _openSettingsSheet)],
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          _ctrlBtn(
            label: _streaming ? 'Stop Streaming' : 'Start Streaming',
            activeColor: _streaming ? ObsColors.liveRed : null,
            onTap: () => _safeCall('ToggleStream'),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _ctrlBtn(
                  label: _recording ? 'Stop Recording' : 'Start Recording',
                  activeColor: _recording ? ObsColors.recRed : null,
                  onTap: () => _safeCall('ToggleRecord'),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 82,
                child: _ctrlBtn(
                  label: _recordPaused ? 'Resume' : 'Pause',
                  activeColor: _recordPaused ? ObsColors.accent : null,
                  onTap: _recording ? () => _safeCall('ToggleRecordPause') : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _ctrlBtn(
            label: _virtualCam ? 'Stop Virtual Camera' : 'Start Virtual Camera',
            activeColor: _virtualCam ? ObsColors.accent : null,
            onTap: () => _safeCall('ToggleVirtualCam'),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _ctrlBtn(
                  label: _replayBuffer ? 'Stop Replay Buffer' : 'Start Replay Buffer',
                  activeColor: _replayBuffer ? ObsColors.accent : null,
                  onTap: () => _safeCall('ToggleReplayBuffer'),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 82,
                child: _ctrlBtn(
                  label: 'Save',
                  onTap: _replayBuffer ? () => _safeCall('SaveReplayBuffer') : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _ctrlBtn(
            label: 'Studio Mode',
            activeColor: _studioMode ? ObsColors.accent : null,
            onTap: () => _safeCall('SetStudioModeEnabled', {'studioModeEnabled': !_studioMode}),
          ),
          const SizedBox(height: 6),
          _ctrlBtn(
            label: 'Mobile Camera (Wi-Fi)',
            onTap: _openMobileCameraSheet,
          ),
          const SizedBox(height: 12),
          _sectionCard(
            title: 'Scene Transitions',
            child: Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _transitions.contains(_currentTransition) ? _currentTransition : null,
                    decoration: const InputDecoration(),
                    dropdownColor: ObsColors.bgDockHeader,
                    items: _transitions.map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 12.5)))).toList(),
                    onChanged: (v) {
                      if (v != null) _safeCall('SetCurrentSceneTransition', {'transitionName': v});
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    initialValue: '$_transitionDuration',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(suffixText: 'ms'),
                    onFieldSubmitted: (v) {
                      final ms = int.tryParse(v) ?? 300;
                      _safeCall('SetCurrentSceneTransitionDuration', {'transitionDuration': ms});
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _sectionCard(
            title: 'Workspace',
            child: Column(
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _profiles.contains(_currentProfile) ? _currentProfile : null,
                  decoration: const InputDecoration(labelText: 'Profile'),
                  dropdownColor: ObsColors.bgDockHeader,
                  items: _profiles.map((p) => DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) {
                    if (v != null) _safeCall('SetCurrentProfile', {'profileName': v});
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _collections.contains(_currentCollection) ? _currentCollection : null,
                  decoration: const InputDecoration(labelText: 'Scene Collection'),
                  dropdownColor: ObsColors.bgDockHeader,
                  items: _collections.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) {
                    if (v != null) _safeCall('SetCurrentSceneCollection', {'sceneCollectionName': v});
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _sectionCard(
            title: 'OBS Studio Tools (Full Desktop)',
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _smallObsBtn('Video / Canvas', () {
                  if (_client == null) return;
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ObsVideoSettingsSheet(client: _client!, onNotify: _snack),
                  );
                }),
                _smallObsBtn('Stream & Output', () {
                  if (_client == null) return;
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ObsStreamServiceSheet(client: _client!, onNotify: _snack),
                  );
                }),
                _smallObsBtn('Stats & CPU', () {
                  if (_client == null) return;
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ObsStatsSheet(client: _client!),
                  );
                }),
                _smallObsBtn('Split Rec File', () async {
                  await _safeCall('SplitRecordFile');
                  _snack('Split recording file requested', success: true);
                }),
                _smallObsBtn('Add Chapter', () async {
                  await _safeCall('CreateRecordChapter', {'chapterName': 'Chapter ${DateTime.now().toLocal().toString().substring(11, 19)}'});
                  _snack('Chapter marker added', success: true);
                }),
                _smallObsBtn('Save Screenshot', () async {
                  final path = 'dobs_${DateTime.now().millisecondsSinceEpoch}.png';
                  await _safeCall('SaveSourceScreenshot', {
                    'sourceName': _programScene,
                    'imageFormat': 'png',
                    'imageFilePath': path,
                  });
                  _snack('Saved screenshot on OBS PC ($path)', success: true);
                }),
                _smallObsBtn('Multiview Projector', () async {
                  await _safeCall('OpenVideoMixProjector', {'videoMixType': 'OBS_WEBSOCKET_VIDEO_MIX_TYPE_MULTIVIEW'});
                  _snack('Opened Multiview projector on laptop', success: true);
                }),
                _smallObsBtn('Program Projector', () async {
                  await _safeCall('OpenVideoMixProjector', {'videoMixType': 'OBS_WEBSOCKET_VIDEO_MIX_TYPE_PROGRAM'});
                  _snack('Opened Program projector on laptop', success: true);
                }),
                _smallObsBtn('New Profile', _openCreateProfileDialog),
                _smallObsBtn('New Collection', _openCreateCollectionDialog),
                if (_allHotkeys.isNotEmpty)
                  _smallObsBtn('All Hotkeys (${_allHotkeys.length})', () {
                    if (_client == null) return;
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => ObsAllHotkeysSheet(client: _client!, hotkeys: _allHotkeys, onNotify: _snack),
                    );
                  }),
              ],
            ),
          ),
          if (_hotkeys.isNotEmpty) ...[
            const SizedBox(height: 8),
            _sectionCard(
              title: 'Quick Hotkeys',
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _hotkeys.map((hk) {
                  final pretty = hk.replaceFirst(RegExp(r'^OBSBasic\.|^libobs\.'), '').replaceAll('_', ' ');
                  return _smallObsBtn(pretty, () async {
                    await _safeCall('TriggerHotkeyByName', {'hotkeyName': hk});
                    _snack('Triggered: $pretty', success: true);
                  });
                }).toList(),
              ),
            ),
          ],
          const SizedBox(height: 10),
          _ctrlBtn(label: 'Auto-Detect / Switch OBS Server', onTap: _openConnectSheet),
        ],
      ),
    );
  }

  Widget _ctrlBtn({required String label, Color? activeColor, VoidCallback? onTap}) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Material(
        color: activeColor ?? ObsColors.bgSurface,
        borderRadius: BorderRadius.circular(5),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          child: Container(
            height: 40,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: activeColor != null ? Colors.white24 : ObsColors.border,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (activeColor != null) ...[
                  Container(width: 8, height: 8, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionCard({required String title, required Widget child}) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0x28000000),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: ObsColors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title.toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: ObsColors.textSecondary, letterSpacing: 0.5)),
            const SizedBox(height: 8),
            child,
          ],
        ),
      );

  // ---------------------------------------------------------------------------
  // Bottom Sheets & Modals
  // ---------------------------------------------------------------------------

  void _openFullscreenMonitor() {
    showDialog(
      context: context,
      builder: (_) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 14),
                  Expanded(child: Text('PROGRAM · $_programScene', style: const TextStyle(fontWeight: FontWeight.w700))),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
                ],
              ),
              Expanded(
                child: Center(
                  child: ObsMonitorView(
                    tallyLabel: 'PROGRAM',
                    tallyColor: _streaming ? ObsColors.liveRed : const Color(0xFF5A6170),
                    borderColor: Colors.transparent,
                    sceneName: _programScene,
                    frameListenable: _programFrame,
                    isDemo: _client?.isDemo ?? true,
                    isStreaming: _streaming,
                    isRecording: _recording,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openConnectSheet() async {
    final saved = await _discovery.loadSavedServers();
    if (!mounted) return;
    final hostCtrl = TextEditingController(text: saved.isNotEmpty ? saved.first.host : '');
    final portCtrl = TextEditingController(text: '4455');
    final passCtrl = TextEditingController();
    final subnetCtrl = TextEditingController();
    var scanning = false;
    var scanProgress = '';
    var errorMsg = '';
    var found = <DiscoveredObsServer>[];

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Auto-Detect & Connect OBS Server', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  'Wi-Fi LAN Only · ${_wifiStatus.signalLabel}${_wifiStatus.ip != null ? " · ${_wifiStatus.ip}" : ""} — zero internet, lowest latency.',
                  style: const TextStyle(fontSize: 11.5, color: ObsColors.previewGreen, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: subnetCtrl, decoration: const InputDecoration(hintText: 'Auto Wi-Fi subnet (e.g. 192.168.1)'))),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: ObsColors.accent, foregroundColor: Colors.white),
                      onPressed: scanning
                          ? null
                          : () async {
                              setS(() {
                                scanning = true;
                                errorMsg = '';
                                scanProgress = 'Scanning Wi-Fi…';
                              });
                              final res = await _discovery.scanNetwork(
                                port: int.tryParse(portCtrl.text) ?? 4455,
                                subnetOverride: subnetCtrl.text.trim(),
                                onProgress: (done, total) => setS(() => scanProgress = 'Scanned $done / $total'),
                              );
                              setS(() {
                                found = res;
                                scanning = false;
                                scanProgress = res.isEmpty ? 'No OBS servers found on Wi-Fi.' : 'Found ${res.length} server(s)';
                              });
                            },
                      icon: const Icon(Icons.radar, size: 16),
                      label: Text(scanning ? 'Scanning' : 'Scan LAN'),
                    ),
                  ],
                ),
                if (scanProgress.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(scanProgress, style: const TextStyle(fontSize: 11, color: ObsColors.textSecondary)),
                ],
                for (final s in found)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: ObsColors.bgSurface, borderRadius: BorderRadius.circular(6)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${s.name}${s.authRequired ? ' 🔒' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('${s.host}:${s.port} · OBS ${s.obsStudioVersion} · ${s.latencyMs}ms', style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ObsColors.textSecondary)),
                            ],
                          ),
                        ),
                        _smallObsBtn('Connect', () async {
                          hostCtrl.text = s.host;
                          portCtrl.text = '${s.port}';
                          if (s.authRequired && passCtrl.text.isEmpty) {
                            setS(() => errorMsg = 'Enter the OBS WebSocket password below.');
                            return;
                          }
                          try {
                            await _connectReal(host: s.host, port: s.port, password: passCtrl.text, name: s.name);
                            if (ctx.mounted) Navigator.pop(ctx);
                          } catch (e) {
                            setS(() => errorMsg = e.toString());
                          }
                        }, accent: true),
                      ],
                    ),
                  ),
                const Divider(height: 22),
                const Text('MANUAL CONNECTION', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ObsColors.textSecondary)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(flex: 3, child: TextField(controller: hostCtrl, decoration: const InputDecoration(labelText: 'Host / IP', hintText: '192.168.1.50'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: portCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port'))),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Password (if enabled in OBS)')),
                if (errorMsg.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(errorMsg, style: const TextStyle(fontSize: 11.5, color: Color(0xFFFF8080))),
                ],
                const SizedBox(height: 10),
                _ctrlBtn(
                  label: 'Connect to OBS',
                  activeColor: ObsColors.accent,
                  onTap: () async {
                    final h = hostCtrl.text.trim();
                    if (h.isEmpty) {
                      setS(() => errorMsg = 'Enter an IP address or hostname.');
                      return;
                    }
                    try {
                      await _connectReal(host: h, port: int.tryParse(portCtrl.text) ?? 4455, password: passCtrl.text);
                      if (ctx.mounted) Navigator.pop(ctx);
                    } catch (e) {
                      setS(() => errorMsg = e.toString());
                    }
                  },
                ),
                const SizedBox(height: 8),
                _ctrlBtn(
                  label: 'Use Demo Studio Mode',
                  onTap: () async {
                    await _connectDemo();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickPhoneMedia(FileType type) async {
    try {
      final picked = await FilePicker.pickFile(type: type);
      if (picked == null || picked.path == null) return;
      final item = await _mediaServer.hostLocalFile(
        filePath: picked.path!,
        originalName: picked.name,
      );
      if (mounted) setState(() {});
      await _openAddMediaConfirmSheet(item);
    } catch (e) {
      _snack('File pick failed: $e', error: true);
    }
  }

  Future<void> _openAddMediaConfirmSheet(HostedMediaItem item) async {
    final nameCtrl = TextEditingController(
      text: item.originalName.replaceFirst(RegExp(r'\.[^.]+$'), ''),
    );
    var mode = 'phone_stream'; // phone_stream | pc_helper
    var loop = true;
    var restart = true;
    var busy = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Add ${item.kind.toUpperCase()} to "$_editScene"', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              if (item.kind == 'image')
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.file(File(item.localPhonePath), height: 150, fit: BoxFit.contain),
                ),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Source Name')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: mode,
                decoration: const InputDecoration(labelText: 'Transfer Mode'),
                dropdownColor: ObsColors.bgDockHeader,
                items: [
                  const DropdownMenuItem(value: 'phone_stream', child: Text('Zero-Setup Phone Stream (no PC helper)')),
                  if (_helperUrl.isNotEmpty)
                    const DropdownMenuItem(value: 'pc_helper', child: Text('Save Permanently to PC Helper')),
                ],
                onChanged: (v) => setS(() => mode = v ?? 'phone_stream'),
              ),
              if (item.kind != 'image') ...[
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: loop,
                  title: const Text('Loop continuously', style: TextStyle(fontSize: 12.5)),
                  onChanged: (v) => setS(() => loop = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: restart,
                  title: const Text('Restart when scene activates', style: TextStyle(fontSize: 12.5)),
                  onChanged: (v) => setS(() => restart = v ?? true),
                ),
              ],
              Text(item.httpUrl, style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ObsColors.textMuted)),
              const SizedBox(height: 10),
              _ctrlBtn(
                label: busy ? 'Adding to OBS…' : 'Add to "$_editScene"',
                activeColor: ObsColors.accent,
                onTap: busy
                    ? null
                    : () async {
                        setS(() => busy = true);
                        try {
                          String? pcPath;
                          if (mode == 'pc_helper' && _helperUrl.isNotEmpty) {
                            pcPath = await _mediaServer.uploadToPcHelper(item: item, helperBaseUrl: _helperUrl);
                          }
                          final sourceName = '${nameCtrl.text.trim().isEmpty ? 'Media' : nameCtrl.text.trim()} (${DateTime.now().millisecondsSinceEpoch % 1000})';
                          final String kind;
                          final Map<String, dynamic> settings;
                          if (item.kind == 'image') {
                            if (pcPath != null) {
                              kind = 'image_source';
                              settings = {'file': pcPath};
                            } else {
                              kind = 'browser_source';
                              settings = {
                                'url': item.httpUrl,
                                'width': 1280,
                                'height': 720,
                                'css': 'body{margin:0;background:transparent;display:flex;align-items:center;justify-content:center;height:100vh}img{max-width:100%;max-height:100%;object-fit:contain}',
                              };
                            }
                          } else {
                            kind = 'ffmpeg_source';
                            settings = pcPath != null
                                ? {'local_file': pcPath, 'is_local_file': true, 'looping': loop, 'restart_on_activate': restart}
                                : {'input': item.httpUrl, 'is_local_file': false, 'looping': loop, 'restart_on_activate': restart};
                          }
                          await _client?.call('CreateInput', {
                            'sceneName': _editScene,
                            'inputName': sourceName,
                            'inputKind': kind,
                            'inputSettings': settings,
                            'sceneItemEnabled': true,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          _snack('Added "$sourceName" to $_editScene', success: true);
                        } catch (e) {
                          setS(() => busy = false);
                          _snack('Failed: $e', error: true);
                        }
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openMobileCameraSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => MobileCameraSheet(
        cameraService: _mobileCam,
        targetSceneName: _editScene,
        onAddToObs: (streamUrl, sourceName, useBrowser) async {
          final uniqueName = '$sourceName (${DateTime.now().millisecondsSinceEpoch % 1000})';
          if (useBrowser) {
            await _safeCall('CreateInput', {
              'sceneName': _editScene,
              'inputName': uniqueName,
              'inputKind': 'browser_source',
              'inputSettings': {
                'url': streamUrl,
                'width': 1280,
                'height': 720,
                'css': 'body{margin:0;background:#000;overflow:hidden;display:flex;align-items:center;justify-content:center;height:100vh}img{width:100%;height:100%;object-fit:contain}',
              },
              'sceneItemEnabled': true,
            });
          } else {
            await _safeCall('CreateInput', {
              'sceneName': _editScene,
              'inputName': uniqueName,
              'inputKind': 'ffmpeg_source',
              'inputSettings': {
                'input': streamUrl,
                'is_local_file': false,
                'buffering_mb': 1,
                'reconnect_delay_sec': 1,
                'hw_decode': true,
              },
              'sceneItemEnabled': true,
            });
          }
          _snack('Added "$uniqueName" to $_editScene', success: true);
        },
      ),
    );
  }

  void _openAddSourceSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            const SizedBox(width: double.infinity, child: Text('Add Source', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
            _sheetOpt(ctx, Icons.videocam, 'Mobile Camera (Live)', _openMobileCameraSheet),
            _sheetOpt(ctx, Icons.image_outlined, 'Image (Phone)', () => _pickPhoneMedia(FileType.image)),
            _sheetOpt(ctx, Icons.movie_outlined, 'Video (Phone)', () => _pickPhoneMedia(FileType.video)),
            _sheetOpt(ctx, Icons.text_fields, 'Text Overlay', _openCreateTextDialog),
            _sheetOpt(ctx, Icons.public, 'Browser Source', _openCreateBrowserDialog),
            _sheetOpt(ctx, Icons.palette_outlined, 'Color Source', _openCreateColorDialog),
            _sheetOpt(ctx, Icons.folder_open, 'PC Path / URL', _openCreatePathDialog),
          ],
        ),
      ),
    );
  }

  Widget _sheetOpt(BuildContext ctx, IconData icon, String label, VoidCallback onTap) {
    final w = (MediaQuery.of(ctx).size.width - 42) / 2;
    return SizedBox(
      width: w,
      child: Material(
        color: ObsColors.bgSurface,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            Navigator.pop(ctx);
            onTap();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: ObsColors.border)),
            child: Row(
              children: [
                Icon(icon, size: 18, color: ObsColors.textPrimary),
                const SizedBox(width: 8),
                Flexible(child: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openCreateSceneDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Scene', style: TextStyle(fontSize: 15)),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. BRB Camera')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              await _safeCall('CreateScene', {'sceneName': name});
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  void _openSceneOptionsSheet(String scene) {
    if (_client == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SceneEditorSheet(
        client: _client!,
        sceneName: scene,
        transitions: _transitions,
        canDelete: _scenes.length > 1,
        onNotify: _snack,
        onChanged: () {
          _refreshScenes();
          _refreshSceneItems();
        },
      ),
    );
  }

  void _openCreateProfileDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Profile', style: TextStyle(fontSize: 15)),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. Vertical 9:16')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              await _safeCall('CreateProfile', {'profileName': name});
              await _refreshProfiles();
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('Created profile "$name"', success: true);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  void _openCreateCollectionDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Scene Collection', style: TextStyle(fontSize: 15)),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. Gaming Stream')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              await _safeCall('CreateSceneCollection', {'sceneCollectionName': name});
              await _refreshProfiles();
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('Created collection "$name"', success: true);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  void _openCreateTextDialog() {
    final nameCtrl = TextEditingController(text: 'Text Overlay');
    final txtCtrl = TextEditingController(text: 'LIVE NOW');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Text Source', style: TextStyle(fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Source Name')),
            const SizedBox(height: 8),
            TextField(controller: txtCtrl, decoration: const InputDecoration(labelText: 'Text')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              await _safeCall('CreateInput', {
                'sceneName': _editScene,
                'inputName': nameCtrl.text.trim(),
                'inputKind': _pickTextKind(),
                'inputSettings': {'text': txtCtrl.text},
                'sceneItemEnabled': true,
              });
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  void _openCreateBrowserDialog() {
    final nameCtrl = TextEditingController(text: 'Web Overlay');
    final urlCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Browser Source', style: TextStyle(fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Source Name')),
            const SizedBox(height: 8),
            TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'URL', hintText: 'https://...')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (urlCtrl.text.trim().isEmpty) return;
              await _safeCall('CreateInput', {
                'sceneName': _editScene,
                'inputName': nameCtrl.text.trim(),
                'inputKind': 'browser_source',
                'inputSettings': {'url': urlCtrl.text.trim(), 'width': 1920, 'height': 1080},
                'sceneItemEnabled': true,
              });
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  void _openCreateColorDialog() {
    final nameCtrl = TextEditingController(text: 'Color Backdrop');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Color Source', style: TextStyle(fontSize: 15)),
        content: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Source Name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              await _safeCall('CreateInput', {
                'sceneName': _editScene,
                'inputName': nameCtrl.text.trim(),
                'inputKind': _pickColorKind(),
                'inputSettings': {'color': 0xFFB8662E, 'width': 1920, 'height': 1080},
                'sceneItemEnabled': true,
              });
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  void _openCreatePathDialog() {
    final nameCtrl = TextEditingController(text: 'Media Source');
    final pathCtrl = TextEditingController();
    var isImage = true;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Add PC Path / URL', style: TextStyle(fontSize: 15)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  ChoiceChip(label: const Text('Image'), selected: isImage, onSelected: (_) => setS(() => isImage = true)),
                  const SizedBox(width: 8),
                  ChoiceChip(label: const Text('Video/URL'), selected: !isImage, onSelected: (_) => setS(() => isImage = false)),
                ],
              ),
              const SizedBox(height: 8),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Source Name')),
              const SizedBox(height: 8),
              TextField(controller: pathCtrl, decoration: const InputDecoration(labelText: 'PC Path or URL')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final v = pathCtrl.text.trim();
                if (v.isEmpty) return;
                final isUrl = RegExp(r'^https?:|^rtsp:|^rtmp:', caseSensitive: false).hasMatch(v);
                await _safeCall('CreateInput', {
                  'sceneName': _editScene,
                  'inputName': nameCtrl.text.trim(),
                  'inputKind': isImage ? 'image_source' : 'ffmpeg_source',
                  'inputSettings': isImage
                      ? {'file': v}
                      : isUrl
                          ? {'input': v, 'is_local_file': false, 'looping': true}
                          : {'local_file': v, 'is_local_file': true, 'looping': true},
                  'sceneItemEnabled': true,
                });
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSourceInspectorSheet(ObsSceneItem item) async {
    if (_client == null) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SourceEditorSheet(
        client: _client!,
        sceneName: _editScene,
        item: item,
        itemCount: _sceneItems.length,
        allScenes: _scenes,
        onNotify: _snack,
        onChanged: () {
          _refreshSceneItems();
          _refreshAudioInputs();
          _refreshMediaControls();
        },
      ),
    );
  }

  Future<void> _openAudioPropsSheet(String inputName) async {
    final monRes = await _safeCall('GetInputAudioMonitorType', {'inputName': inputName});
    final syncRes = await _safeCall('GetInputAudioSyncOffset', {'inputName': inputName});
    final balRes = await _safeCall('GetInputAudioBalance', {'inputName': inputName});
    final trkRes = await _safeCall('GetInputAudioTracks', {'inputName': inputName});
    if (!mounted) return;

    var mon = monRes?['monitorType']?.toString() ?? 'OBS_MONITORING_TYPE_NONE';
    final syncCtrl = TextEditingController(text: '${syncRes?['inputAudioSyncOffset'] ?? 0}');
    var bal = (balRes?['inputAudioBalance'] as num?)?.toDouble() ?? 0.5;
    final tracks = Map<String, dynamic>.from((trkRes?['inputAudioTracks'] as Map?) ?? {'1': true});

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Audio: $inputName', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: mon,
                decoration: const InputDecoration(labelText: 'Monitoring'),
                dropdownColor: ObsColors.bgDockHeader,
                items: const [
                  DropdownMenuItem(value: 'OBS_MONITORING_TYPE_NONE', child: Text('Monitor Off')),
                  DropdownMenuItem(value: 'OBS_MONITORING_TYPE_MONITOR_ONLY', child: Text('Monitor Only')),
                  DropdownMenuItem(value: 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT', child: Text('Monitor & Output')),
                ],
                onChanged: (v) => setS(() => mon = v ?? mon),
              ),
              const SizedBox(height: 8),
              TextField(controller: syncCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sync Offset (ms)')),
              const SizedBox(height: 8),
              Text('Balance (L ↔ R): ${(bal * 100).round()}%', style: const TextStyle(fontSize: 12, color: ObsColors.textSecondary)),
              Slider(value: bal.clamp(0, 1), onChanged: (v) => setS(() => bal = v)),
              Wrap(
                spacing: 6,
                children: List.generate(6, (i) {
                  final k = '${i + 1}';
                  final on = tracks[k] == true;
                  return FilterChip(
                    label: Text('Track $k', style: const TextStyle(fontSize: 11.5)),
                    selected: on,
                    onSelected: (v) => setS(() => tracks[k] = v),
                  );
                }),
              ),
              const SizedBox(height: 10),
              _ctrlBtn(
                label: 'Save Audio Properties',
                activeColor: ObsColors.accent,
                onTap: () async {
                  await Future.wait([
                    _safeCall('SetInputAudioMonitorType', {'inputName': inputName, 'monitorType': mon}),
                    _safeCall('SetInputAudioSyncOffset', {'inputName': inputName, 'inputAudioSyncOffset': int.tryParse(syncCtrl.text) ?? 0}),
                    _safeCall('SetInputAudioBalance', {'inputName': inputName, 'inputAudioBalance': bal}),
                    _safeCall('SetInputAudioTracks', {'inputName': inputName, 'inputAudioTracks': tracks}),
                  ]);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _snack('Audio properties saved', success: true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSettingsSheet() {
    final helperCtrl = TextEditingController(text: _helperUrl);
    _refreshWifiStatus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('App & Wi-Fi Performance Settings', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ObsColors.bgInput,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: ObsColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Wi-Fi Status: ${_wifiStatus.signalLabel}${_wifiStatus.boundToWifi ? " (Bound)" : ""}',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: ObsColors.previewGreen),
                    ),
                    Text(
                      'Phone Media Server: ${_mediaServer.isRunning ? _mediaServer.baseUrl : "Stopped"}',
                      style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ObsColors.demoBlue),
                    ),
                  ],
                ),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Strict Wi-Fi LAN Only (zero internet)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                subtitle: const Text('Routes all traffic over Wi-Fi radio even without internet', style: TextStyle(fontSize: 10.5, color: ObsColors.textSecondary)),
                value: _wifiOnly,
                onChanged: (v) async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('d_obs_controller_wifi_only', v);
                  setState(() => _wifiOnly = v);
                  setS(() {});
                  if (v) await _wifi.bindToWifiOnly();
                },
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<int>(
                initialValue: _previewIntervalMs,
                decoration: const InputDecoration(labelText: 'Live Preview Refresh Rate (lower = zero lag)'),
                dropdownColor: ObsColors.bgDockHeader,
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Off — Turbo Remote (0% OBS overhead)')),
                  DropdownMenuItem(value: 2000, child: Text('0.5 FPS — Ultra Light')),
                  DropdownMenuItem(value: 1000, child: Text('1 FPS — Recommended')),
                  DropdownMenuItem(value: 500, child: Text('2 FPS — Fast Wi-Fi')),
                  DropdownMenuItem(value: 250, child: Text('4 FPS — High Bandwidth')),
                ],
                onChanged: (v) async {
                  if (v != null) {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setInt('d_obs_controller_preview_ms', v);
                    setState(() => _previewIntervalMs = v);
                    setS(() {});
                    _startLoops();
                  }
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: [320, 420, 560].contains(_previewWidth) ? _previewWidth : 420,
                decoration: const InputDecoration(labelText: 'Preview Resolution (WebP / auto-JPG fallback)'),
                dropdownColor: ObsColors.bgDockHeader,
                items: const [
                  DropdownMenuItem(value: 320, child: Text('320px — Ultra Light (Zero Drop)')),
                  DropdownMenuItem(value: 420, child: Text('420px — Balanced (Recommended)')),
                  DropdownMenuItem(value: 560, child: Text('560px — Sharp (Strong Wi-Fi)')),
                ],
                onChanged: (v) async {
                  if (v != null) {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setInt('d_obs_controller_preview_w', v);
                    setState(() => _previewWidth = v);
                    setS(() {});
                  }
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: helperCtrl,
                decoration: const InputDecoration(
                  labelText: 'Optional PC Helper URL (for saving to PC disk)',
                  hintText: 'http://192.168.1.50:8081',
                ),
              ),
              const SizedBox(height: 10),
              _ctrlBtn(
                label: 'Save Settings',
                activeColor: ObsColors.accent,
                onTap: () async {
                  final prefs = await SharedPreferences.getInstance();
                  _helperUrl = helperCtrl.text.trim();
                  await prefs.setString('d_obs_controller_helper_url', _helperUrl);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _snack('Settings saved', success: true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
