import 'dart:async';
import 'dart:math';

import 'obs_client.dart';
import 'obs_models.dart';

/// Full-fidelity Demo Studio simulator implementing ObsClientBase.
/// Supports full desktop OBS Studio v5 operations (scenes, sources, settings,
/// transform, crop, bounds, blend mode, filters, video/stream settings, stats,
/// profiles, collections, hotkeys, and projectors) for offline testing.
class DemoObsClient implements ObsClientBase {
  final _eventCtrl = StreamController<ObsEvent>.broadcast();
  final _rng = Random();
  Timer? _tickTimer;
  Timer? _meterTimer;
  bool _connected = false;
  int _nextItemId = 100;

  bool studioMode = false;
  String currentProgramScene = 'Main Camera';
  String currentPreviewScene = 'Gameplay';
  String currentTransition = 'Fade';
  int transitionDuration = 300;
  final List<String> transitions = ['Cut', 'Fade', 'Swipe', 'Slide', 'Stinger'];
  final Map<String, Map<String, dynamic>> sceneTransitionOverrides = {};
  final Map<String, List<Map<String, dynamic>>> sceneFilters = {};

  String currentProfile = '1080p60 Broadcast';
  final List<String> profiles = ['1080p60 Broadcast', '720p30 Mobile', 'Local 4K Record'];
  String currentCollection = 'Studio Default';
  final List<String> collections = ['Studio Default', 'Podcast Multi-Cam', 'Event Keynote'];

  Map<String, dynamic> videoSettings = {
    'baseWidth': 1920,
    'baseHeight': 1080,
    'outputWidth': 1920,
    'outputHeight': 1080,
    'fpsNumerator': 60,
    'fpsDenominator': 1,
  };

  Map<String, dynamic> streamServiceSettings = {
    'streamServiceType': 'rtmp_custom',
    'streamServiceSettings': {
      'server': 'rtmp://live.twitch.tv/app',
      'key': 'live_demo_stream_key',
    },
  };

  String recordDirectory = '/Videos/OBS';

  bool streaming = false;
  int streamDuration = 0;
  int streamBytes = 0;
  bool recording = false;
  bool recordPaused = false;
  int recordDuration = 0;
  int recordBytes = 0;
  bool virtualCam = false;
  bool replayBuffer = true;

  final List<String> scenes = [
    'Starting Soon',
    'Main Camera',
    'Gameplay',
    'Screen Share + Cam',
    'Intermission',
    'Ending',
  ];

  final Map<String, Map<String, dynamic>> inputs = {};
  final Map<String, List<Map<String, dynamic>>> sceneItems = {};

  DemoObsClient() {
    _seedData();
  }

