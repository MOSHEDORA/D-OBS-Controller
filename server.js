#!/usr/bin/env node
/**
 * D-OBS Controller — Zero-Dependency LAN Companion Server
 *
 * Provides:
 *  - Mobile-first PWA static hosting (./public)
 *  - Real OBS WebSocket v5 auto-detection (mDNS + LAN subnet scan + WS Hello probe)
 *  - Streaming media upload/library with HTTP Range support (for images & videos)
 *    Exposes BOTH exact PC localPath (for native image_source / ffmpeg_source)
 *    AND httpUrl (for zero-config streaming ffmpeg_source / browser_source)
 *  - Transparent WebSocket proxy (/api/ws-proxy?host=&port=) for reliable mobile access
 *  - Standalone Python helper download (/api/download-helper/obs-media-helper.py)
 */

'use strict';

const http = require('node:http');
const net = require('node:net');
const dgram = require('node:dgram');
const dns = require('node:dns');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');

const PORT = Number(process.env.PORT || 8080);
const HOST = process.env.HOST || '0.0.0.0';
const OBS_DEFAULT_PORT = Number(process.env.OBS_PORT || 4455);
const MAX_UPLOAD_BYTES = 2 * 1024 * 1024 * 1024; // 2 GB

const PUBLIC_DIR = path.resolve(__dirname, 'public');
const MEDIA_DIR = path.resolve(process.env.MEDIA_DIR || path.join(__dirname, 'media'));
const MEDIA_INDEX_FILE = path.join(MEDIA_DIR, '.index.json');
const HELPER_PY_PATH = path.resolve(__dirname, 'obs-media-helper.py');

fs.mkdirSync(MEDIA_DIR, { recursive: true });

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.bmp': 'image/bmp',
  '.avif': 'image/avif',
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
  '.woff2': 'font/woff2',
  '.ico': 'image/x-icon',
  '.py': 'text/x-python; charset=utf-8',
};

const ALLOWED_MEDIA_EXT = new Set([
  '.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg', '.avif',
  '.mp4', '.webm', '.mov', '.mkv', '.avi', '.m4v',
  '.mp3', '.wav', '.ogg', '.m4a',
]);

const IMAGE_EXT = new Set(['.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg', '.avif']);
const VIDEO_EXT = new Set(['.mp4', '.webm', '.mov', '.mkv', '.avi', '.m4v']);

// ---------------------------------------------------------------------------
// Media Index Helpers
// ---------------------------------------------------------------------------

function loadMediaIndex() {
  try {
    if (fs.existsSync(MEDIA_INDEX_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(MEDIA_INDEX_FILE, 'utf8'));
      if (Array.isArray(parsed)) return parsed;
    }
  } catch (_) {}
  return [];
}

function saveMediaIndex(items) {
  try {
    fs.writeFileSync(MEDIA_INDEX_FILE, JSON.stringify(items, null, 2), 'utf8');
  } catch (_) {}
}

function syncMediaIndex() {
  const existing = loadMediaIndex();
  const byName = new Map(existing.map((e) => [e.filename, e]));
  const files = fs.readdirSync(MEDIA_DIR).filter((f) => !f.startsWith('.'));
  const result = [];

  for (const filename of files) {
    const fullPath = path.join(MEDIA_DIR, filename);
    let stat;
    try {
      stat = fs.statSync(fullPath);
      if (!stat.isFile()) continue;
    } catch (_) {
      continue;
    }
    const ext = path.extname(filename).toLowerCase();
    const kind = IMAGE_EXT.has(ext) ? 'image' : VIDEO_EXT.has(ext) ? 'video' : 'audio';
    const meta = byName.get(filename);
    result.push({
      id: meta?.id || crypto.createHash('sha1').update(filename).digest('hex').slice(0, 12),
      filename,
      originalName: meta?.originalName || filename,
      kind,
      mimeType: meta?.mimeType || MIME_TYPES[ext] || 'application/octet-stream',
      size: stat.size,
      uploadedAt: meta?.uploadedAt || stat.mtime.toISOString(),
      localPath: fullPath,
    });
  }

  result.sort((a, b) => new Date(b.uploadedAt) - new Date(a.uploadedAt));
  saveMediaIndex(result);
  return result;
}

