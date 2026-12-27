import 'dart:io';

import 'package:flutter/services.dart';

class MobileCameraStatus {
  final bool running;
  final int port;
  final String streamUrl;
  final String snapshotUrl;
  final bool facingFront;
  final bool torch;
  final int width;
  final int height;
  final int targetFps;
  final int fps;
  final int quality;
  final int rotation;
  final int clients;

  const MobileCameraStatus({
    this.running = false,
    this.port = 0,
    this.streamUrl = '',
    this.snapshotUrl = '',
    this.facingFront = false,
    this.torch = false,
    this.width = 1280,
    this.height = 720,
    this.targetFps = 24,
    this.fps = 0,
    this.quality = 68,
    this.rotation = 0,
    this.clients = 0,
  });

  factory MobileCameraStatus.fromMap(Map<dynamic, dynamic>? m) {
    if (m == null) return const MobileCameraStatus();
    return MobileCameraStatus(
      running: m['running'] == true,
      port: (m['port'] as num?)?.toInt() ?? 0,
      streamUrl: m['streamUrl']?.toString() ?? '',
      snapshotUrl: m['snapshotUrl']?.toString() ?? '',
      facingFront: m['facingFront'] == true,
      torch: m['torch'] == true,
      width: (m['width'] as num?)?.toInt() ?? 1280,
      height: (m['height'] as num?)?.toInt() ?? 720,
      targetFps: (m['targetFps'] as num?)?.toInt() ?? 24,
      fps: (m['fps'] as num?)?.toInt() ?? 0,
      quality: (m['quality'] as num?)?.toInt() ?? 68,
      rotation: (m['rotation'] as num?)?.toInt() ?? 0,
      clients: (m['clients'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Controls the native Android Camera2 -> MJPEG Wi-Fi streamer.
/// Turns the phone directly into an ultra-low-latency OBS Studio camera source
/// over local Wi-Fi with ZERO internet and ZERO extra PC software.
class MobileCameraService {
  static const _channel = MethodChannel('d_obs_controller/camera');

  bool get isSupported => Platform.isAndroid;

  Future<MobileCameraStatus> start({
    bool front = false,
    int width = 1280,
    int height = 720,
    int fps = 24,
    int quality = 68,
    int rotation = 0,
  }) async {
    if (!Platform.isAndroid) {
      throw Exception('Native Mobile Camera Wi-Fi streamer is currently available on Android.');
    }
    final res = await _channel.invokeMapMethod<String, dynamic>('start', {
      'front': front,
      'width': width,
      'height': height,
      'fps': fps,
      'quality': quality,
      'rotation': rotation,
    });
    return MobileCameraStatus.fromMap(res);
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod('stop');
  }

  Future<MobileCameraStatus> switchCamera({required bool front}) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('switchCamera', {
      'front': front,
    });
    return MobileCameraStatus.fromMap(res);
  }

  Future<MobileCameraStatus> setTorch(bool enabled) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('setTorch', {
      'enabled': enabled,
    });
    return MobileCameraStatus.fromMap(res);
  }

  Future<MobileCameraStatus> setRotation(int degrees) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('setRotation', {
      'degrees': degrees,
    });
    return MobileCameraStatus.fromMap(res);
  }

  Future<MobileCameraStatus> setConfig({int? fps, int? quality}) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('setConfig', {
      'fps': ?fps,
      'quality': ?quality,
    });
    return MobileCameraStatus.fromMap(res);
  }

  Future<MobileCameraStatus> getStatus() async {
    if (!Platform.isAndroid) return const MobileCameraStatus();
    final res = await _channel.invokeMapMethod<String, dynamic>('getStatus');
    return MobileCameraStatus.fromMap(res);
  }

  Future<Uint8List?> getSnapshot() async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<Uint8List>('getSnapshot');
  }
}