  void _seedData() {
    inputs.addAll({
      'Studio Mic (Shure)': {
        'inputKind': 'pulse_input_capture',
        'volumeDb': 0.0,
        'muted': false,
        'syncOffset': -12,
        'balance': 0.5,
        'monitorType': 'OBS_MONITORING_TYPE_MONITOR_ONLY',
        'tracks': {'1': true, '2': false, '3': true, '4': false, '5': false, '6': false},
        'settings': {'device_id': 'usb_shure_sm7b'},
        'filters': [
          {'filterName': 'Noise Suppression', 'filterKind': 'noise_suppress_filter_v2', 'filterEnabled': true, 'filterSettings': {'method': 'rnnoise'}},
          {'filterName': 'Vocal Compressor', 'filterKind': 'compressor_filter', 'filterEnabled': true, 'filterSettings': {'ratio': 3.5, 'threshold': -16}},
          {'filterName': 'Expander / Gate', 'filterKind': 'noise_gate_filter', 'filterEnabled': true, 'filterSettings': {'close_threshold': -38, 'open_threshold': -32}},
        ],
      },
      'Desktop Audio': {
        'inputKind': 'pulse_output_capture',
        'volumeDb': -3.5,
        'muted': false,
        'syncOffset': 0,
        'balance': 0.5,
        'monitorType': 'OBS_MONITORING_TYPE_NONE',
        'tracks': {'1': true, '2': true, '3': false, '4': false, '5': false, '6': false},
        'settings': {'device_id': 'default'},
        'filters': [
          {'filterName': 'Limiter', 'filterKind': 'limiter_filter', 'filterEnabled': true, 'filterSettings': {'threshold': -2.0}},
        ],
      },
      'Guest Audio': {
        'inputKind': 'wasapi_process_output_capture',
        'volumeDb': -6.0,
        'muted': true,
        'syncOffset': 0,
        'balance': 0.5,
        'monitorType': 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT',
        'tracks': {'1': true, '2': false, '3': false, '4': true, '5': false, '6': false},
        'settings': <String, dynamic>{},
        'filters': <Map<String, dynamic>>[],
      },
      'Intro Loop.mp4': {
        'inputKind': 'ffmpeg_source',
        'volumeDb': -10.0,
        'muted': false,
        'syncOffset': 0,
        'balance': 0.5,
        'monitorType': 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT',
        'tracks': {'1': true, '2': true, '3': false, '4': false, '5': false, '6': false},
        'settings': {'local_file': '/media/intro-loop.mp4', 'is_local_file': true, 'looping': true, 'restart_on_activate': true, 'speed_percent': 100},
        'filters': <Map<String, dynamic>>[],
        'media': {'state': 'OBS_MEDIA_STATE_PLAYING', 'cursor': 14200, 'duration': 45000},
      },
      'Sponsor Reel.mp4': {
        'inputKind': 'ffmpeg_source',
        'volumeDb': -8.0,
        'muted': false,
        'syncOffset': 0,
        'balance': 0.5,
        'monitorType': 'OBS_MONITORING_TYPE_NONE',
        'tracks': {'1': true, '2': false, '3': false, '4': false, '5': false, '6': false},
        'settings': {'local_file': '/media/sponsor-reel.mp4', 'is_local_file': true, 'looping': false, 'restart_on_activate': true, 'speed_percent': 100},
        'filters': <Map<String, dynamic>>[],
        'media': {'state': 'OBS_MEDIA_STATE_PAUSED', 'cursor': 8500, 'duration': 30000},
      },
      'Studio Camera': {
        'inputKind': 'v4l2_input',
        'volumeDb': 0.0,
        'muted': true,
        'settings': {'device_id': '/dev/video0', 'resolution': '1920x1080'},
        'filters': [
          {'filterName': 'Color Correction', 'filterKind': 'color_filter_v2', 'filterEnabled': true, 'filterSettings': {'brightness': 0.02, 'contrast': 0.08, 'saturation': 0.05}},
          {'filterName': 'Sharpen', 'filterKind': 'sharpness_filter_v2', 'filterEnabled': false, 'filterSettings': {'sharpness': 0.12}},
        ],
      },
      'Game Capture': {
        'inputKind': 'game_capture',
        'volumeDb': -4.0,
        'muted': false,
        'syncOffset': 0,
        'balance': 0.5,
        'monitorType': 'OBS_MONITORING_TYPE_NONE',
        'tracks': {'1': true, '2': true, '3': false, '4': false, '5': false, '6': false},
        'settings': {'capture_mode': 'any_fullscreen'},
        'filters': <Map<String, dynamic>>[],
      },
      'Lower Third Overlay': {
        'inputKind': 'browser_source',
        'volumeDb': 0.0,
        'muted': true,
        'settings': {'url': 'http://192.168.1.50:8080/overlays/lower-third', 'width': 1920, 'height': 1080, 'fps': 30, 'css': ''},
        'filters': <Map<String, dynamic>>[],
      },
      'Title Text': {
        'inputKind': 'text_ft2_source_v2',
        'volumeDb': 0.0,
        'muted': true,
        'settings': {'text': 'LIVE STUDIO SESSION', 'color1': 0xFFFFFFFF, 'outline': true, 'drop_shadow': true, 'font': {'face': 'Sans', 'size': 64}},
        'filters': <Map<String, dynamic>>[],
      },
    });

    sceneItems.addAll({
      'Starting Soon': [
        _item('Intro Loop.mp4', 'ffmpeg_source', true, false),
        _item('Title Text', 'text_ft2_source_v2', true, false),
      ],
      'Main Camera': [
        _item('Studio Camera', 'v4l2_input', true, true),
        _item('Lower Third Overlay', 'browser_source', true, false),
        _item('Studio Mic (Shure)', 'pulse_input_capture', true, false),
        _item('Desktop Audio', 'pulse_output_capture', true, false),
      ],
      'Gameplay': [
        _item('Game Capture', 'game_capture', true, true),
        _item('Studio Camera', 'v4l2_input', true, false),
        _item('Sponsor Reel.mp4', 'ffmpeg_source', false, false),
      ],
      'Screen Share + Cam': [
        _item('Lower Third Overlay', 'browser_source', true, false),
        _item('Studio Camera', 'v4l2_input', true, false),
        _item('Desktop Audio', 'pulse_output_capture', true, false),
        _item('Studio Mic (Shure)', 'pulse_input_capture', true, false),
      ],
      'Intermission': [
        _item('Sponsor Reel.mp4', 'ffmpeg_source', true, false),
        _item('Title Text', 'text_ft2_source_v2', true, false),
      ],
      'Ending': [
        _item('Intro Loop.mp4', 'ffmpeg_source', true, false),
        _item('Title Text', 'text_ft2_source_v2', true, false),
      ],
    });
  }