function sanitizeFilename(name) {
  const base = path.basename(String(name || 'upload.bin')).replace(/[\x00-\x1f\x7f<>:"/\\|?*]+/g, '_');
  const ext = path.extname(base).toLowerCase();
  const stem = path.basename(base, path.extname(base)).replace(/[^a-zA-Z0-9._-]+/g, '_').replace(/^_+|_+$/g, '').slice(0, 64) || 'media';
  const safeExt = ALLOWED_MEDIA_EXT.has(ext) ? ext : '';
  const stamp = Date.now().toString(36);
  return `${stem}-${stamp}${safeExt}`;
}

function getLanAddresses() {
  const interfaces = os.networkInterfaces();
  const addresses = [];
  for (const [name, list] of Object.entries(interfaces)) {
    if (!list) continue;
    for (const info of list) {
      if (info.family === 'IPv4' && !info.internal) {
        addresses.push({ name, address: info.address, netmask: info.netmask });
      }
    }
  }
  return addresses;
}

function pickPrimaryLanIp(reqHost) {
  // If client connected via an IP directly, mirror that host so the phone can reach OBS/media
  if (reqHost) {
    const clean = reqHost.split(':')[0];
    if (net.isIPv4(clean) && clean !== '0.0.0.0') return clean;
  }
  const addrs = getLanAddresses();
  const preferred = addrs.find((a) => /^(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)/.test(a.address));
  return preferred?.address || addrs[0]?.address || '127.0.0.1';
}

function isPrivateOrLoopbackIPv4(ip) {
  if (!net.isIPv4(ip)) return false;
  if (ip.startsWith('127.')) return true;
  if (ip.startsWith('10.')) return true;
  if (ip.startsWith('192.168.')) return true;
  const parts = ip.split('.').map(Number);
  if (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) return true;
  if (parts[0] === 169 && parts[1] === 254) return true;
  return false;
}

function getBaseUrl(req) {
  const hostHeader = req.headers.host || `${pickPrimaryLanIp()}:${PORT}`;
  const cleanHost = hostHeader.split(':')[0];
  const isLocal = cleanHost === 'localhost' || cleanHost === '127.0.0.1';
  const ip = isLocal ? pickPrimaryLanIp() : cleanHost;
  const port = hostHeader.includes(':') ? hostHeader.split(':')[1] : String(PORT);
  return `http://${ip}:${port}`;
}

function withUrls(item, baseUrl) {
  return {
    ...item,
    httpUrl: `${baseUrl}/media/${encodeURIComponent(item.filename)}`,
    relativeUrl: `/media/${encodeURIComponent(item.filename)}`,
  };
}

// ---------------------------------------------------------------------------
// Response Helpers
// ---------------------------------------------------------------------------

function setCors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Filename, X-Original-Name, Range');
  res.setHeader('Access-Control-Expose-Headers', 'Content-Range, Accept-Ranges, Content-Length');
}

function sendJson(res, status, data) {
  const body = JSON.stringify(data);
  setCors(res);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store',
  });
  res.end(body);
}

function serveFileWithRange(req, res, filePath, contentType, cacheControl = 'no-cache') {
  let stat;
  try {
    stat = fs.statSync(filePath);
    if (!stat.isFile()) {
      res.writeHead(404);
      res.end('Not found');
      return;
    }
  } catch (_) {
    res.writeHead(404);
    res.end('Not found');
    return;
  }

  setCors(res);
  const range = req.headers.range;
  if (range) {
    const match = /^bytes=(\d*)-(\d*)$/.exec(range);
    if (!match) {
      res.writeHead(416, { 'Content-Range': `bytes */${stat.size}` });
      res.end();
      return;
    }
    const start = match[1] ? Number(match[1]) : 0;
    const end = match[2] ? Math.min(Number(match[2]), stat.size - 1) : stat.size - 1;
    if (start > end || start >= stat.size) {
      res.writeHead(416, { 'Content-Range': `bytes */${stat.size}` });
      res.end();
      return;
    }
    res.writeHead(206, {
      'Content-Type': contentType,
      'Content-Length': end - start + 1,
      'Content-Range': `bytes ${start}-${end}/${stat.size}`,
      'Accept-Ranges': 'bytes',
      'Cache-Control': cacheControl,
    });
    fs.createReadStream(filePath, { start, end }).pipe(res);
    return;
  }

  res.writeHead(200, {
    'Content-Type': contentType,
    'Content-Length': stat.size,
    'Accept-Ranges': 'bytes',
    'Cache-Control': cacheControl,
  });
  if (req.method === 'HEAD') {
    res.end();
    return;
  }
  fs.createReadStream(filePath).pipe(res);
}

