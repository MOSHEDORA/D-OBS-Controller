import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'lan_discovery.dart';
import 'obs_models.dart';

/// Embedded HTTP media server running right inside the phone!
/// Serves picked photos, videos, and audio files over Wi-Fi with full HTTP
/// Range (206 Partial Content) support so stock OBS Studio can stream them
/// immediately with ZERO companion software required on the PC.
///
/// Also supports uploading to the optional PC helper (obs-media-helper.py /
/// server.js) so files are permanently saved to the OBS PC's hard drive.
class PhoneMediaServer {
  HttpServer? _server;
  String _phoneIp = '127.0.0.1';
  int _port = 0;
  final Map<String, HostedMediaItem> _items = {};
  final LanDiscoveryService _discovery;

  PhoneMediaServer(this._discovery);

  bool get isRunning => _server != null;
  String get baseUrl => 'http://$_phoneIp:$_port';
  List<HostedMediaItem> get items => _items.values.toList().reversed.toList();

  static const _mimeByExt = <String, String>{
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.gif': 'image/gif',
    '.webp': 'image/webp',
    '.bmp': 'image/bmp',
    '.svg': 'image/svg+xml',
    '.mp4': 'video/mp4',
    '.webm': 'video/webm',
    '.mov': 'video/quicktime',
    '.mkv': 'video/x-matroska',
    '.avi': 'video/x-msvideo',
    '.m4v': 'video/mp4',
    '.mp3': 'audio/mpeg',
    '.wav': 'audio/wav',
    '.ogg': 'audio/ogg',
    '.m4a': 'audio/mp4',
  };

  static const _imageExt = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg'};
  static const _videoExt = {'.mp4', '.webm', '.mov', '.mkv', '.avi', '.m4v'};

  Future<void> ensureStarted() async {
    _phoneIp = await _discovery.getPrimaryPhoneIp();
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
    _port = _server!.port;
    _server!.listen(_handleRequest);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _port = 0;
  }

  Future<HostedMediaItem> hostLocalFile({
    required String filePath,
    required String originalName,
  }) async {
    await ensureStarted();
    final file = File(filePath);
    final stat = await file.stat();
    final dot = originalName.lastIndexOf('.');
    final ext = dot >= 0 ? originalName.substring(dot).toLowerCase() : '';
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final safeName = '$id$ext';
    final kind = _imageExt.contains(ext)
        ? 'image'
        : _videoExt.contains(ext)
            ? 'video'
            : 'audio';
    final item = HostedMediaItem(
      id: id,
      filename: safeName,
      originalName: originalName,
      kind: kind,
      mimeType: _mimeByExt[ext] ?? 'application/octet-stream',
      sizeBytes: stat.size,
      localPhonePath: filePath,
      httpUrl: '$baseUrl/media/$safeName',
    );
    _items[safeName] = item;
    return item;
  }

  Future<String?> uploadToPcHelper({
    required HostedMediaItem item,
    required String helperBaseUrl,
  }) async {
    final cleanBase = helperBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanBase.isEmpty) return null;
    final bytes = await File(item.localPhonePath).readAsBytes();
    final uri = Uri.parse('$cleanBase/api/media/upload');
    final resp = await http.post(
      uri,
      headers: {
        'X-Filename': Uri.encodeComponent(item.originalName),
        'Content-Type': item.mimeType,
      },
      body: bytes,
    ).timeout(const Duration(seconds: 60));

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final meta = (decoded['item'] as Map?)?.cast<String, dynamic>();
      final localPath = meta?['localPath']?.toString();
      if (localPath != null && localPath.isNotEmpty) {
        _items[item.filename] = HostedMediaItem(
          id: item.id,
          filename: item.filename,
          originalName: item.originalName,
          kind: item.kind,
          mimeType: item.mimeType,
          sizeBytes: item.sizeBytes,
          localPhonePath: item.localPhonePath,
          httpUrl: meta?['httpUrl']?.toString() ?? item.httpUrl,
          pcLocalPath: localPath,
        );
        return localPath;
      }
    }
    throw Exception('PC helper returned HTTP ${resp.statusCode}');
  }

  void removeItem(String filename) {
    _items.remove(filename);
  }

  Future<void> _handleRequest(HttpRequest req) async {
    req.response.headers.set('Access-Control-Allow-Origin', '*');
    req.response.headers.set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS');

    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    final segs = req.uri.pathSegments;
    if (segs.length == 2 && segs[0] == 'media') {
      final item = _items[segs[1]];
      if (item == null) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final file = File(item.localPhonePath);
      if (!await file.exists()) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final total = await file.length();
      req.response.headers.set(HttpHeaders.contentTypeHeader, item.mimeType);
      req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      req.response.headers.set(
        HttpHeaders.cacheControlHeader,
        item.kind == 'image' ? 'public, max-age=3600' : 'no-cache',
      );

      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final match = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(rangeHeader);
        if (match != null) {
          final start = match.group(1)!.isNotEmpty ? int.parse(match.group(1)!) : 0;
          final end = match.group(2)!.isNotEmpty
              ? int.parse(match.group(2)!).clamp(0, total - 1)
              : total - 1;
          if (start <= end && start < total) {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
            req.response.headers.contentLength = end - start + 1;
            await req.response.addStream(file.openRead(start, end + 1));
            await req.response.close();
            return;
          }
        }
      }

      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentLength = total;
      if (req.method != 'HEAD') {
        await req.response.addStream(file.openRead());
      }
      await req.response.close();
      return;
    }

    req.response.statusCode = HttpStatus.notFound;
    await req.response.close();
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var val = bytes.toDouble();
    var idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    return '${val.toStringAsFixed(idx == 0 ? 0 : 1)} ${units[idx]}';
  }
}