  Map<String, dynamic> _item(String name, String kind, bool enabled, bool locked, {Map<String, dynamic>? transform, String blendMode = 'OBS_BLEND_NORMAL'}) => {
        'sceneItemId': _nextItemId++,
        'sourceName': name,
        'inputKind': kind,
        'sceneItemEnabled': enabled,
        'sceneItemLocked': locked,
        'sceneItemBlendMode': blendMode,
        'sceneItemTransform': transform ?? {
          'positionX': 0.0,
          'positionY': 0.0,
          'scaleX': 1.0,
          'scaleY': 1.0,
          'rotation': 0.0,
          'cropTop': 0,
          'cropBottom': 0,
          'cropLeft': 0,
          'cropRight': 0,
          'alignment': 5,
          'boundsType': 'OBS_BOUNDS_NONE',
          'boundsWidth': 1920.0,
          'boundsHeight': 1080.0,
          'sourceWidth': 1920.0,
          'sourceHeight': 1080.0,
        },
      };

  List<Map<String, dynamic>> _filtersFor(String sourceName) {
    if (inputs.containsKey(sourceName)) {
      return inputs[sourceName]!['filters'] as List<Map<String, dynamic>>;
    }
    return sceneFilters.putIfAbsent(sourceName, () => []);
  }

  @override
  bool get isDemo => true;

  @override
  bool get isConnected => _connected;

  @override
  ObsServerInfo? get serverInfo => const ObsServerInfo(
        host: 'demo.local',
        port: 4455,
        obsStudioVersion: '31.0.2 (Demo)',
        obsWebSocketVersion: '5.5.3',
        isDemo: true,
      );

  @override
  Stream<ObsEvent> get events => _eventCtrl.stream;