// ---------------------------------------------------------------------------
// OBS WebSocket v5 Discovery (TCP Scan + mDNS + WS Hello Probe)
// ---------------------------------------------------------------------------

function tcpCheck(ip, port, timeoutMs = 350) {
  return new Promise((resolve) => {
    const start = Date.now();
    const socket = new net.Socket();
    let done = false;
    const finish = (open) => {
      if (done) return;
      done = true;
      socket.destroy();
      resolve(open ? Date.now() - start : null);
    };
    socket.setTimeout(timeoutMs);
    socket.once('connect', () => finish(true));
    socket.once('timeout', () => finish(false));
    socket.once('error', () => finish(false));
    socket.connect(port, ip);
  });
}

function decodeWsTextFrame(buf) {
  if (buf.length < 2) return null;
  const opcode = buf[0] & 0x0f;
  if (opcode !== 0x01) return null;
  let len = buf[1] & 0x7f;
  let offset = 2;
  if (len === 126) {
    if (buf.length < 4) return null;
    len = buf.readUInt16BE(2);
    offset = 4;
  } else if (len === 127) {
    if (buf.length < 10) return null;
    len = Number(buf.readBigUInt64BE(2));
    offset = 10;
  }
  if (buf.length < offset + len) return null;
  return buf.slice(offset, offset + len).toString('utf8');
}

function probeObsWebSocket(ip, port, timeoutMs = 950) {
  return new Promise((resolve) => {
    const start = Date.now();
    const key = crypto.randomBytes(16).toString('base64');
    const socket = net.createConnection({ host: ip, port });
    let buffer = Buffer.alloc(0);
    let headerParsed = false;
    let settled = false;

    const finish = (val) => {
      if (settled) return;
      settled = true;
      try { socket.destroy(); } catch (_) {}
      resolve(val);
    };

    socket.setTimeout(timeoutMs);
    socket.once('timeout', () => finish(null));
    socket.once('error', () => finish(null));

    socket.once('connect', () => {
      socket.write(
        `GET / HTTP/1.1\r\n` +
        `Host: ${ip}:${port}\r\n` +
        `Upgrade: websocket\r\n` +
        `Connection: Upgrade\r\n` +
        `Sec-WebSocket-Key: ${key}\r\n` +
        `Sec-WebSocket-Version: 13\r\n\r\n`
      );
    });

    socket.on('data', (chunk) => {
      buffer = Buffer.concat([buffer, chunk]);
      if (!headerParsed) {
        const sep = buffer.indexOf('\r\n\r\n');
        if (sep === -1) return;
        const header = buffer.slice(0, sep).toString('utf8');
        if (!/^HTTP\/1\.1 101/i.test(header)) {
          finish(null);
          return;
        }
        buffer = buffer.slice(sep + 4);
        headerParsed = true;
      }
      const text = decodeWsTextFrame(buffer);
      if (text) {
        try {
          const msg = JSON.parse(text);
          if (msg.op === 0 && msg.d) {
            finish({
              host: ip,
              port,
              latencyMs: Date.now() - start,
              obsStudioVersion: msg.d.obsStudioVersion || 'Unknown',
              obsWebSocketVersion: msg.d.obsWebSocketVersion || '5.x',
              rpcVersion: msg.d.rpcVersion || 1,
              authRequired: Boolean(msg.d.authentication),
            });
            return;
          }
        } catch (_) {}
        finish(null);
      }
    });
  });
}

