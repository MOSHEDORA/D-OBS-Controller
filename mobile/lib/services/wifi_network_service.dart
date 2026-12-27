import 'dart:io';

import 'package:flutter/services.dart';

class WifiStatus {
  final bool connected;
  final bool boundToWifi;
  final String? ip;
  final int? signalDbm;
  final bool hasInternet;

  const WifiStatus({
    required this.connected,
    required this.boundToWifi,
    this.ip,
    this.signalDbm,
    this.hasInternet = false,
  });

  String get signalLabel {
    final dbm = signalDbm;
    if (!connected) return 'No Wi-Fi';
    if (dbm == null) return 'Wi-Fi LAN';
    if (dbm >= -55) return 'Strong ($dbm dBm)';
    if (dbm >= -67) return 'Good ($dbm dBm)';
    if (dbm >= -78) return 'Fair ($dbm dBm)';
    return 'Weak ($dbm dBm)';
  }
}

/// Ensures D-OBS Controller stays strictly on local Wi-Fi (never cellular/internet).
/// On Android, uses ConnectivityManager.bindProcessToNetwork() so even offline
/// Wi-Fi routers/hotspots with zero internet carry OBS traffic at full speed.
class WifiNetworkService {
  static const _channel = MethodChannel('d_obs_controller/network');

  Future<bool> bindToWifiOnly() async {
    if (!Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('bindToWifi');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<WifiStatus> getStatus() async {
    if (!Platform.isAndroid) {
      return const WifiStatus(connected: true, boundToWifi: true);
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getWifiStatus');
      if (raw == null) {
        return const WifiStatus(connected: false, boundToWifi: false);
      }
      return WifiStatus(
        connected: raw['connected'] == true,
        boundToWifi: raw['boundToWifi'] == true,
        ip: raw['ip']?.toString(),
        signalDbm: (raw['signalDbm'] as num?)?.toInt(),
        hasInternet: raw['hasInternet'] == true,
      );
    } catch (_) {
      return const WifiStatus(connected: false, boundToWifi: false);
    }
  }

  /// Strict RFC1918 private LAN / loopback check so traffic never leaks over internet.
  static bool isPrivateLanHost(String host) {
    final h = host.trim().toLowerCase();
    if (h == 'localhost' || h == '127.0.0.1' || h.endsWith('.local')) return true;
    final parts = h.split('.');
    if (parts.length != 4) return false;
    final nums = parts.map(int.tryParse).toList();
    if (nums.any((n) => n == null || n < 0 || n > 255)) return false;
    final a = nums[0]!;
    final b = nums[1]!;
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 169 && b == 254) return true;
    if (a == 127) return true;
    return false;
  }
}
