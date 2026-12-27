import 'dart:async';
import 'dart:math';

import 'obs_client.dart';
import 'obs_models.dart';

/// Built-in Demo Studio simulator implementing ObsClientBase.
/// Allows testing every single OBS remote control feature immediately before
/// connecting to a real OBS Studio instance on Wi-Fi.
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
  String currentProfile = '1080p60 Broadcast';
  final List<String> profiles = ['1080p60 Broadcast', '720p30 Mobile', 'Local 4K Record'];
  String currentCollection = 'Studio Default';
  final List<String> collections = ['Studio Default', 'Podcast Multi-Cam', 'Event Keynote'];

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
        'filters': [
          {'filterName': 'Noise Suppression', 'filterKind': 'noise_suppress_filter_v2', 'filterEnabled': true},
          {'filterName': 'Vocal Compressor', 'filterKind': 'compressor_filter', 'filterEnabled': true},
          {'filterName': 'Expander / Gate', 'filterKind': 'noise_gate_filter', 'filterEnabled': true},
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
        'filters': [
          {'filterName': 'Limiter', 'filterKind': 'limiter_filter', 'filterEnabled': true},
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
        'filters': <Map<String, dynamic>>[],
        'media': {'state': 'OBS_MEDIA_STATE_PAUSED', 'cursor': 8500, 'duration': 30000},
      },
      'Studio Camera': {
        'inputKind': 'v4l2_input',
        'volumeDb': 0.0,
        'muted': true,
        'filters': [
          {'filterName': 'Color Correction', 'filterKind': 'color_filter_v2', 'filterEnabled': true},
          {'filterName': 'Sharpen', 'filterKind': 'sharpness_filter_v2', 'filterEnabled': false},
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
        'filters': <Map<String, dynamic>>[],
      },
      'Lower Third Overlay': {
        'inputKind': 'browser_source',
        'volumeDb': 0.0,
        'muted': true,
        'filters': <Map<String, dynamic>>[],
      },
      'Title Text': {
        'inputKind': 'text_ft2_source_v2',
        'volumeDb': 0.0,
        'muted': true,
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

  Map<String, dynamic> _item(String name, String kind, bool enabled, bool locked) => {
        'sceneItemId': _nextItemId++,
        'sourceName': name,
        'inputKind': kind,
        'sceneItemEnabled': enabled,
        'sceneItemLocked': locked,
        'sceneItemTransform': {
          'positionX': 0.0,
          'positionY': 0.0,
          'scaleX': 1.0,
          'scaleY': 1.0,
          'rotation': 0.0,
          'cropTop': 0,
          'cropBottom': 0,
          'cropLeft': 0,
          'cropRight': 0,
        },
      };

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
      case 'GetInputKindList':
        return {
          'inputKinds': [
            'image_source',
            'ffmpeg_source',
            'browser_source',
            'color_source_v3',
            'text_ft2_source_v2',
          ],
        };
      case 'GetStats':
        return {
          'cpuUsage': 12.8 + _rng.nextDouble() * 4.2,
          'activeFps': 59.94,
          'outputSkippedFrames': streaming ? 3 : 0,
        };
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
          if (currentProgramScene == name) currentProgramScene = scenes.first;
          _eventCtrl.add(ObsEvent('SceneRemoved', {'sceneName': name}));
        }
        return {};
      case 'SetSceneName':
        final oldName = data['sceneName']?.toString() ?? '';
        final newName = data['newSceneName']?.toString() ?? '';
        final idx = scenes.indexOf(oldName);
        if (idx >= 0 && newName.isNotEmpty) {
          scenes[idx] = newName;
          sceneItems[newName] = sceneItems.remove(oldName) ?? [];
          if (currentProgramScene == oldName) currentProgramScene = newName;
          if (currentPreviewScene == oldName) currentPreviewScene = newName;
          _eventCtrl.add(ObsEvent('SceneNameChanged', data));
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
        final list = sceneItems[data['sceneName']] ?? [];
        final orig = list.where((i) => i['sceneItemId'] == data['sceneItemId']).firstOrNull;
        if (orig != null) {
          list.add(_item(orig['sourceName'].toString(), orig['inputKind'].toString(), true, false));
          _eventCtrl.add(ObsEvent('SceneItemCreated', {'sceneName': data['sceneName']}));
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
        return {'filters': List<Map<String, dynamic>>.from((inputs[data['sourceName']]?['filters'] as List?) ?? [])};
      case 'SetSourceFilterEnabled':
        final filters = (inputs[data['sourceName']]?['filters'] as List?) ?? [];
        for (final f in filters) {
          if (f['filterName'] == data['filterName']) {
            f['filterEnabled'] = data['filterEnabled'] == true;
          }
        }
        return {};
      case 'CreateSourceFilter':
        final filters = inputs[data['sourceName']]?['filters'] as List?;
        filters?.add({
          'filterName': data['filterName'],
          'filterKind': data['filterKind'],
          'filterEnabled': true,
        });
        return {};
      case 'RemoveSourceFilter':
        final filters = inputs[data['sourceName']]?['filters'] as List?;
        filters?.removeWhere((f) => f['filterName'] == data['filterName']);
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
          'outputSkippedFrames': streaming ? 3 : 0,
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
      case 'SetCurrentProfile':
        currentProfile = data['profileName']?.toString() ?? currentProfile;
        return {};
      case 'GetSceneCollectionList':
        return {'currentSceneCollectionName': currentCollection, 'sceneCollections': collections};
      case 'SetCurrentSceneCollection':
        currentCollection = data['sceneCollectionName']?.toString() ?? currentCollection;
        return {};
      case 'GetHotkeyList':
        return {
          'hotkeys': [
            'OBSBasic.SaveReplay',
            'OBSBasic.Screenshot',
            'OBSBasic.Transition',
            'OBSBasic.StartStreaming',
            'OBSBasic.StopStreaming',
            'OBSBasic.StartRecording',
            'OBSBasic.StopRecording',
            'libobs.mute_mic',
          ],
        };
      default:
        return {};
    }
  }
}
