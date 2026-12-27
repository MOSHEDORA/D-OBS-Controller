import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'obs_models.dart';
import 'wifi_network_service.dart';

class ObsEvent {
  final String eventType;
  final Map<String, dynamic> eventData;
  const ObsEvent(this.eventType, this.eventData);
}

abstract class ObsClientBase {
  bool get isDemo;
  bool get isConnected;
  ObsServerInfo? get serverInfo;
  Stream<ObsEvent> get events;

  Future<Map<String, dynamic>> call(String requestType, [Map<String, dynamic>? requestData]);
  Future<void> disconnect();
}

/// Real native OBS WebSocket v5.x client using dart:io WebSocket.
/// Works directly over LAN ws:// with zero browser mixed-content restrictions.
class RealObsClient implements ObsClientBase {
  static const int _eventSubs =
      (1 << 0) | // General
      (1 << 1) | // Config
      (1 << 2) | // Scenes
      (1 << 3) | // Inputs
      (1 << 4) | // Transitions
      (1 << 5) | // Filters
      (1 << 6) | // Outputs
      (1 << 7) | // SceneItems
      (1 << 8) | // MediaInputs
      (1 << 10) | // Ui
      (1 << 16); // InputVolumeMeters

  WebSocket? _ws;
  StreamSubscription? _sub;
  final _eventCtrl = StreamController<ObsEvent>.broadcast();
  final _pending = <String, Completer<Map<String, dynamic>>>{};
  int _reqCounter = 0;
  bool _identified = false;
  ObsServerInfo? _info;

  @override
  bool get isDemo => false;

  @override
  bool get isConnected => _ws != null && _identified;

  @override
  ObsServerInfo? get serverInfo => _info;

  @override
  Stream<ObsEvent> get events => _eventCtrl.stream;

  static String computeAuth(String password, String salt, String challenge) {
    final secret = base64Encode(sha256.convert(utf8.encode('$password$salt')).bytes);
    return base64Encode(sha256.convert(utf8.encode('$secret$challenge')).bytes);
  }

  Future<ObsServerInfo> connect({
    required String host,
    int port = 4455,
    String password = '',
    bool wifiOnly = true,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    await disconnect();
    if (wifiOnly && !WifiNetworkService.isPrivateLanHost(host)) {
      throw Exception(
        'Wi-Fi LAN Only mode blocked non-local host "$host". Use a local Wi-Fi IP like 192.168.x.x.',
      );
    }

    final ws = await _connectLowLatency(host, port, timeout);
    _ws = ws;

    final completer = Completer<ObsServerInfo>();
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('OBS WebSocket handshake timed out ($host:$port)'),
        );
        disconnect();
      }
    });

    _sub = ws.listen(
      (raw) {
        if (raw is! String) return;
        final Map<String, dynamic> msg;
        try {
          msg = jsonDecode(raw) as Map<String, dynamic>;
        } catch (_) {
          return;
        }
        final op = (msg['op'] as num?)?.toInt();
        final d = (msg['d'] as Map?)?.cast<String, dynamic>() ?? {};

        if (op == 0) {
          final authMap = (d['authentication'] as Map?)?.cast<String, dynamic>();
          final info = ObsServerInfo(
            host: host,
            port: port,
            obsStudioVersion: d['obsStudioVersion']?.toString() ?? 'Unknown',
            obsWebSocketVersion: d['obsWebSocketVersion']?.toString() ?? '5.x',
            authRequired: authMap != null,
          );
          _info = info;
          final identifyData = <String, dynamic>{
            'rpcVersion': 1,
            'eventSubscriptions': _eventSubs,
          };
          if (authMap != null) {
            if (password.isEmpty) {
              timer.cancel();
              if (!completer.isCompleted) {
                completer.completeError(Exception('Password required for this OBS server.'));
              }
              disconnect();
              return;
            }
            identifyData['authentication'] = computeAuth(
              password,
              authMap['salt']?.toString() ?? '',
              authMap['challenge']?.toString() ?? '',
            );
          }
          ws.add(jsonEncode({'op': 1, 'd': identifyData}));
        } else if (op == 2) {
          _identified = true;
          timer.cancel();
          if (!completer.isCompleted && _info != null) {
            completer.complete(_info!);
          }
          _eventCtrl.add(const ObsEvent('ConnectionOpened', {}));
        } else if (op == 5) {
          final evType = d['eventType']?.toString() ?? '';
          final evData = (d['eventData'] as Map?)?.cast<String, dynamic>() ?? {};
          if (evType.isNotEmpty) _eventCtrl.add(ObsEvent(evType, evData));
        } else if (op == 7) {
          final reqId = d['requestId']?.toString() ?? '';
          final c = _pending.remove(reqId);
          if (c != null && !c.isCompleted) {
            final status = (d['requestStatus'] as Map?)?.cast<String, dynamic>() ?? {};
            if (status['result'] == true) {
              final resp = (d['responseData'] as Map?)?.cast<String, dynamic>() ?? {};
              c.complete(resp);
            } else {
              c.completeError(
                Exception(status['comment']?.toString() ??
                    'OBS error ${status['code'] ?? ''} on ${d['requestType'] ?? ''}'),
              );
            }
          }
        }
      },
      onError: (err) {
        timer.cancel();
        if (!completer.isCompleted) completer.completeError(err);
        _closeState();
      },
      onDone: () {
        timer.cancel();
        final code = ws.closeCode;
        if (!completer.isCompleted) {
          completer.completeError(
            Exception(code == 4009
                ? 'Authentication failed — check your OBS WebSocket password.'
                : 'Connection closed (code ${code ?? 0})'),
          );
        }
        _closeState();
        _eventCtrl.add(ObsEvent('ConnectionClosed', {'code': code}));
      },
    );

    return completer.future;
  }

  void _closeState() {
    _identified = false;
    _ws = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(Exception('Disconnected from OBS'));
    }
    _pending.clear();
  }

  @override
  Future<Map<String, dynamic>> call(
    String requestType, [
    Map<String, dynamic>? requestData,
  ]) async {
    final ws = _ws;
    if (ws == null || !_identified) {
      throw Exception('Not connected to OBS');
    }
    final reqId = 'req_${++_reqCounter}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[reqId] = completer;

    final payload = <String, dynamic>{
      'op': 6,
      'd': {
        'requestType': requestType,
        'requestId': reqId,
        'requestData': ?requestData,
      },
    };
    ws.add(jsonEncode(payload));

    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        _pending.remove(reqId);
        throw TimeoutException('Request timed out: $requestType');
      },
    );
  }

  Future<WebSocket> _connectLowLatency(
    String host,
    int port,
    Duration timeout,
  ) async {
    // Disable per-message zlib deflate over fast local Wi-Fi for lowest latency & CPU usage.
    final ws = await WebSocket.connect(
      'ws://$host:$port',
      compression: CompressionOptions.compressionOff,
    ).timeout(timeout);
    ws.pingInterval = const Duration(seconds: 15);
    return ws;
  }

  @override
  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    final ws = _ws;
    _closeState();
    if (ws != null) {
      try {
        await ws.close(WebSocketStatus.normalClosure, 'Client disconnect');
      } catch (_) {}
    }
  }
}