  Future<void> connect() async {
    _connected = true;
    _tickTimer?.cancel();
    _meterTimer?.cancel();

    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (streaming) {
        streamDuration += 1000;
        streamBytes += 740000 + _rng.nextInt(90000);
      }
      if (recording && !recordPaused) {
        recordDuration += 1000;
        recordBytes += 1800000 + _rng.nextInt(180000);
      }
      for (final inp in inputs.values) {
        final m = inp['media'] as Map<String, dynamic>?;
        if (m != null && m['state'] == 'OBS_MEDIA_STATE_PLAYING') {
          var next = (m['cursor'] as int) + 1000;
          final dur = m['duration'] as int;
          if (next >= dur) next = 0;
          m['cursor'] = next;
        }
      }
    });

    _meterTimer = Timer.periodic(const Duration(milliseconds: 110), (_) {
      final t = DateTime.now().millisecondsSinceEpoch;
      final list = <Map<String, dynamic>>[];
      for (final entry in inputs.entries) {
        final k = entry.value['inputKind']?.toString() ?? '';
        if (k == 'v4l2_input' || k == 'text_ft2_source_v2' || k == 'image_source' || k == 'color_source_v3') {
          continue;
        }
        final muted = entry.value['muted'] == true;
        final media = entry.value['media'] as Map<String, dynamic>?;
        final playing = media == null || media['state'] == 'OBS_MEDIA_STATE_PLAYING';
        double base = 0;
        if (!muted && playing) {
          if (entry.key.contains('Mic')) {
            base = 0.14 + max(0, sin(t / 290) * 0.65);
          } else if (entry.key.contains('Desktop')) {
            base = 0.18 + sin(t / 240).abs() * 0.42;
          } else if (entry.key.contains('Intro') || entry.key.contains('Sponsor')) {
            base = 0.25 + cos(t / 210).abs() * 0.34;
          } else {
            base = _rng.nextDouble() > 0.8 ? 0.28 : 0.04;
          }
        }
        final db = (entry.value['volumeDb'] as num?)?.toDouble() ?? 0;
        final gain = db <= -60 ? 0.0 : pow(10, db / 20).toDouble();
        final peak = (base * gain * (0.9 + _rng.nextDouble() * 0.15)).clamp(0.0, 1.0);
        list.add({
          'inputName': entry.key,
          'inputLevelsMul': [
            [peak * 0.7, peak, base],
          ],
        });
      }
      _eventCtrl.add(ObsEvent('InputVolumeMeters', {'inputs': list}));
    });
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    _tickTimer?.cancel();
    _meterTimer?.cancel();
  }

  @override
  Future<Map<String, dynamic>> call(
    String requestType, [
    Map<String, dynamic>? d,
  ]) async {
    final data = d ?? const <String, dynamic>{};
    switch (requestType) {
      case 'GetVersion':
        return {
          'obsVersion': '31.0.2 (Demo)',
          'obsWebSocketVersion': '5.5.3',
          'platformDescription': 'Demo Studio Simulator',
        };
      case 'GetInputKindList':
        return {
          'inputKinds': [
            'image_source',
            'ffmpeg_source',
            'browser_source',
            'color_source_v3',
            'text_ft2_source_v2',
            'v4l2_input',
            'game_capture',
            'display_capture',
            'window_capture',
          ],
        };
      case 'GetStats':
        return {
          'cpuUsage': 12.8 + _rng.nextDouble() * 4.2,
          'memoryUsage': 642.4,
          'availableDiskSpace': 184320.5,
          'activeFps': (videoSettings['fpsNumerator'] as num?)?.toDouble() ?? 60.0,
          'averageFrameRenderTime': 2.1 + _rng.nextDouble() * 0.4,
          'renderSkippedFrames': 0,
          'renderTotalFrames': 28400,
          'outputSkippedFrames': 0,
          'outputTotalFrames': streaming ? (streamDuration ~/ 16) : 0,
        };
      case 'GetVideoSettings':
        return Map<String, dynamic>.from(videoSettings);
      case 'SetVideoSettings':
        videoSettings.addAll(data);
        return {};
      case 'GetStreamServiceSettings':
        return Map<String, dynamic>.from(streamServiceSettings);
      case 'SetStreamServiceSettings':
        streamServiceSettings = Map<String, dynamic>.from(data);
        return {};
      case 'GetRecordDirectory':
        return {'recordDirectory': recordDirectory};
      case 'SetRecordDirectory':
        recordDirectory = data['recordDirectory']?.toString() ?? recordDirectory;
        return {};
      case 'GetStudioModeEnabled':
        return {'studioModeEnabled': studioMode};
      case 'SetStudioModeEnabled':
        studioMode = data['studioModeEnabled'] == true;
        _eventCtrl.add(ObsEvent('StudioModeStateChanged', {'studioModeEnabled': studioMode}));
        return {};
      case 'GetSceneList':
        return {
          'currentProgramSceneName': currentProgramScene,
          'currentPreviewSceneName': currentPreviewScene,
          'scenes': scenes.reversed.map((s) => {'sceneName': s}).toList(),
        };
      case 'SetCurrentProgramScene':
        final name = data['sceneName']?.toString() ?? '';
        if (scenes.contains(name)) {
          currentProgramScene = name;
          _eventCtrl.add(ObsEvent('CurrentProgramSceneChanged', {'sceneName': name}));
        }
        return {};
      case 'SetCurrentPreviewScene':
        final name = data['sceneName']?.toString() ?? '';
        if (scenes.contains(name)) {
          currentPreviewScene = name;
          _eventCtrl.add(ObsEvent('CurrentPreviewSceneChanged', {'sceneName': name}));
        }
        return {};
      case 'TriggerStudioModeTransition':
        final prev = currentProgramScene;
        currentProgramScene = currentPreviewScene;
        currentPreviewScene = prev;
        _eventCtrl.add(ObsEvent('CurrentProgramSceneChanged', {'sceneName': currentProgramScene}));
        _eventCtrl.add(ObsEvent('CurrentPreviewSceneChanged', {'sceneName': currentPreviewScene}));
        return {};
      case 'SetTBarPosition':
        final pos = (data['position'] as num?)?.toDouble() ?? 0.0;
        final release = data['release'] == true;
        if (pos >= 0.98 && release) {
          return call('TriggerStudioModeTransition');
        }
        return {};
      case 'CreateScene':
        final name = data['sceneName']?.toString() ?? '';
        if (name.isNotEmpty && !scenes.contains(name)) {
          scenes.add(name);
          sceneItems[name] = [];
          _eventCtrl.add(ObsEvent('SceneCreated', {'sceneName': name}));
        }
        return {};
      case 'RemoveScene':
        final name = data['sceneName']?.toString() ?? '';
        if (scenes.length > 1) {
          scenes.remove(name);
          sceneItems.remove(name);
          sceneTransitionOverrides.remove(name);
          sceneFilters.remove(name);
          if (currentProgramScene == name) currentProgramScene = scenes.first;
          _eventCtrl.add(ObsEvent('SceneRemoved', {'sceneName': name}));
        }
        return {};
      case 'SetSceneName':
        final oldName = data['sceneName']?.toString() ?? '';
        final newName = data['newSceneName']?.toString() ?? '';
        final idx = scenes.indexOf(oldName);
        if (idx >= 0 && newName.isNotEmpty && !scenes.contains(newName)) {
          scenes[idx] = newName;
          sceneItems[newName] = sceneItems.remove(oldName) ?? [];
          if (sceneTransitionOverrides.containsKey(oldName)) {
            sceneTransitionOverrides[newName] = sceneTransitionOverrides.remove(oldName)!;
          }
          if (sceneFilters.containsKey(oldName)) {
            sceneFilters[newName] = sceneFilters.remove(oldName)!;
          }
          if (currentProgramScene == oldName) currentProgramScene = newName;
          if (currentPreviewScene == oldName) currentPreviewScene = newName;
          _eventCtrl.add(ObsEvent('SceneNameChanged', data));
        }
        return {};
      case 'GetSceneSceneTransitionOverride':
        final ov = sceneTransitionOverrides[data['sceneName']];
        return {
          'transitionName': ov?['transitionName'] ?? '',
          'transitionDuration': ov?['transitionDuration'],
        };
      case 'SetSceneSceneTransitionOverride':
        final sName = data['sceneName']?.toString() ?? '';
        if ((data['transitionName']?.toString() ?? '').isEmpty) {
          sceneTransitionOverrides.remove(sName);
        } else {
          sceneTransitionOverrides[sName] = {
            'transitionName': data['transitionName'],
            'transitionDuration': data['transitionDuration'] ?? 300,
          };
        }
        return {};
      case 'GetSceneTransitionList':
        return {
          'currentSceneTransitionName': currentTransition,
          'currentSceneTransitionDuration': transitionDuration,
          'transitions': transitions.map((t) => {'transitionName': t}).toList(),
        };
      case 'SetCurrentSceneTransition':
        currentTransition = data['transitionName']?.toString() ?? currentTransition;
        _eventCtrl.add(ObsEvent('CurrentSceneTransitionChanged', {'transitionName': currentTransition}));
        return {};
      case 'SetCurrentSceneTransitionDuration':
        transitionDuration = (data['transitionDuration'] as num?)?.toInt() ?? 300;
        return {};
      case 'GetSceneItemList':
        return {'sceneItems': List<Map<String, dynamic>>.from(sceneItems[data['sceneName']] ?? [])};
      case 'SetSceneItemEnabled':
        final list = sceneItems[data['sceneName']] ?? [];
        for (final it in list) {
          if (it['sceneItemId'] == data['sceneItemId']) {
            it['sceneItemEnabled'] = data['sceneItemEnabled'] == true;
            _eventCtrl.add(ObsEvent('SceneItemEnableStateChanged', data));
          }
        }
        return {};
      case 'SetSceneItemLocked':
        final list = sceneItems[data['sceneName']] ?? [];
        for (final it in list) {
          if (it['sceneItemId'] == data['sceneItemId']) {
            it['sceneItemLocked'] = data['sceneItemLocked'] == true;
            _eventCtrl.add(ObsEvent('SceneItemLockStateChanged', data));
          }
        }
        return {};
      case 'SetSceneItemIndex':
        final list = sceneItems[data['sceneName']] ?? [];
        final from = list.indexWhere((i) => i['sceneItemId'] == data['sceneItemId']);
        if (from >= 0) {
          final moved = list.removeAt(from);
          final to = ((data['sceneItemIndex'] as num?)?.toInt() ?? 0).clamp(0, list.length);
          list.insert(to, moved);
          _eventCtrl.add(ObsEvent('SceneItemListReindexed', {'sceneName': data['sceneName']}));
        }
        return {};
      case 'RemoveSceneItem':
        final list = sceneItems[data['sceneName']] ?? [];
        list.removeWhere((i) => i['sceneItemId'] == data['sceneItemId']);
        _eventCtrl.add(ObsEvent('SceneItemRemoved', data));
        return {};
      case 'DuplicateSceneItem':
        final srcScene = data['sceneName']?.toString() ?? '';
        final destScene = data['destinationSceneName']?.toString() ?? srcScene;
        final list = sceneItems[srcScene] ?? [];
        final orig = list.where((i) => i['sceneItemId'] == data['sceneItemId']).firstOrNull;
        if (orig != null) {
          final copy = _item(
            orig['sourceName'].toString(),
            orig['inputKind'].toString(),
            orig['sceneItemEnabled'] != false,
            false,
            transform: Map<String, dynamic>.from((orig['sceneItemTransform'] as Map?) ?? {}),
            blendMode: orig['sceneItemBlendMode']?.toString() ?? 'OBS_BLEND_NORMAL',
          );
          sceneItems.putIfAbsent(destScene, () => []).add(copy);
          _eventCtrl.add(ObsEvent('SceneItemCreated', {'sceneName': destScene}));
          return {'sceneItemId': copy['sceneItemId']};
        }
        return {};
      case 'GetSceneItemTransform':
        final list = sceneItems[data['sceneName']] ?? [];
        final it = list.where((i) => i['sceneItemId'] == data['sceneItemId']).firstOrNull;
        return {'sceneItemTransform': Map<String, dynamic>.from((it?['sceneItemTransform'] as Map?) ?? {})};
      case 'SetSceneItemTransform':
        final list = sceneItems[data['sceneName']] ?? [];
        final it = list.where((i) => i['sceneItemId'] == data['sceneItemId']).firstOrNull;
        if (it != null && data['sceneItemTransform'] is Map) {
          final cur = (it['sceneItemTransform'] as Map).cast<String, dynamic>();
          cur.addAll((data['sceneItemTransform'] as Map).cast<String, dynamic>());
        }
        return {};
      case 'GetSceneItemBlendMode':
        final list = sceneItems[data['sceneName']] ?? [];
        final it = list.where((i) => i['sceneItemId'] == data['sceneItemId']).firstOrNull;
        return {'sceneItemBlendMode': it?['sceneItemBlendMode'] ?? 'OBS_BLEND_NORMAL'};
      case 'SetSceneItemBlendMode':
        final list = sceneItems[data['sceneName']] ?? [];
        final it = list.where((i) => i['sceneItemId'] == data['sceneItemId']).firstOrNull;
        if (it != null) it['sceneItemBlendMode'] = data['sceneItemBlendMode'] ?? 'OBS_BLEND_NORMAL';
        return {};
      case 'CreateInput':
        final sceneName = data['sceneName']?.toString() ?? currentProgramScene;
        final inputName = data['inputName']?.toString() ?? 'Source';
        final inputKind = data['inputKind']?.toString() ?? 'image_source';
        inputs[inputName] = {
          'inputKind': inputKind,
          'volumeDb': 0.0,
          'muted': false,
          'syncOffset': 0,
          'balance': 0.5,
          'monitorType': 'OBS_MONITORING_TYPE_NONE',
          'tracks': {'1': true, '2': false, '3': false, '4': false, '5': false, '6': false},
          'settings': Map<String, dynamic>.from((data['inputSettings'] as Map?) ?? {}),
          'filters': <Map<String, dynamic>>[],
          if (inputKind == 'ffmpeg_source')
            'media': {'state': 'OBS_MEDIA_STATE_PLAYING', 'cursor': 0, 'duration': 45000},
        };
        sceneItems.putIfAbsent(sceneName, () => []).add(_item(inputName, inputKind, true, false));
        _eventCtrl.add(ObsEvent('SceneItemCreated', {'sceneName': sceneName, 'sourceName': inputName}));
        return {};
      case 'GetInputList':
        return {
          'inputs': inputs.entries
              .map((e) => {'inputName': e.key, 'inputKind': e.value['inputKind']})
              .toList(),
        };
      case 'GetInputSettings':
        final inp = inputs[data['inputName']];
        return {
          'inputKind': inp?['inputKind'] ?? '',
          'inputSettings': Map<String, dynamic>.from((inp?['settings'] as Map?) ?? {}),
        };
      case 'SetInputSettings':
        final inp = inputs[data['inputName']];
        if (inp != null && data['inputSettings'] is Map) {
          final incoming = (data['inputSettings'] as Map).cast<String, dynamic>();
          if (data['overlay'] == true) {
            final cur = (inp['settings'] as Map?)?.cast<String, dynamic>() ?? {};
            cur.addAll(incoming);
            inp['settings'] = cur;
          } else {
            inp['settings'] = Map<String, dynamic>.from(incoming);
          }
        }
        return {};
      case 'SetInputName':
        final oldName = data['inputName']?.toString() ?? '';
        final newName = data['newInputName']?.toString() ?? '';
        if (oldName.isNotEmpty && newName.isNotEmpty && inputs.containsKey(oldName) && !inputs.containsKey(newName)) {
          inputs[newName] = inputs.remove(oldName)!;
          for (final list in sceneItems.values) {
            for (final it in list) {
              if (it['sourceName'] == oldName) it['sourceName'] = newName;
            }
          }
          _eventCtrl.add(ObsEvent('InputNameChanged', {'oldInputName': oldName, 'inputName': newName}));
          _eventCtrl.add(const ObsEvent('SceneItemListReindexed', {}));
        }
        return {};
      case 'GetInputVolume':
        return {'inputVolumeDb': (inputs[data['inputName']]?['volumeDb'] as num?)?.toDouble() ?? 0.0};
      case 'SetInputVolume':
        final inp = inputs[data['inputName']];
        if (inp != null) {
          final db = (data['inputVolumeDb'] as num?)?.toDouble() ?? 0.0;
          inp['volumeDb'] = db;
          _eventCtrl.add(ObsEvent('InputVolumeChanged', {'inputName': data['inputName'], 'inputVolumeDb': db}));
        }
        return {};
      case 'GetInputMute':
        return {'inputMuted': inputs[data['inputName']]?['muted'] == true};
      case 'SetInputMute':
        final inp = inputs[data['inputName']];
        if (inp != null) {
          inp['muted'] = data['inputMuted'] == true;
          _eventCtrl.add(ObsEvent('InputMuteStateChanged', {'inputName': data['inputName'], 'inputMuted': inp['muted']}));
        }
        return {};
      case 'ToggleInputMute':
        final inp = inputs[data['inputName']];
        if (inp != null) {
          final next = !(inp['muted'] == true);
          inp['muted'] = next;
          _eventCtrl.add(ObsEvent('InputMuteStateChanged', {'inputName': data['inputName'], 'inputMuted': next}));
          return {'inputMuted': next};
        }
        return {'inputMuted': false};
      case 'GetInputAudioSyncOffset':
        return {'inputAudioSyncOffset': inputs[data['inputName']]?['syncOffset'] ?? 0};
      case 'SetInputAudioSyncOffset':
        inputs[data['inputName']]?['syncOffset'] = (data['inputAudioSyncOffset'] as num?)?.toInt() ?? 0;
        return {};
      case 'GetInputAudioBalance':
        return {'inputAudioBalance': (inputs[data['inputName']]?['balance'] as num?)?.toDouble() ?? 0.5};
      case 'SetInputAudioBalance':
        inputs[data['inputName']]?['balance'] = (data['inputAudioBalance'] as num?)?.toDouble() ?? 0.5;
        return {};
      case 'GetInputAudioMonitorType':
        return {'monitorType': inputs[data['inputName']]?['monitorType'] ?? 'OBS_MONITORING_TYPE_NONE'};
      case 'SetInputAudioMonitorType':
        inputs[data['inputName']]?['monitorType'] = data['monitorType']?.toString() ?? 'OBS_MONITORING_TYPE_NONE';
        return {};
      case 'GetInputAudioTracks':
        return {'inputAudioTracks': Map<String, dynamic>.from((inputs[data['inputName']]?['tracks'] as Map?) ?? {'1': true})};
      case 'SetInputAudioTracks':
        inputs[data['inputName']]?['tracks'] = data['inputAudioTracks'];
        return {};
      case 'GetSourceFilterList':
        return {'filters': List<Map<String, dynamic>>.from(_filtersFor(data['sourceName']?.toString() ?? ''))};
      case 'GetSourceFilter':
        final list = _filtersFor(data['sourceName']?.toString() ?? '');
        final f = list.where((x) => x['filterName'] == data['filterName']).firstOrNull;
        return Map<String, dynamic>.from(f ?? {});
      case 'SetSourceFilterEnabled':
        for (final f in _filtersFor(data['sourceName']?.toString() ?? '')) {
          if (f['filterName'] == data['filterName']) f['filterEnabled'] = data['filterEnabled'] == true;
        }
        return {};
      case 'SetSourceFilterSettings':
        for (final f in _filtersFor(data['sourceName']?.toString() ?? '')) {
          if (f['filterName'] == data['filterName']) {
            f['filterSettings'] = Map<String, dynamic>.from((data['filterSettings'] as Map?) ?? {});
          }
        }
        return {};
      case 'SetSourceFilterName':
        for (final f in _filtersFor(data['sourceName']?.toString() ?? '')) {
          if (f['filterName'] == data['filterName']) f['filterName'] = data['newFilterName'];
        }
        return {};
      case 'SetSourceFilterIndex':
        final list = _filtersFor(data['sourceName']?.toString() ?? '');
        final from = list.indexWhere((x) => x['filterName'] == data['filterName']);
        if (from >= 0) {
          final moved = list.removeAt(from);
          final to = ((data['filterIndex'] as num?)?.toInt() ?? 0).clamp(0, list.length);
          list.insert(to, moved);
        }
        return {};
      case 'CreateSourceFilter':
        _filtersFor(data['sourceName']?.toString() ?? '').add({
          'filterName': data['filterName'],
          'filterKind': data['filterKind'],
          'filterEnabled': true,
          'filterSettings': Map<String, dynamic>.from((data['filterSettings'] as Map?) ?? {}),
        });
        return {};
      case 'RemoveSourceFilter':
        _filtersFor(data['sourceName']?.toString() ?? '')
            .removeWhere((f) => f['filterName'] == data['filterName']);
        return {};
      case 'GetMediaInputStatus':
        final m = inputs[data['inputName']]?['media'] as Map<String, dynamic>?;
        return {
          'mediaState': m?['state'] ?? 'OBS_MEDIA_STATE_NONE',
          'mediaDuration': m?['duration'] ?? 0,
          'mediaCursor': m?['cursor'] ?? 0,
        };
      case 'TriggerMediaInputAction':
        final m = inputs[data['inputName']]?['media'] as Map<String, dynamic>?;
        final act = data['mediaAction']?.toString() ?? '';
        if (m != null) {
          if (act.endsWith('_PLAY')) m['state'] = 'OBS_MEDIA_STATE_PLAYING';
          if (act.endsWith('_PAUSE')) m['state'] = 'OBS_MEDIA_STATE_PAUSED';
          if (act.endsWith('_STOP')) {
            m['state'] = 'OBS_MEDIA_STATE_STOPPED';
            m['cursor'] = 0;
          }
          if (act.endsWith('_RESTART')) {
            m['state'] = 'OBS_MEDIA_STATE_PLAYING';
            m['cursor'] = 0;
          }
        }
        return {};
      case 'SetMediaInputCursor':
        final m = inputs[data['inputName']]?['media'] as Map<String, dynamic>?;
        if (m != null) m['cursor'] = (data['mediaCursor'] as num?)?.toInt() ?? 0;
        return {};
      case 'GetStreamStatus':
        return {
          'outputActive': streaming,
          'outputDuration': streamDuration,
          'outputBytes': streamBytes,
          'outputSkippedFrames': 0,
          'outputTotalFrames': streaming ? (streamDuration ~/ 16) : 0,
          'outputCongestion': 0.0,
          'outputReconnecting': false,
        };
      case 'ToggleStream':
        streaming = !streaming;
        if (!streaming) {
          streamDuration = 0;
          streamBytes = 0;
        }
        _eventCtrl.add(ObsEvent('StreamStateChanged', {'outputActive': streaming}));
        return {};
      case 'GetRecordStatus':
        return {
          'outputActive': recording,
          'outputPaused': recordPaused,
          'outputDuration': recordDuration,
          'outputBytes': recordBytes,
        };
      case 'ToggleRecord':
        recording = !recording;
        if (!recording) {
          recordPaused = false;
          recordDuration = 0;
          recordBytes = 0;
        }
        _eventCtrl.add(ObsEvent('RecordStateChanged', {'outputActive': recording}));
        return {};
      case 'ToggleRecordPause':
        if (recording) recordPaused = !recordPaused;
        return {};
      case 'SplitRecordFile':
      case 'CreateRecordChapter':
      case 'OpenSourceProjector':
      case 'OpenVideoMixProjector':
      case 'PressInputPropertiesButton':
      case 'SaveSourceScreenshot':
        return {};
      case 'GetVirtualCamStatus':
        return {'outputActive': virtualCam};
      case 'ToggleVirtualCam':
        virtualCam = !virtualCam;
        _eventCtrl.add(ObsEvent('VirtualcamStateChanged', {'outputActive': virtualCam}));
        return {};
      case 'GetReplayBufferStatus':
        return {'outputActive': replayBuffer};
      case 'ToggleReplayBuffer':
        replayBuffer = !replayBuffer;
        _eventCtrl.add(ObsEvent('ReplayBufferStateChanged', {'outputActive': replayBuffer}));
        return {};
      case 'SaveReplayBuffer':
        _eventCtrl.add(const ObsEvent('ReplayBufferSaved', {'savedReplayPath': '/Videos/Replay_Demo.mkv'}));
        return {};
      case 'GetProfileList':
        return {'currentProfileName': currentProfile, 'profiles': profiles};
      case 'CreateProfile':
        final pName = data['profileName']?.toString() ?? '';
        if (pName.isNotEmpty && !profiles.contains(pName)) {
          profiles.add(pName);
          currentProfile = pName;
        }
        return {};
      case 'SetCurrentProfile':
        currentProfile = data['profileName']?.toString() ?? currentProfile;
        return {};
      case 'GetSceneCollectionList':
        return {'currentSceneCollectionName': currentCollection, 'sceneCollections': collections};
      case 'CreateSceneCollection':
        final cName = data['sceneCollectionName']?.toString() ?? '';
        if (cName.isNotEmpty && !collections.contains(cName)) {
          collections.add(cName);
          currentCollection = cName;
        }
        return {};
      case 'SetCurrentSceneCollection':
        currentCollection = data['sceneCollectionName']?.toString() ?? currentCollection;
        return {};
      case 'GetHotkeyList':
        return {
          'hotkeys': [
            'OBSBasic.StartStreaming',
            'OBSBasic.StopStreaming',
            'OBSBasic.ForceStopStreaming',
            'OBSBasic.StartRecording',
            'OBSBasic.StopRecording',
            'OBSBasic.PauseRecording',
            'OBSBasic.UnpauseRecording',
            'OBSBasic.SplitFile',
            'OBSBasic.StartReplayBuffer',
            'OBSBasic.StopReplayBuffer',
            'OBSBasic.SaveReplay',
            'OBSBasic.StartVirtualCam',
            'OBSBasic.StopVirtualCam',
            'OBSBasic.Screenshot',
            'OBSBasic.SelectedSourceScreenshot',
            'OBSBasic.EnablePreview',
            'OBSBasic.DisablePreview',
            'OBSBasic.EnablePreviewProgram',
            'OBSBasic.DisablePreviewProgram',
            'OBSBasic.Transition',
            'OBSBasic.ResetStats',
            'libobs.mute_mic',
            'libobs.unmute_mic',
          ],
        };
      default:
        return {};
    }
  }
}