function buildMdnsPtrQuery(serviceName) {
  const header = Buffer.alloc(12);
  header.writeUInt16BE(0, 0); // ID
  header.writeUInt16BE(0, 2); // Flags
  header.writeUInt16BE(1, 4); // QDCOUNT = 1
  const labels = serviceName.split('.').map((l) => {
    const b = Buffer.from(l, 'utf8');
    return Buffer.concat([Buffer.from([b.length]), b]);
  });
  const qname = Buffer.concat([...labels, Buffer.from([0])]);
  const footer = Buffer.alloc(4);
  footer.writeUInt16BE(12, 0); // PTR
  footer.writeUInt16BE(1, 2);  // IN
  return Buffer.concat([header, qname, footer]);
}

function discoverMdnsObs(timeoutMs = 900) {
  return new Promise((resolve) => {
    const found = new Map();
    let socket;
    try {
      socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    } catch (_) {
      resolve([]);
      return;
    }

    const done = () => {
      try { socket.close(); } catch (_) {}
      resolve([...found.values()]);
    };

    const timer = setTimeout(done, timeoutMs);

    socket.on('error', () => {
      clearTimeout(timer);
      done();
    });

    socket.on('message', (msg, rinfo) => {
      const ascii = msg.toString('latin1');
      if (ascii.includes('_obs_websocket') || ascii.includes('obs-websocket')) {
        found.set(rinfo.address, { host: rinfo.address, source: 'mDNS' });
      }
    });

    socket.bind(0, () => {
      try {
        socket.setMulticastTTL(255);
        const query = buildMdnsPtrQuery('_obs_websocket._tcp.local');
        socket.send(query, 0, query.length, 5353, '224.0.0.251');
      } catch (_) {}
    });
  });
}

function reverseLookup(ip) {
  return new Promise((resolve) => {
    const t = setTimeout(() => resolve(null), 350);
    dns.reverse(ip, (err, hostnames) => {
      clearTimeout(t);
      if (err || !hostnames || !hostnames.length) resolve(null);
      else resolve(hostnames[0]);
    });
  });
}

async function runPool(items, concurrency, worker) {
  let idx = 0;
  const runners = Array.from({ length: Math.min(concurrency, items.length) }, async () => {
    while (idx < items.length) {
      const current = items[idx++];
      await worker(current);
    }
  });
  await Promise.all(runners);
}

async function discoverObsServers({ port = OBS_DEFAULT_PORT, subnet = null }) {
  const started = Date.now();
  const candidates = new Map(); // ip -> Set(methods)
  const addCandidate = (ip, method) => {
    if (!candidates.has(ip)) candidates.set(ip, new Set());
    candidates.get(ip).add(method);
  };

  addCandidate('127.0.0.1', 'Localhost');

  // Detect /24 subnets to sweep
  const subnets = new Set();
  if (subnet && /^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(subnet)) {
    subnets.add(subnet);
  } else {
    for (const info of getLanAddresses()) {
      const parts = info.address.split('.');
      if (parts.length === 4) subnets.add(`${parts[0]}.${parts[1]}.${parts[2]}`);
    }
  }

  // Kick off mDNS query in parallel with TCP scan
  const mdnsPromise = discoverMdnsObs(950);

  const scanTargets = [];
  for (const prefix of subnets) {
    for (let i = 1; i <= 254; i++) {
      scanTargets.push(`${prefix}.${i}`);
    }
  }

  const openIps = [];
  await runPool(scanTargets, 48, async (ip) => {
    const latency = await tcpCheck(ip, port, 280);
    if (latency !== null) {
      openIps.push(ip);
      addCandidate(ip, 'LAN Scan');
    }
  });

  const mdnsResults = await mdnsPromise;
  for (const entry of mdnsResults) {
    addCandidate(entry.host, 'mDNS');
  }

  // Probe every candidate (always check 127.0.0.1 too)
  const servers = [];
  await runPool([...candidates.entries()], 16, async ([ip, methods]) => {
    const info = await probeObsWebSocket(ip, port, 900);
    if (info) {
      const hostname = ip === '127.0.0.1' ? os.hostname() : (await reverseLookup(ip)) || ip;
      servers.push({
        ...info,
        name: hostname.replace(/\.local\.?$/i, ''),
        hostname,
        discoveryMethod: [...methods].join(' + '),
      });
    }
  });

  // Sort: localhost first or lowest latency
  servers.sort((a, b) => a.latencyMs - b.latencyMs);

  return {
    servers,
    scannedSubnets: [...subnets].map((s) => `${s}.0/24`),
    scannedHosts: scanTargets.length,
    port,
    durationMs: Date.now() - started,
  };
}

