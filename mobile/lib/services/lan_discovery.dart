import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'obs_models.dart';

/// Native LAN auto-detection for OBS Studio WebSocket v5 servers.
/// Scans the phone's Wi-Fi /24 subnet on port 4455 using raw TCP sockets and
/// performs a real OBS WebSocket v5 Hello handshake to retrieve version & auth info.
class LanDiscoveryService {
  static const _savedKey = 'd_obs_controller_saved_servers_v1';

  bool _isCellularInterface(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('rmnet') ||
        lower.startsWith('pdp') ||
        lower.startsWith('ccmni') ||
        lower.startsWith('tun');
  }

  Future<List<String>> detectLocalSubnets() async {
    final subnets = <String>{};
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        if (_isCellularInterface(iface.name)) continue;
        for (final addr in iface.addresses) {
          final ip = addr.address;
          final parts = ip.split('.');
          if (parts.length == 4 &&
              (ip.startsWith('192.168.') ||
                  ip.startsWith('10.') ||
                  ip.startsWith('172.'))) {
            subnets.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }
    } catch (_) {}
    return subnets.toList();
  }

  Future<String> getPrimaryPhoneIp() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        if (_isCellularInterface(iface.name)) continue;
        for (final addr in iface.addresses) {
          if (addr.address.startsWith('192.168.') ||
              addr.address.startsWith('10.') ||
              addr.address.startsWith('172.')) {
            return addr.address;
          }
        }
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  Future<bool> _tcpOpen(String ip, int port, Duration timeout) async {
    try {
      final socket = await Socket.connect(ip, port, timeout: timeout);
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<DiscoveredObsServer?> probeServer(String ip, int port) async {
    final sw = Stopwatch()..start();
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        'ws://$ip:$port',
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(milliseconds: 700));
      final firstMsg = await ws.first.timeout(const Duration(milliseconds: 900));
      sw.stop();
      if (firstMsg is String) {
        final decoded = jsonDecode(firstMsg) as Map<String, dynamic>;
        if (decoded['op'] == 0 && decoded['d'] is Map) {
          final d = (decoded['d'] as Map).cast<String, dynamic>();
          final hostname = await _reverseLookup(ip);
          return DiscoveredObsServer(
            host: ip,
            port: port,
            name: hostname ?? ip,
            obsStudioVersion: d['obsStudioVersion']?.toString() ?? 'Unknown',
            obsWebSocketVersion: d['obsWebSocketVersion']?.toString() ?? '5.x',
            authRequired: d['authentication'] != null,
            latencyMs: sw.elapsedMilliseconds,
            discoveryMethod: ip == '127.0.0.1' ? 'Localhost' : 'Wi-Fi Scan',
          );
        }
      }
    } catch (_) {
    } finally {
      try {
        await ws?.close();
      } catch (_) {}
    }
    return null;
  }

  Future<String?> _reverseLookup(String ip) async {
    if (ip == '127.0.0.1') return 'localhost';
    try {
      final res = await InternetAddress(ip)
          .reverse()
          .timeout(const Duration(milliseconds: 350));
      final h = res.host;
      if (h.isNotEmpty && h != ip) return h.replaceAll(RegExp(r'\.local\.?$'), '');
    } catch (_) {}
    return null;
  }

  Future<List<DiscoveredObsServer>> scanNetwork({
    int port = 4455,
    String? subnetOverride,
    void Function(int scanned, int total)? onProgress,
  }) async {
    final subnets = (subnetOverride != null &&
            RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(subnetOverride.trim()))
        ? [subnetOverride.trim()]
        : await detectLocalSubnets();

    final targets = <String>['127.0.0.1'];
    for (final s in subnets) {
      for (var i = 1; i <= 254; i++) {
        targets.add('$s.$i');
      }
    }

    final openHosts = <String>[];
    var done = 0;
    const batchSize = 64;

    for (var i = 0; i < targets.length; i += batchSize) {
      final batch = targets.skip(i).take(batchSize).toList();
      final results = await Future.wait(
        batch.map((ip) async {
          final ok = await _tcpOpen(ip, port, const Duration(milliseconds: 180));
          return ok ? ip : null;
        }),
      );
      for (final ip in results) {
        if (ip != null) openHosts.add(ip);
      }
      done += batch.length;
      onProgress?.call(done, targets.length);
    }

    final servers = <DiscoveredObsServer>[];
    for (final ip in openHosts) {
      final info = await probeServer(ip, port);
      if (info != null) servers.add(info);
    }
    servers.sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    return servers;
  }

  Future<List<SavedObsServer>> loadSavedServers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_savedKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => SavedObsServer.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveServer(SavedObsServer server) async {
    final list = await loadSavedServers();
    list.removeWhere((s) => s.host == server.host && s.port == server.port);
    list.insert(0, server);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _savedKey,
      jsonEncode(list.take(12).map((e) => e.toJson()).toList()),
    );
  }

  Future<void> removeServer(String host, int port) async {
    final list = await loadSavedServers();
    list.removeWhere((s) => s.host == host && s.port == port);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _savedKey,
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }
}
