/**
 * OBS WebSocket v5.x Client (Browser + Pure-JS SHA-256 fallback for LAN HTTP)
 * Supports direct ws://<ip>:4455 AND companion /api/ws-proxy connections.
 */
(function (global) {
  'use strict';

  // Pure-JS SHA-256 (returns Base64) so auth works on non-HTTPS LAN origins
  // where window.crypto.subtle is unavailable on mobile browsers.
  function sha256Base64(ascii) {
    function rightRotate(value, amount) {
      return (value >>> amount) | (value << (32 - amount));
    }
    const bytes = new TextEncoder().encode(ascii);
    const bitLen = bytes.length * 8;
    const words = [];
    for (let i = 0; i < bytes.length; i++) {
      words[i >> 2] |= bytes[i] << (24 - (i % 4) * 8);
    }
    words[bitLen >> 5] |= 0x80 << (24 - (bitLen % 32));
    words[(((bitLen + 64) >> 9) << 4) + 15] = bitLen;

    const H = [
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    const K = [
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];

    const w = new Array(64);
    for (let i = 0; i < words.length; i += 16) {
      let [a, b, c, d, e, f, g, h] = H;
      for (let t = 0; t < 64; t++) {
        if (t < 16) {
          w[t] = words[i + t] | 0;
        } else {
          const s0 = rightRotate(w[t - 15], 7) ^ rightRotate(w[t - 15], 18) ^ (w[t - 15] >>> 3);
          const s1 = rightRotate(w[t - 2], 17) ^ rightRotate(w[t - 2], 19) ^ (w[t - 2] >>> 10);
          w[t] = (w[t - 16] + s0 + w[t - 7] + s1) | 0;
        }
        const S1 = rightRotate(e, 6) ^ rightRotate(e, 11) ^ rightRotate(e, 25);
        const ch = (e & f) ^ (~e & g);
        const temp1 = (h + S1 + ch + K[t] + w[t]) | 0;
        const S0 = rightRotate(a, 2) ^ rightRotate(a, 13) ^ rightRotate(a, 22);
        const maj = (a & b) ^ (a & c) ^ (b & c);
        const temp2 = (S0 + maj) | 0;
        h = g; g = f; f = e; e = (d + temp1) | 0;
        d = c; c = b; b = a; a = (temp1 + temp2) | 0;
      }
      H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0; H[3] = (H[3] + d) | 0;
      H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0; H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0;
    }

    const out = new Uint8Array(32);
    for (let i = 0; i < 8; i++) {
      out[i * 4] = (H[i] >>> 24) & 0xff;
      out[i * 4 + 1] = (H[i] >>> 16) & 0xff;
      out[i * 4 + 2] = (H[i] >>> 8) & 0xff;
      out[i * 4 + 3] = H[i] & 0xff;
    }
    let binary = '';
    for (let i = 0; i < out.length; i++) binary += String.fromCharCode(out[i]);
    return btoa(binary);
  }

  function computeAuthResponse(password, salt, challenge) {
    const secret = sha256Base64(password + salt);
    return sha256Base64(secret + challenge);
  }

  // EventSubscription bitmask matching obs-websocket v5 spec
  const EVENT_SUBS =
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

  class OBSClient {
    constructor() {
      this.ws = null;
      this.isDemo = false;
      this.connected = false;
      this.identified = false;
      this.reqCounter = 0;
      this.pending = new Map();
      this.listeners = new Map();
      this.serverInfo = null;
      this.connectionConfig = null;
    }

    on(event, fn) {
      if (!this.listeners.has(event)) this.listeners.set(event, new Set());
      this.listeners.get(event).add(fn);
      return () => this.off(event, fn);
    }

    off(event, fn) {
      const set = this.listeners.get(event);
      if (set) set.delete(fn);
    }

    emit(event, data) {
      const set = this.listeners.get(event);
      if (set) {
        for (const fn of set) {
          try { fn(data); } catch (e) { console.error('[OBSClient listener]', event, e); }
        }
      }
    }

    connect({ host, port = 4455, password = '', useProxy = false, timeoutMs = 7000 }) {
      this.disconnect();
      this.connectionConfig = { host, port, password, useProxy };

      let url;
      if (useProxy) {
        const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
        url = `${proto}//${location.host}/api/ws-proxy?host=${encodeURIComponent(host)}&port=${encodeURIComponent(port)}`;
      } else {
        url = `ws://${host}:${port}`;
      }

      return new Promise((resolve, reject) => {
        let settled = false;
        const timer = setTimeout(() => {
          if (settled) return;
          settled = true;
          this.disconnect();
          reject(new Error(`Connection timed out (${host}:${port}). Make sure OBS WebSocket Server is enabled.`));
        }, timeoutMs);

        let ws;
        try {
          ws = new WebSocket(url);
        } catch (err) {
          clearTimeout(timer);
          return reject(err);
        }
        this.ws = ws;

        ws.onopen = () => {
          this.connected = true;
        };

        ws.onmessage = (event) => {
          let msg;
          try { msg = JSON.parse(event.data); } catch (_) { return; }

          // Opcode 0: Hello
          if (msg.op === 0 && msg.d) {
            this.serverInfo = {
              host,
              port,
              obsStudioVersion: msg.d.obsStudioVersion || 'Unknown',
              obsWebSocketVersion: msg.d.obsWebSocketVersion || '5.x',
              rpcVersion: msg.d.rpcVersion || 1,
              authRequired: Boolean(msg.d.authentication),
            };
            const identifyPayload = {
              rpcVersion: 1,
              eventSubscriptions: EVENT_SUBS,
            };
            if (msg.d.authentication) {
              if (!password) {
                clearTimeout(timer);
                if (!settled) {
                  settled = true;
                  this.disconnect();
                  const authErr = new Error('Password required for this OBS WebSocket server.');
                  authErr.code = 'AUTH_REQUIRED';
                  reject(authErr);
                }
                return;
              }
              identifyPayload.authentication = computeAuthResponse(
                password,
                msg.d.authentication.salt,
                msg.d.authentication.challenge
              );
            }
            ws.send(JSON.stringify({ op: 1, d: identifyPayload }));
            return;
          }

          // Opcode 2: Identified
          if (msg.op === 2) {
            this.identified = true;
            clearTimeout(timer);
            if (!settled) {
              settled = true;
              this.emit('ConnectionOpened', this.serverInfo);
              resolve(this.serverInfo);
            }
            return;
          }

          // Opcode 5: Event
          if (msg.op === 5 && msg.d) {
            this.emit(msg.d.eventType, msg.d.eventData || {});
            this.emit('*', { eventType: msg.d.eventType, eventData: msg.d.eventData || {} });
            return;
          }

          // Opcode 7: RequestResponse
          if (msg.op === 7 && msg.d) {
            const p = this.pending.get(msg.d.requestId);
            if (p) {
              clearTimeout(p.timeout);
              this.pending.delete(msg.d.requestId);
              if (msg.d.requestStatus?.result) {
                p.resolve(msg.d.responseData || {});
              } else {
                const err = new Error(
                  msg.d.requestStatus?.comment ||
                  `OBS error ${msg.d.requestStatus?.code || ''} on ${msg.d.requestType}`
                );
                err.code = msg.d.requestStatus?.code;
                p.reject(err);
              }
            }
          }
        };

        ws.onerror = () => {
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            reject(new Error(`Unable to reach OBS at ${host}:${port}`));
          }
        };

        ws.onclose = (ev) => {
          const wasIdentified = this.identified;
          this.connected = false;
          this.identified = false;
          this.rejectAllPending('Connection closed');
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            const reason =
              ev.code === 4009
                ? 'Authentication failed — check your OBS WebSocket password.'
                : ev.reason || `Disconnected (code ${ev.code})`;
            const err = new Error(reason);
            if (ev.code === 4009) err.code = 'AUTH_FAILED';
            reject(err);
          } else if (wasIdentified) {
            this.emit('ConnectionClosed', { code: ev.code, reason: ev.reason });
          }
        };
      });
    }

    rejectAllPending(reason) {
      for (const [, p] of this.pending) {
        clearTimeout(p.timeout);
        p.reject(new Error(reason));
      }
      this.pending.clear();
    }

    disconnect() {
      if (this.ws) {
        try { this.ws.onclose = null; this.ws.close(1000, 'Client disconnect'); } catch (_) {}
        this.ws = null;
      }
      this.connected = false;
      this.identified = false;
      this.rejectAllPending('Disconnected');
    }

    call(requestType, requestData = undefined, timeoutMs = 8000) {
      if (!this.ws || this.ws.readyState !== WebSocket.OPEN || !this.identified) {
        return Promise.reject(new Error('Not connected to OBS'));
      }
      const requestId = `req_${++this.reqCounter}`;
      return new Promise((resolve, reject) => {
        const timeout = setTimeout(() => {
          this.pending.delete(requestId);
          reject(new Error(`Request timeout: ${requestType}`));
        }, timeoutMs);
        this.pending.set(requestId, { resolve, reject, timeout });
        const d = { requestType, requestId };
        if (requestData !== undefined) d.requestData = requestData;
        this.ws.send(JSON.stringify({ op: 6, d }));
      });
    }
  }

  global.OBSClient = OBSClient;
  global.obsSha256Base64 = sha256Base64;
})(window);