// ---------------------------------------------------------------------------
// HTTP Request Handler
// ---------------------------------------------------------------------------

const server = http.createServer(async (req, res) => {
  const reqUrl = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  const pathname = decodeURIComponent(reqUrl.pathname);

  if (req.method === 'OPTIONS') {
    setCors(res);
    res.writeHead(204);
    res.end();
    return;
  }

  // GET /api/info
  if (req.method === 'GET' && pathname === '/api/info') {
    const lanIp = pickPrimaryLanIp(req.headers.host);
    const baseUrl = getBaseUrl(req);
    return sendJson(res, 200, {
      ok: true,
      service: 'd-obs-controller-companion',
      version: '1.0.0',
      hostname: os.hostname(),
      platform: os.platform(),
      port: PORT,
      primaryIp: lanIp,
      baseUrl,
      lanAddresses: getLanAddresses().map((a) => ({
        ...a,
        url: `http://${a.address}:${PORT}`,
      })),
      mediaDir: MEDIA_DIR,
      defaultObsPort: OBS_DEFAULT_PORT,
    });
  }

  // GET /api/discover
  if (req.method === 'GET' && pathname === '/api/discover') {
    try {
      const port = Number(reqUrl.searchParams.get('port')) || OBS_DEFAULT_PORT;
      const subnet = reqUrl.searchParams.get('subnet') || null;
      if (port < 1 || port > 65535) {
        return sendJson(res, 400, { error: 'Invalid port number' });
      }
      const result = await discoverObsServers({ port, subnet });
      return sendJson(res, 200, result);
    } catch (err) {
      return sendJson(res, 500, { error: err.message || 'Discovery failed' });
    }
  }

  // GET /api/probe?host=&port=
  if (req.method === 'GET' && pathname === '/api/probe') {
    const host = (reqUrl.searchParams.get('host') || '127.0.0.1').trim();
    const port = Number(reqUrl.searchParams.get('port')) || OBS_DEFAULT_PORT;
    if (!isPrivateOrLoopbackIPv4(host) && host !== 'localhost') {
      return sendJson(res, 400, { error: 'Only local LAN IPv4 addresses can be probed' });
    }
    const target = host === 'localhost' ? '127.0.0.1' : host;
    const info = await probeObsWebSocket(target, port, 1200);
    if (!info) return sendJson(res, 404, { error: 'OBS WebSocket server not found at target' });
    return sendJson(res, 200, info);
  }

  // GET /api/media
  if (req.method === 'GET' && pathname === '/api/media') {
    const baseUrl = getBaseUrl(req);
    const items = syncMediaIndex().map((item) => withUrls(item, baseUrl));
    return sendJson(res, 200, { mediaDir: MEDIA_DIR, items });
  }

  // POST /api/media/upload (raw binary body streaming)
  if (req.method === 'POST' && pathname === '/api/media/upload') {
    const rawName = req.headers['x-filename'] || reqUrl.searchParams.get('filename') || 'upload.png';
    const originalName = decodeURIComponent(String(rawName));
    const contentType = String(req.headers['content-type'] || 'application/octet-stream');
    let safeName = sanitizeFilename(originalName);

    // Ensure valid extension from content-type if filename lacked one
    if (!path.extname(safeName)) {
      const guessed = Object.entries(MIME_TYPES).find(([, mime]) => contentType.startsWith(mime.split(';')[0]));
      if (guessed && ALLOWED_MEDIA_EXT.has(guessed[0])) safeName += guessed[0];
    }

    const ext = path.extname(safeName).toLowerCase();
    if (!ALLOWED_MEDIA_EXT.has(ext)) {
      return sendJson(res, 400, {
        error: `Unsupported file type (${ext || contentType}). Upload images (PNG/JPG/GIF/WebP/SVG), videos (MP4/WebM/MOV/MKV), or audio (MP3/WAV/OGG).`,
      });
    }

    const destPath = path.join(MEDIA_DIR, safeName);
    const writeStream = fs.createWriteStream(destPath);
    let totalBytes = 0;
    let aborted = false;

    const cleanupFail = (status, message) => {
      if (aborted) return;
      aborted = true;
      writeStream.destroy();
      fs.unlink(destPath, () => {});
      sendJson(res, status, { error: message });
    };

    req.on('data', (chunk) => {
      if (aborted) return;
      totalBytes += chunk.length;
      if (totalBytes > MAX_UPLOAD_BYTES) {
        cleanupFail(413, 'File exceeds 2 GB upload limit');
        req.destroy();
        return;
      }
      if (!writeStream.write(chunk)) {
        req.pause();
        writeStream.once('drain', () => req.resume());
      }
    });

    req.on('error', (err) => cleanupFail(500, err.message || 'Upload stream error'));
    writeStream.on('error', (err) => cleanupFail(500, err.message || 'Disk write error'));

    req.on('end', () => {
      if (aborted) return;
      writeStream.end(() => {
        if (totalBytes === 0) {
          fs.unlink(destPath, () => {});
          return sendJson(res, 400, { error: 'Empty upload received' });
        }
        const kind = IMAGE_EXT.has(ext) ? 'image' : VIDEO_EXT.has(ext) ? 'video' : 'audio';
        const record = {
          id: crypto.randomBytes(6).toString('hex'),
          filename: safeName,
          originalName,
          kind,
          mimeType: MIME_TYPES[ext] || contentType,
          size: totalBytes,
          uploadedAt: new Date().toISOString(),
          localPath: destPath,
        };
        const items = loadMediaIndex().filter((i) => i.filename !== safeName);
        items.unshift(record);
        saveMediaIndex(items);
        const baseUrl = getBaseUrl(req);
        sendJson(res, 201, { item: withUrls(record, baseUrl) });
      });
    });
    return;
  }

  // DELETE /api/media/:filename
  if (req.method === 'DELETE' && pathname.startsWith('/api/media/')) {
    const targetName = path.basename(pathname.slice('/api/media/'.length));
    const fullPath = path.resolve(MEDIA_DIR, targetName);
    if (!fullPath.startsWith(MEDIA_DIR + path.sep)) {
      return sendJson(res, 403, { error: 'Forbidden path' });
    }
    try {
      if (fs.existsSync(fullPath)) fs.unlinkSync(fullPath);
      const items = loadMediaIndex().filter((i) => i.filename !== targetName);
      saveMediaIndex(items);
      return sendJson(res, 200, { deleted: targetName });
    } catch (err) {
      return sendJson(res, 500, { error: err.message });
    }
  }

  // GET /api/download-helper/obs-media-helper.py
  if (req.method === 'GET' && pathname === '/api/download-helper/obs-media-helper.py') {
    if (!fs.existsSync(HELPER_PY_PATH)) {
      return sendJson(res, 404, { error: 'Helper script not found' });
    }
    setCors(res);
    res.writeHead(200, {
      'Content-Type': 'text/x-python; charset=utf-8',
      'Content-Disposition': 'attachment; filename="obs-media-helper.py"',
    });
    fs.createReadStream(HELPER_PY_PATH).pipe(res);
    return;
  }

  // GET /media/:filename (with HTTP Range support for OBS ffmpeg_source!)
  if ((req.method === 'GET' || req.method === 'HEAD') && pathname.startsWith('/media/')) {
    const targetName = path.basename(pathname.slice('/media/'.length));
    const fullPath = path.resolve(MEDIA_DIR, targetName);
    if (!fullPath.startsWith(MEDIA_DIR + path.sep)) {
      res.writeHead(403);
      res.end('Forbidden');
      return;
    }
    const ext = path.extname(fullPath).toLowerCase();
    return serveFileWithRange(req, res, fullPath, MIME_TYPES[ext] || 'application/octet-stream', 'public, max-age=3600');
  }

  // Static PWA Files from ./public
  if (req.method === 'GET' || req.method === 'HEAD') {
    let relPath = pathname === '/' ? 'index.html' : pathname.replace(/^\/+/, '');
    let fullPath = path.resolve(PUBLIC_DIR, relPath);
    if (!fullPath.startsWith(PUBLIC_DIR)) {
      res.writeHead(403);
      res.end('Forbidden');
      return;
    }
    if (!fs.existsSync(fullPath) || fs.statSync(fullPath).isDirectory()) {
      fullPath = path.join(PUBLIC_DIR, 'index.html');
    }
    const ext = path.extname(fullPath).toLowerCase();
    const cache = ['.html', '.css', '.js', '.mjs', '.webmanifest'].includes(ext)
      ? 'no-cache'
      : 'public, max-age=86400';
    return serveFileWithRange(req, res, fullPath, MIME_TYPES[ext] || 'application/octet-stream', cache);
  }

  sendJson(res, 404, { error: 'Not found' });
});

