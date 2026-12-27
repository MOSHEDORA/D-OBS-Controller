/**
 * OBS Server Auto-Detection & Saved Hosts Manager
 * Uses companion server /api/discover (mDNS + LAN TCP scan + WS Hello probe)
 * with graceful browser-only fallback when running standalone.
 */
(function (global) {
  'use strict';

  const STORAGE_KEY = 'd_obs_controller_saved_servers_v1';

  class OBSDiscovery {
    constructor() {
      this.companionInfo = null;
      this.companionBaseUrl = '';
    }

    async detectCompanion(customUrl = '') {
      const candidates = [];
      if (customUrl) candidates.push(customUrl.replace(/\/+$/, ''));
      if (location.protocol.startsWith('http')) candidates.push(location.origin);

      for (const base of candidates) {
        try {
          const ctrl = new AbortController();
          const t = setTimeout(() => ctrl.abort(), 1600);
          const res = await fetch(`${base}/api/info`, { signal: ctrl.signal });
          clearTimeout(t);
          if (res.ok) {
            const info = await res.json();
            if (info && info.ok && info.service?.startsWith('d-obs-controller')) {
              this.companionInfo = info;
              this.companionBaseUrl = base;
              return info;
            }
          }
        } catch (_) {}
      }
      this.companionInfo = null;
      this.companionBaseUrl = '';
      return null;
    }

    async scan({ port = 4455, subnet = '' } = {}) {
      // Strategy 1: Real LAN scan via companion server (mDNS + TCP /24 + WS Hello probe)
      if (this.companionBaseUrl) {
        const qs = new URLSearchParams({ port: String(port) });
        if (subnet.trim()) qs.set('subnet', subnet.trim());
        const res = await fetch(`${this.companionBaseUrl}/api/discover?${qs.toString()}`);
        if (!res.ok) throw new Error('Companion LAN scan failed');
        const data = await res.json();
        return {
          mode: 'companion',
          servers: data.servers || [],
          scannedSubnets: data.scannedSubnets || [],
          scannedHosts: data.scannedHosts || 0,
          durationMs: data.durationMs || 0,
        };
      }

      // Strategy 2: Browser-only fallback probe (localhost + saved servers + optional subnet quick check)
      const started = Date.now();
      const targets = new Set(['127.0.0.1', 'localhost']);
      for (const s of this.getSavedServers()) targets.add(s.host);

      if (subnet && /^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(subnet.trim())) {
        const prefix = subnet.trim();
        for (let i = 1; i <= 254; i++) targets.add(`${prefix}.${i}`);
      }

      const found = [];
      const list = [...targets];
      let idx = 0;
      const concurrency = list.length > 10 ? 24 : list.length;

      const workers = Array.from({ length: concurrency }, async () => {
        while (idx < list.length) {
          const host = list[idx++];
          const info = await this._browserWsProbe(host, port, 550);
          if (info) found.push(info);
        }
      });
      await Promise.all(workers);

      return {
        mode: 'browser',
        servers: found,
        scannedSubnets: subnet ? [`${subnet}.0/24`] : ['localhost + saved'],
        scannedHosts: list.length,
        durationMs: Date.now() - started,
      };
    }

    _browserWsProbe(host, port, timeoutMs = 600) {
      return new Promise((resolve) => {
        const t0 = Date.now();
        let ws;
        let done = false;
        const finish = (val) => {
          if (done) return;
          done = true;
          clearTimeout(timer);
          try { ws?.close(); } catch (_) {}
          resolve(val);
        };
        const timer = setTimeout(() => finish(null), timeoutMs);
        try {
          ws = new WebSocket(`ws://${host}:${port}`);
        } catch (_) {
          return finish(null);
        }
        ws.onmessage = (ev) => {
          try {
            const msg = JSON.parse(ev.data);
            if (msg.op === 0 && msg.d) {
              finish({
                host,
                port,
                name: host,
                hostname: host,
                latencyMs: Date.now() - t0,
                obsStudioVersion: msg.d.obsStudioVersion || 'Unknown',
                obsWebSocketVersion: msg.d.obsWebSocketVersion || '5.x',
                authRequired: Boolean(msg.d.authentication),
                discoveryMethod: 'Direct Probe',
              });
              return;
            }
          } catch (_) {}
          finish(null);
        };
        ws.onerror = () => finish(null);
        ws.onclose = () => finish(null);
      });
    }

    getSavedServers() {
      try {
        const raw = localStorage.getItem(STORAGE_KEY);
        if (raw) {
          const arr = JSON.parse(raw);
          if (Array.isArray(arr)) return arr;
        }
      } catch (_) {}
      return [];
    }

    saveServer(server) {
      const list = this.getSavedServers().filter(
        (s) => !(s.host === server.host && Number(s.port) === Number(server.port))
      );
      list.unshift({
        host: server.host,
        port: Number(server.port) || 4455,
        name: server.name || server.host,
        password: server.password || '',
        useProxy: Boolean(server.useProxy),
        lastConnected: new Date().toISOString(),
        obsStudioVersion: server.obsStudioVersion || '',
      });
      localStorage.setItem(STORAGE_KEY, JSON.stringify(list.slice(0, 12)));
      return list;
    }

    removeSavedServer(host, port) {
      const list = this.getSavedServers().filter(
        (s) => !(s.host === host && Number(s.port) === Number(port))
      );
      localStorage.setItem(STORAGE_KEY, JSON.stringify(list));
      return list;
    }
  }

  global.OBSDiscovery = OBSDiscovery;
})(window);
