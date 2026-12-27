import 'package:flutter/foundation.dart';

class ObsServerInfo {
  final String host;
  final int port;
  final String obsStudioVersion;
  final String obsWebSocketVersion;
  final bool authRequired;
  final bool isDemo;

  const ObsServerInfo({
    required this.host,
    required this.port,
    required this.obsStudioVersion,
    required this.obsWebSocketVersion,
    this.authRequired = false,
    this.isDemo = false,
  });
}

class DiscoveredObsServer {
  final String host;
  final int port;
  final String name;
  final String obsStudioVersion;
  final String obsWebSocketVersion;
  final bool authRequired;
  final int latencyMs;
  final String discoveryMethod;

  const DiscoveredObsServer({
    required this.host,
    required this.port,
    required this.name,
    required this.obsStudioVersion,
    required this.obsWebSocketVersion,
    required this.authRequired,
    required this.latencyMs,
    required this.discoveryMethod,
  });
}

class SavedObsServer {
  final String host;
  final int port;
  final String name;
  final String password;
  final String obsStudioVersion;

  const SavedObsServer({
    required this.host,
    required this.port,
    required this.name,
    this.password = '',
    this.obsStudioVersion = '',
  });

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'name': name,
        'password': password,
        'obsStudioVersion': obsStudioVersion,
      };

  factory SavedObsServer.fromJson(Map<String, dynamic> j) => SavedObsServer(
        host: j['host']?.toString() ?? '',
        port: (j['port'] as num?)?.toInt() ?? 4455,
        name: j['name']?.toString() ?? j['host']?.toString() ?? '',
        password: j['password']?.toString() ?? '',
        obsStudioVersion: j['obsStudioVersion']?.toString() ?? '',
      );
}

class ObsSceneItem {
  final int sceneItemId;
  final String sourceName;
  final String inputKind;
  bool sceneItemEnabled;
  bool sceneItemLocked;

  ObsSceneItem({
    required this.sceneItemId,
    required this.sourceName,
    required this.inputKind,
    required this.sceneItemEnabled,
    required this.sceneItemLocked,
  });
}

class ObsAudioInput {
  final String name;
  final String kind;
  double volumeDb;
  bool muted;
  final ValueNotifier<double> meterNotifier;

  ObsAudioInput({
    required this.name,
    required this.kind,
    required this.volumeDb,
    required this.muted,
    double initialPeak = 0,
  }) : meterNotifier = ValueNotifier<double>(initialPeak);

  void dispose() => meterNotifier.dispose();
}

class ObsMediaInput {
  final String name;
  final String kind;
  String state;
  int durationMs;
  int cursorMs;

  ObsMediaInput({
    required this.name,
    required this.kind,
    required this.state,
    required this.durationMs,
    required this.cursorMs,
  });
}

class HostedMediaItem {
  final String id;
  final String filename;
  final String originalName;
  final String kind; // image | video | audio
  final String mimeType;
  final int sizeBytes;
  final String localPhonePath;
  final String httpUrl;
  final String? pcLocalPath;

  const HostedMediaItem({
    required this.id,
    required this.filename,
    required this.originalName,
    required this.kind,
    required this.mimeType,
    required this.sizeBytes,
    required this.localPhonePath,
    required this.httpUrl,
    this.pcLocalPath,
  });
}