// ---------------------------------------------------------------------------
// Transparent WebSocket Proxy (/api/ws-proxy?host=&port=)
// ---------------------------------------------------------------------------

server.on('upgrade', (req, clientSocket, head) => {
  const reqUrl = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  if (reqUrl.pathname !== '/api/ws-proxy') {
    clientSocket.end('HTTP/1.1 404 Not Found\r\n\r\n');
    return;
  }

  const targetHost = (reqUrl.searchParams.get('host') || '127.0.0.1').trim();
  const targetPort = Number(reqUrl.searchParams.get('port')) || OBS_DEFAULT_PORT;
  const normalizedHost = targetHost === 'localhost' ? '127.0.0.1' : targetHost;

  if (!isPrivateOrLoopbackIPv4(normalizedHost) || targetPort < 1 || targetPort > 65535) {
    clientSocket.end('HTTP/1.1 403 Forbidden\r\n\r\n');
    return;
  }

  const upstream = net.connect(targetPort, normalizedHost, () => {
    const headers = [
      'GET / HTTP/1.1',
      `Host: ${normalizedHost}:${targetPort}`,
      'Upgrade: websocket',
      'Connection: Upgrade',
    ];
    if (req.headers['sec-websocket-key']) {
      headers.push(`Sec-WebSocket-Key: ${req.headers['sec-websocket-key']}`);
    }
    if (req.headers['sec-websocket-version']) {
      headers.push(`Sec-WebSocket-Version: ${req.headers['sec-websocket-version']}`);
    }
    if (req.headers['sec-websocket-protocol']) {
      headers.push(`Sec-WebSocket-Protocol: ${req.headers['sec-websocket-protocol']}`);
    }
    upstream.write(headers.join('\r\n') + '\r\n\r\n');
    if (head && head.length) upstream.write(head);
    clientSocket.pipe(upstream);
    upstream.pipe(clientSocket);
  });

  upstream.on('error', () => {
    try { clientSocket.end('HTTP/1.1 502 Bad Gateway\r\n\r\n'); } catch (_) {}
  });
  clientSocket.on('error', () => {
    try { upstream.destroy(); } catch (_) {}
  });
  clientSocket.on('close', () => {
    try { upstream.destroy(); } catch (_) {}
  });
  upstream.on('close', () => {
    try { clientSocket.destroy(); } catch (_) {}
  });
});

// ---------------------------------------------------------------------------
// Start Server
// ---------------------------------------------------------------------------

server.listen(PORT, HOST, () => {
  const lan = getLanAddresses();
  console.log('\n======================================================');
  console.log('  D-OBS Controller — Mobile PWA Companion Server');
  console.log('======================================================');
  console.log(`  Local URL : http://localhost:${PORT}`);
  for (const a of lan) {
    console.log(`  Phone URL : http://${a.address}:${PORT}  (${a.name})`);
  }
  console.log(`  Media Dir : ${MEDIA_DIR}`);
  console.log('------------------------------------------------------');
  console.log('  Open the Phone URL on your mobile device (same Wi-Fi)');
  console.log('  and tap "Add to Home Screen" to install as an app.');
  console.log('======================================================\n');
});
