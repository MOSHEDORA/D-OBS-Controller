/**
 * Full-Fidelity OBS Studio Demo Simulator
 * Implements the exact OBSClient v5 request/event interface with live animated
 * 16:9 canvas previews, realistic VU meters, filters, media scrubbing, and uploads.
 */
(function (global) {
  'use strict';

  function dbToMul(db) {
    if (db <= -60) return 0;
    return Math.pow(10, db / 20);
  }

  function mulToDb(mul) {
    if (mul <= 0.0001) return -60;
    return 20 * Math.log10(mul);
  }

  function abgrToCss(abgr) {
    const r = abgr & 0xff;
    const g = (abgr >> 8) & 0xff;
    const b = (abgr >> 16) & 0xff;
    const a = ((abgr >> 24) & 0xff) / 255;
    return `rgba(${r}, ${g}, ${b}, ${a || 1})`;
  }

  class DemoOBSClient {
    constructor() {
      this.isDemo = true;
      this.connected = false;
      this.identified = false;
      this.listeners = new Map();
      this._timer = null;
      this._meterTimer = null;
      this._imageCache = new Map();
      this._canvas = document.createElement('canvas');
      this._canvas.width = 640;
      this._canvas.height = 360;
      this._ctx = this._canvas.getContext('2d');
      this._tick = 0;

      this._initState();
      this._preloadImage('/assets/demo-studio-cam.jpg');
      this._preloadImage('/assets/demo-gameplay.jpg');
    }

    _preloadImage(src) {
      if (!src || this._imageCache.has(src)) return this._imageCache.get(src);
      const img = new Image();
      img.crossOrigin = 'anonymous';
      img.src = src;
      this._imageCache.set(src, img);
      return img;
    }

    _initState() {
      this.studioMode = false;
      this.currentProgramScene = 'Main Camera';
      this.currentPreviewScene = 'Gameplay';
      this.currentTransition = 'Fade';
      this.transitionDuration = 300;
      this.transitions = ['Cut', 'Fade', 'Swipe', 'Slide', 'Stinger'];
      this.currentProfile = '1080p60 Broadcast';
      this.profiles = ['1080p60 Broadcast', '720p30 Mobile', 'Local 4K Record'];
      this.currentCollection = 'Studio Default';
      this.collections = ['Studio Default', 'Podcast Multi-Cam', 'Event Keynote'];

      this.streaming = false;
      this.streamDuration = 0;
      this.streamBytes = 0;
      this.recording = false;
      this.recordPaused = false;
      this.recordDuration = 0;
      this.recordBytes = 0;
      this.virtualCam = false;
      this.replayBuffer = true;
      this.lastReplayPath = '';

      this._nextItemId = 100;

      this.scenes = [
        'Starting Soon',
        'Main Camera',
        'Gameplay',
        'Screen Share + Cam',
        'Intermission',
        'Ending',
      ];

      this.inputs = {
        'Desktop Audio': {
          inputKind: 'pulse_output_capture',
          volumeDb: -3.5,
          muted: false,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_NONE',
          tracks: { 1: true, 2: true, 3: false, 4: false, 5: false, 6: false },
          settings: { device_id: 'default' },
          filters: [
            { filterName: 'Limiter', filterKind: 'limiter_filter', filterEnabled: true, filterSettings: { threshold: -2.0, release_time: 60 } },
            { filterName: 'Ducking Comp', filterKind: 'compressor_filter', filterEnabled: false, filterSettings: { ratio: 4, threshold: -18 } },
          ],
        },
        'Studio Mic (Shure)': {
          inputKind: 'pulse_input_capture',
          volumeDb: 0.0,
          muted: false,
          syncOffset: -12,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_MONITOR_ONLY',
          tracks: { 1: true, 2: false, 3: true, 4: false, 5: false, 6: false },
          settings: { device_id: 'usb_shure_sm7b' },
          filters: [
            { filterName: 'Noise Suppression', filterKind: 'noise_suppress_filter_v2', filterEnabled: true, filterSettings: { method: 'rnnoise' } },
            { filterName: 'Vocal Compressor', filterKind: 'compressor_filter', filterEnabled: true, filterSettings: { ratio: 3.5, threshold: -16, output_gain: 2.5 } },
            { filterName: 'Expander / Gate', filterKind: 'noise_gate_filter', filterEnabled: true, filterSettings: { close_threshold: -38, open_threshold: -32 } },
          ],
        },
        'Guest Audio': {
          inputKind: 'wasapi_process_output_capture',
          volumeDb: -6.0,
          muted: true,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT',
          tracks: { 1: true, 2: false, 3: false, 4: true, 5: false, 6: false },
          settings: {},
          filters: [],
        },
        'Intro Loop.mp4': {
          inputKind: 'ffmpeg_source',
          volumeDb: -10.0,
          muted: false,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT',
          tracks: { 1: true, 2: true, 3: false, 4: false, 5: false, 6: false },
          settings: { local_file: '/media/intro-loop.mp4', is_local_file: true, looping: true, restart_on_activate: true },
          filters: [],
          media: { state: 'OBS_MEDIA_STATE_PLAYING', cursor: 14200, duration: 45000 },
        },
        'Sponsor Reel.mp4': {
          inputKind: 'ffmpeg_source',
          volumeDb: -8.0,
          muted: false,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_NONE',
          tracks: { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false },
          settings: { local_file: '/media/sponsor-reel.mp4', is_local_file: true, looping: false, restart_on_activate: true },
          filters: [],
          media: { state: 'OBS_MEDIA_STATE_PAUSED', cursor: 8500, duration: 30000 },
        },
        'Studio Camera': {
          inputKind: 'v4l2_input',
          volumeDb: 0,
          muted: true,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_NONE',
          tracks: { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false },
          settings: { src: '/assets/demo-studio-cam.jpg' },
          filters: [
            { filterName: 'Color Correction', filterKind: 'color_filter_v2', filterEnabled: true, filterSettings: { brightness: 0.02, contrast: 0.08, saturation: 0.05 } },
            { filterName: 'Sharpen', filterKind: 'sharpness_filter_v2', filterEnabled: false, filterSettings: { sharpness: 0.12 } },
          ],
        },
        'Game Capture': {
          inputKind: 'game_capture',
          volumeDb: -4.0,
          muted: false,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_NONE',
          tracks: { 1: true, 2: true, 3: false, 4: false, 5: false, 6: false },
          settings: { src: '/assets/demo-gameplay.jpg' },
          filters: [],
        },
        'Lower Third Overlay': {
          inputKind: 'browser_source',
          volumeDb: 0,
          muted: true,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_NONE',
          tracks: { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false },
          settings: { url: 'http://localhost:8080/overlays/lower-third', width: 1920, height: 1080 },
          filters: [],
        },
        'Title Text': {
          inputKind: 'text_ft2_source_v2',
          volumeDb: 0,
          muted: true,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_NONE',
          tracks: { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false },
          settings: { text: 'LIVE STUDIO SESSION', color: 0xfff5f5f5 },
          filters: [],
        },
        'Stream Alert Box': {
          inputKind: 'browser_source',
          volumeDb: -6,
          muted: false,
          syncOffset: 0,
          balance: 0.5,
          monitorType: 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT',
          tracks: { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false },
          settings: { url: 'https://alerts.example.local/widget', width: 800, height: 600 },
          filters: [],
        },
      };

      this.sceneItems = {
        'Starting Soon': [
          this._makeItem('Intro Loop.mp4', 'ffmpeg_source', true, false),
          this._makeItem('Title Text', 'text_ft2_source_v2', true, false),
          this._makeItem('Stream Alert Box', 'browser_source', true, true),
        ],
        'Main Camera': [
          this._makeItem('Studio Camera', 'v4l2_input', true, true),
          this._makeItem('Lower Third Overlay', 'browser_source', true, false),
          this._makeItem('Studio Mic (Shure)', 'pulse_input_capture', true, false),
          this._makeItem('Desktop Audio', 'pulse_output_capture', true, false),
        ],
        'Gameplay': [
          this._makeItem('Game Capture', 'game_capture', true, true),
          this._makeItem('Studio Camera', 'v4l2_input', true, false, { positionX: 1460, positionY: 790, scaleX: 0.22, scaleY: 0.22 }),
          this._makeItem('Stream Alert Box', 'browser_source', true, false),
          this._makeItem('Sponsor Reel.mp4', 'ffmpeg_source', false, false),
        ],
        'Screen Share + Cam': [
          this._makeItem('Lower Third Overlay', 'browser_source', true, false),
          this._makeItem('Studio Camera', 'v4l2_input', true, false, { positionX: 1480, positionY: 760, scaleX: 0.21, scaleY: 0.21 }),
          this._makeItem('Desktop Audio', 'pulse_output_capture', true, false),
          this._makeItem('Studio Mic (Shure)', 'pulse_input_capture', true, false),
        ],
        'Intermission': [
          this._makeItem('Sponsor Reel.mp4', 'ffmpeg_source', true, false),
          this._makeItem('Title Text', 'text_ft2_source_v2', true, false),
          this._makeItem('Guest Audio', 'wasapi_process_output_capture', true, false),
        ],
        'Ending': [
          this._makeItem('Intro Loop.mp4', 'ffmpeg_source', true, false),
          this._makeItem('Title Text', 'text_ft2_source_v2', true, false),
        ],
      };

      this.hotkeys = [
        'OBSBasic.StartStreaming',
        'OBSBasic.StopStreaming',
        'OBSBasic.StartRecording',
        'OBSBasic.StopRecording',
        'OBSBasic.SaveReplay',
        'OBSBasic.Screenshot',
        'OBSBasic.SelectedSourceScreenshot',
        'libobs.mute_mic',
        'libobs.unmute_mic',
        'OBSBasic.Transition',
      ];
    }

    _makeItem(sourceName, inputKind, enabled = true, locked = false, transform = {}) {
      return {
        sceneItemId: this._nextItemId++,
        sourceName,
        inputKind,
        sceneItemEnabled: enabled,
        sceneItemLocked: locked,
        sceneItemBlendMode: 'OBS_BLEND_NORMAL',
        sceneItemTransform: {
          sourceWidth: 1920,
          sourceHeight: 1080,
          positionX: 0,
          positionY: 0,
          scaleX: 1,
          scaleY: 1,
          rotation: 0,
          cropTop: 0,
          cropBottom: 0,
          cropLeft: 0,
          cropRight: 0,
          alignment: 5,
          boundsType: 'OBS_BOUNDS_NONE',
          ...transform,
        },
      };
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
          try { fn(data); } catch (_) {}
        }
      }
    }

    async connect() {
      this.connected = true;
      this.identified = true;
      this.serverInfo = {
        host: 'demo.local',
        port: 4455,
        obsStudioVersion: '31.0.2 (Demo)',
        obsWebSocketVersion: '5.5.3',
        rpcVersion: 1,
        authRequired: false,
        isDemo: true,
      };
      this._startSimulation();
      this.emit('ConnectionOpened', this.serverInfo);
      return this.serverInfo;
    }

    disconnect() {
      this.connected = false;
      this.identified = false;
      clearInterval(this._timer);
      clearInterval(this._meterTimer);
      this._timer = null;
      this._meterTimer = null;
    }

    _startSimulation() {
      clearInterval(this._timer);
      clearInterval(this._meterTimer);

      this._timer = setInterval(() => {
        this._tick++;
        if (this.streaming) {
          this.streamDuration += 1000;
          this.streamBytes += 760000 + Math.floor(Math.random() * 80000);
        }
        if (this.recording && !this.recordPaused) {
          this.recordDuration += 1000;
          this.recordBytes += 1850000 + Math.floor(Math.random() * 200000);
        }
        for (const inp of Object.values(this.inputs)) {
          if (inp.media && inp.media.state === 'OBS_MEDIA_STATE_PLAYING') {
            inp.media.cursor += 1000;
            if (inp.media.cursor >= inp.media.duration) {
              inp.media.cursor = inp.settings.looping ? 0 : inp.media.duration;
              if (!inp.settings.looping) inp.media.state = 'OBS_MEDIA_STATE_ENDED';
            }
          }
        }
      }, 1000);

      // Realistic live VU meter events (~12 Hz)
      this._meterTimer = setInterval(() => {
        const meterInputs = [];
        for (const [name, inp] of Object.entries(this.inputs)) {
          if (['v4l2_input', 'text_ft2_source_v2', 'image_source', 'color_source_v3'].includes(inp.inputKind)) {
            continue;
          }
          const isMuted = inp.muted;
          const activeMedia = !inp.media || inp.media.state === 'OBS_MEDIA_STATE_PLAYING';
          let base = 0;
          if (!isMuted && activeMedia) {
            if (name.includes('Mic')) {
              const cadence = Math.max(0, Math.sin(Date.now() / 320) * 0.6 + Math.sin(Date.now() / 137) * 0.35);
              base = 0.08 + cadence * 0.68;
            } else if (name.includes('Desktop')) {
              base = 0.16 + Math.abs(Math.sin(Date.now() / 240)) * 0.42;
            } else if (name.includes('Intro') || name.includes('Sponsor')) {
              base = 0.25 + Math.abs(Math.cos(Date.now() / 190)) * 0.35;
            } else {
              base = Math.random() > 0.85 ? 0.22 : 0.02;
            }
          }
          const gain = dbToMul(inp.volumeDb);
          const L = Math.min(1, base * gain * (0.9 + Math.random() * 0.18));
          const R = Math.min(1, base * gain * (0.88 + Math.random() * 0.22));
          meterInputs.push({
            inputName: name,
            inputLevelsMul: [
              [L * 0.72, L, base * 0.9],
              [R * 0.72, R, base * 0.9],
            ],
          });
        }
        this.emit('InputVolumeMeters', { inputs: meterInputs });
      }, 90);
    }

    _renderSceneFrame(sceneName, width = 640, height = 360) {
      if (this._canvas.width !== width || this._canvas.height !== height) {
        this._canvas.width = width;
        this._canvas.height = height;
      }
      const ctx = this._ctx;
      const now = Date.now();
      ctx.fillStyle = '#0e1014';
      ctx.fillRect(0, 0, width, height);

      const items = this.sceneItems[sceneName] || [];
      const drawnCustom = [];

      // Base background per scene
      if (sceneName === 'Main Camera') {
        const cam = this._imageCache.get('/assets/demo-studio-cam.jpg');
        if (cam && cam.complete && cam.naturalWidth > 0) {
          ctx.drawImage(cam, 0, 0, width, height);
          const grad = ctx.createLinearGradient(0, height * 0.65, 0, height);
          grad.addColorStop(0, 'rgba(0,0,0,0)');
          grad.addColorStop(1, 'rgba(10,12,16,0.72)');
          ctx.fillStyle = grad;
          ctx.fillRect(0, height * 0.65, width, height * 0.35);
        }
      } else if (sceneName === 'Gameplay') {
        const game = this._imageCache.get('/assets/demo-gameplay.jpg');
        if (game && game.complete && game.naturalWidth > 0) {
          const driftX = Math.sin(now / 3600) * 8;
          ctx.drawImage(game, driftX - 8, 0, width + 16, height);
        }
        // PiP Studio Cam if enabled
        const camItem = items.find((i) => i.sourceName === 'Studio Camera');
        if (camItem && camItem.sceneItemEnabled) {
          const cam = this._imageCache.get('/assets/demo-studio-cam.jpg');
          const pw = Math.round(width * 0.24);
          const ph = Math.round(height * 0.24);
          const px = width - pw - 16;
          const py = height - ph - 16;
          ctx.save();
          ctx.fillStyle = '#181a1f';
          ctx.fillRect(px - 2, py - 2, pw + 4, ph + 4);
          if (cam && cam.complete && cam.naturalWidth > 0) {
            ctx.drawImage(cam, px, py, pw, ph);
          }
          ctx.strokeStyle = 'rgba(255,255,255,0.22)';
          ctx.lineWidth = 2;
          ctx.strokeRect(px, py, pw, ph);
          ctx.restore();
        }
      } else if (sceneName === 'Screen Share + Cam') {
        // Clean mock studio editor/browser window
        ctx.fillStyle = '#191c22';
        ctx.fillRect(0, 0, width, height);
        ctx.fillStyle = '#252932';
        ctx.fillRect(24, 22, width - 48, height - 44);
        ctx.fillStyle = '#323742';
        ctx.fillRect(24, 22, width - 48, 28);
        ['#d9534f', '#e0a943', '#49a86b'].forEach((col, i) => {
          ctx.fillStyle = col;
          ctx.beginPath();
          ctx.arc(42 + i * 16, 36, 4.5, 0, Math.PI * 2);
          ctx.fill();
        });
        ctx.fillStyle = '#9aa3b2';
        ctx.font = '12px monospace';
        ctx.fillText('OBS Studio Scene Composition — Live Feed', 98, 40);
        // Content bars
        for (let r = 0; r < 9; r++) {
          ctx.fillStyle = r % 3 === 0 ? '#3a6eb5' : '#3a3f4b';
          const barW = 140 + ((r * 73 + Math.floor(now / 1200) * 19) % 290);
          ctx.fillRect(46, 72 + r * 26, barW, 10);
        }
        const camItem = items.find((i) => i.sourceName === 'Studio Camera');
        if (camItem && camItem.sceneItemEnabled) {
          const cam = this._imageCache.get('/assets/demo-studio-cam.jpg');
          const pw = Math.round(width * 0.25);
          const ph = Math.round(height * 0.25);
          const px = width - pw - 36;
          const py = height - ph - 34;
          if (cam && cam.complete && cam.naturalWidth > 0) ctx.drawImage(cam, px, py, pw, ph);
          ctx.strokeStyle = 'rgba(255,255,255,0.28)';
          ctx.lineWidth = 2;
          ctx.strokeRect(px, py, pw, ph);
        }
      } else {
        // Starting Soon / Intermission / Ending broadcast slate
        const bg = ctx.createLinearGradient(0, 0, width, height);
        bg.addColorStop(0, '#181a1f');
        bg.addColorStop(1, '#252b36');
        ctx.fillStyle = bg;
        ctx.fillRect(0, 0, width, height);

        // Subtle animated equalizer bars
        const barCount = 24;
        for (let i = 0; i < barCount; i++) {
          const h = 14 + Math.abs(Math.sin(now / 260 + i * 0.52)) * 52;
          ctx.fillStyle = 'rgba(46, 102, 184, 0.35)';
          ctx.fillRect(100 + i * 18.5, height - 42 - h, 11, h);
        }

        ctx.fillStyle = '#eaecef';
        ctx.font = 'bold 34px Inter, system-ui, sans-serif';
        ctx.textAlign = 'center';
        const heading =
          sceneName === 'Starting Soon' ? 'STARTING SOON' :
          sceneName === 'Intermission' ? 'BE RIGHT BACK' :
          sceneName === 'Ending' ? 'THANKS FOR WATCHING' :
          sceneName.toUpperCase();
        ctx.fillText(heading, width / 2, height / 2 - 10);

        ctx.fillStyle = '#9aa0aa';
        ctx.font = '15px Inter, system-ui, sans-serif';
        const sub =
          sceneName === 'Starting Soon'
            ? `Live in 00:${String(Math.max(0, 59 - (this._tick % 60))).padStart(2, '0')} · Audio Check Active`
            : sceneName === 'Intermission'
              ? 'Sponsor Reel Playing · Returning Shortly'
              : sceneName === 'Ending'
                ? 'Stream Complete · VOD Saved Locally'
                : 'Custom OBS Scene';
        ctx.fillText(sub, width / 2, height / 2 + 22);
        ctx.textAlign = 'left';
      }

      // Render any user-added images, color sources, text overlays, or media items
      for (const item of items) {
        if (!item.sceneItemEnabled) continue;
        const inp = this.inputs[item.sourceName];
        if (!inp) continue;
        if (inp.inputKind === 'image_source' && (inp.settings.file || inp.settings.previewUrl)) {
          const src = inp.settings.previewUrl || inp.settings.file;
          if (src && (src.startsWith('http') || src.startsWith('blob:') || src.startsWith('data:') || src.startsWith('/'))) {
            const im = this._preloadImage(src);
            if (im && im.complete && im.naturalWidth > 0) {
              const s = item.sceneItemTransform.scaleX || 0.35;
              const drawW = Math.min(width, Math.round(width * Math.min(1, s)));
              const drawH = Math.round(drawW * (im.naturalHeight / im.naturalWidth));
              const x = Math.round((width - drawW) / 2);
              const y = Math.round((height - drawH) / 2);
              ctx.drawImage(im, x, y, drawW, drawH);
              drawnCustom.push(item.sourceName);
            }
          }
        } else if (inp.inputKind === 'color_source_v3' || inp.inputKind === 'color_source_v2') {
          ctx.fillStyle = abgrToCss(inp.settings.color ?? 0xffb8662e);
          ctx.globalAlpha = 0.38;
          ctx.fillRect(0, 0, width, height);
          ctx.globalAlpha = 1;
        } else if (inp.inputKind.startsWith('text_') && sceneName !== 'Starting Soon' && sceneName !== 'Intermission' && sceneName !== 'Ending') {
          ctx.save();
          ctx.fillStyle = 'rgba(20, 22, 27, 0.78)';
          ctx.fillRect(20, height - 62, Math.min(width - 40, 380), 42);
          ctx.fillStyle = abgrToCss(inp.settings.color ?? 0xffffffff);
          ctx.font = '600 18px Inter, system-ui, sans-serif';
          ctx.fillText(inp.settings.text || item.sourceName, 34, height - 35);
          ctx.restore();
        } else if (item.sourceName === 'Lower Third Overlay' && sceneName === 'Main Camera') {
          ctx.save();
          ctx.fillStyle = 'rgba(23, 25, 29, 0.84)';
          ctx.fillRect(22, height - 68, 290, 48);
          ctx.fillStyle = '#2e66b8';
          ctx.fillRect(22, height - 68, 4, 48);
          ctx.fillStyle = '#eaecef';
          ctx.font = 'bold 14px Inter, system-ui, sans-serif';
          ctx.fillText('LIVE STUDIO DESK', 36, height - 47);
          ctx.fillStyle = '#9aa0aa';
          ctx.font = '11px Inter, system-ui, sans-serif';
          ctx.fillText('Demo Feed · 1080p60 · Shure SM7B', 36, height - 30);
          ctx.restore();
        } else if (inp.inputKind === 'ffmpeg_source' && inp.settings._addedByUser) {
          ctx.save();
          ctx.fillStyle = 'rgba(18, 20, 24, 0.88)';
          ctx.fillRect(width - 210, 18, 192, 66);
          ctx.strokeStyle = '#2e66b8';
          ctx.lineWidth = 1.5;
          ctx.strokeRect(width - 210, 18, 192, 66);
          ctx.fillStyle = '#eaecef';
          ctx.font = '600 12px Inter, system-ui, sans-serif';
          ctx.fillText('▶ MEDIA PLAYING', width - 196, 40);
          ctx.fillStyle = '#9aa0aa';
          ctx.font = '11px monospace';
          ctx.fillText(item.sourceName.slice(0, 22), width - 196, 62);
          ctx.restore();
        }
      }

      // Subtle corner frame marker
      ctx.fillStyle = 'rgba(0,0,0,0.48)';
      ctx.fillRect(10, 10, 148, 22);
      ctx.fillStyle = '#d4d8de';
      ctx.font = '600 11px Inter, system-ui, sans-serif';
      ctx.fillText(sceneName, 18, 25);

      return this._canvas.toDataURL('image/jpeg', 0.78);
    }

    async call(requestType, data = {}) {
      switch (requestType) {
        case 'GetVersion':
          return {
            obsVersion: '31.0.2 (Demo)',
            obsWebSocketVersion: '5.5.3',
            rpcVersion: 1,
            platform: 'demo',
            supportedImageFormats: ['png', 'jpg', 'webp'],
          };

        case 'GetInputKindList':
          return {
            inputKinds: [
              'image_source', 'ffmpeg_source', 'browser_source', 'color_source_v3',
              'text_ft2_source_v2', 'v4l2_input', 'display_capture', 'window_capture',
              'pulse_input_capture', 'pulse_output_capture',
            ],
          };

        case 'GetStats':
          return {
            cpuUsage: 14.2 + (Math.sin(Date.now() / 1700) * 3.1 + Math.random() * 1.4),
            memoryUsage: 642.4,
            availableDiskSpace: 184320.5,
            activeFps: 59.94,
            averageFrameRenderTime: 3.4 + Math.random() * 0.8,
            renderSkippedFrames: this.streaming ? 2 : 0,
            renderTotalFrames: 18400 + this._tick * 60,
            outputSkippedFrames: this.streaming ? 4 : 0,
            outputTotalFrames: this.streaming ? Math.floor(this.streamDuration / 16.6) : 0,
          };

        case 'GetStudioModeEnabled':
          return { studioModeEnabled: this.studioMode };

        case 'SetStudioModeEnabled':
          this.studioMode = Boolean(data.studioModeEnabled);
          this.emit('StudioModeStateChanged', { studioModeEnabled: this.studioMode });
          return {};

        case 'GetSceneList':
          return {
            currentProgramSceneName: this.currentProgramScene,
            currentPreviewSceneName: this.currentPreviewScene,
            scenes: [...this.scenes].reverse().map((s, idx) => ({ sceneName: s, sceneIndex: idx })),
          };

        case 'SetCurrentProgramScene':
          if (this.scenes.includes(data.sceneName)) {
            this.currentProgramScene = data.sceneName;
            this.emit('CurrentProgramSceneChanged', { sceneName: data.sceneName });
          }
          return {};

        case 'SetCurrentPreviewScene':
          if (this.scenes.includes(data.sceneName)) {
            this.currentPreviewScene = data.sceneName;
            this.emit('CurrentPreviewSceneChanged', { sceneName: data.sceneName });
          }
          return {};

        case 'TriggerStudioModeTransition': {
          const prev = this.currentProgramScene;
          this.currentProgramScene = this.currentPreviewScene;
          this.currentPreviewScene = prev;
          this.emit('CurrentProgramSceneChanged', { sceneName: this.currentProgramScene });
          this.emit('CurrentPreviewSceneChanged', { sceneName: this.currentPreviewScene });
          return {};
        }

        case 'SetTBarPosition':
          if (data.position >= 0.99 && data.release) {
            return this.call('TriggerStudioModeTransition');
          }
          return {};

        case 'CreateScene':
          if (!this.scenes.includes(data.sceneName)) {
            this.scenes.push(data.sceneName);
            this.sceneItems[data.sceneName] = [];
            this.emit('SceneCreated', { sceneName: data.sceneName });
          }
          return {};

        case 'RemoveScene':
          if (this.scenes.length > 1) {
            this.scenes = this.scenes.filter((s) => s !== data.sceneName);
            delete this.sceneItems[data.sceneName];
            if (this.currentProgramScene === data.sceneName) this.currentProgramScene = this.scenes[0];
            this.emit('SceneRemoved', { sceneName: data.sceneName });
          }
          return {};

        case 'SetSceneName': {
          const idx = this.scenes.indexOf(data.sceneName);
          if (idx >= 0 && data.newSceneName) {
            this.scenes[idx] = data.newSceneName;
            this.sceneItems[data.newSceneName] = this.sceneItems[data.sceneName] || [];
            delete this.sceneItems[data.sceneName];
            if (this.currentProgramScene === data.sceneName) this.currentProgramScene = data.newSceneName;
            if (this.currentPreviewScene === data.sceneName) this.currentPreviewScene = data.newSceneName;
            this.emit('SceneNameChanged', data);
          }
          return {};
        }

        case 'GetSceneTransitionList':
          return {
            currentSceneTransitionName: this.currentTransition,
            currentSceneTransitionDuration: this.transitionDuration,
            transitions: this.transitions.map((t) => ({ transitionName: t, transitionKind: t.toLowerCase(), transitionFixed: t === 'Cut' })),
          };

        case 'SetCurrentSceneTransition':
          this.currentTransition = data.transitionName;
          this.emit('CurrentSceneTransitionChanged', { transitionName: data.transitionName });
          return {};

        case 'SetCurrentSceneTransitionDuration':
          this.transitionDuration = Number(data.transitionDuration) || 300;
          this.emit('CurrentSceneTransitionDurationChanged', { transitionDuration: this.transitionDuration });
          return {};

        case 'GetSceneItemList':
          return { sceneItems: [...(this.sceneItems[data.sceneName] || [])] };

        case 'SetSceneItemEnabled': {
          const item = (this.sceneItems[data.sceneName] || []).find((i) => i.sceneItemId === data.sceneItemId);
          if (item) {
            item.sceneItemEnabled = Boolean(data.sceneItemEnabled);
            this.emit('SceneItemEnableStateChanged', data);
          }
          return {};
        }

        case 'SetSceneItemLocked': {
          const item = (this.sceneItems[data.sceneName] || []).find((i) => i.sceneItemId === data.sceneItemId);
          if (item) {
            item.sceneItemLocked = Boolean(data.sceneItemLocked);
            this.emit('SceneItemLockStateChanged', data);
          }
          return {};
        }

        case 'SetSceneItemIndex': {
          const arr = this.sceneItems[data.sceneName] || [];
          const from = arr.findIndex((i) => i.sceneItemId === data.sceneItemId);
          if (from >= 0) {
            const [moved] = arr.splice(from, 1);
            arr.splice(Math.max(0, Math.min(arr.length, data.sceneItemIndex)), 0, moved);
            this.emit('SceneItemListReindexed', { sceneName: data.sceneName });
          }
          return {};
        }

        case 'RemoveSceneItem': {
          const arr = this.sceneItems[data.sceneName] || [];
          this.sceneItems[data.sceneName] = arr.filter((i) => i.sceneItemId !== data.sceneItemId);
          this.emit('SceneItemRemoved', data);
          return {};
        }

        case 'DuplicateSceneItem': {
          const arr = this.sceneItems[data.sceneName] || [];
          const orig = arr.find((i) => i.sceneItemId === data.sceneItemId);
          if (orig) {
            const copy = {
              ...orig,
              sceneItemId: this._nextItemId++,
              sceneItemTransform: { ...orig.sceneItemTransform },
            };
            arr.push(copy);
            this.emit('SceneItemCreated', { sceneName: data.sceneName, sceneItemId: copy.sceneItemId });
            return { sceneItemId: copy.sceneItemId };
          }
          return {};
        }

        case 'GetSceneItemTransform': {
          const item = (this.sceneItems[data.sceneName] || []).find((i) => i.sceneItemId === data.sceneItemId);
          return { sceneItemTransform: item ? { ...item.sceneItemTransform } : {} };
        }

        case 'SetSceneItemTransform': {
          const item = (this.sceneItems[data.sceneName] || []).find((i) => i.sceneItemId === data.sceneItemId);
          if (item && data.sceneItemTransform) {
            item.sceneItemTransform = { ...item.sceneItemTransform, ...data.sceneItemTransform };
            this.emit('SceneItemTransformChanged', data);
          }
          return {};
        }

        case 'GetSceneItemBlendMode': {
          const item = (this.sceneItems[data.sceneName] || []).find((i) => i.sceneItemId === data.sceneItemId);
          return { sceneItemBlendMode: item?.sceneItemBlendMode || 'OBS_BLEND_NORMAL' };
        }

        case 'SetSceneItemBlendMode': {
          const item = (this.sceneItems[data.sceneName] || []).find((i) => i.sceneItemId === data.sceneItemId);
          if (item) item.sceneItemBlendMode = data.sceneItemBlendMode;
          return {};
        }

        case 'CreateInput': {
          const name = data.inputName;
          const kind = data.inputKind || 'image_source';
          const settings = { ...(data.inputSettings || {}), _addedByUser: true };
          this.inputs[name] = {
            inputKind: kind,
            volumeDb: 0,
            muted: false,
            syncOffset: 0,
            balance: 0.5,
            monitorType: 'OBS_MONITORING_TYPE_NONE',
            tracks: { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false },
            settings,
            filters: [],
            ...(kind === 'ffmpeg_source' ? { media: { state: 'OBS_MEDIA_STATE_PLAYING', cursor: 0, duration: 45000 } } : {}),
          };
          if (!this.sceneItems[data.sceneName]) this.sceneItems[data.sceneName] = [];
          const item = this._makeItem(name, kind, data.sceneItemEnabled !== false, false, {
            scaleX: kind === 'image_source' ? 0.55 : 1,
            scaleY: kind === 'image_source' ? 0.55 : 1,
          });
          this.sceneItems[data.sceneName].push(item);
          this.emit('InputCreated', { inputName: name, inputKind: kind });
          this.emit('SceneItemCreated', { sceneName: data.sceneName, sceneItemId: item.sceneItemId, sourceName: name });
          return { sceneItemId: item.sceneItemId };
        }

        case 'GetInputList':
          return {
            inputs: Object.entries(this.inputs).map(([inputName, v]) => ({
              inputName,
              inputKind: v.inputKind,
              unversionedInputKind: v.inputKind,
            })),
          };

        case 'GetInputSettings': {
          const inp = this.inputs[data.inputName];
          return { inputKind: inp?.inputKind || '', inputSettings: { ...(inp?.settings || {}) } };
        }

        case 'SetInputSettings': {
          const inp = this.inputs[data.inputName];
          if (inp) {
            inp.settings = data.overlay ? { ...inp.settings, ...data.inputSettings } : { ...data.inputSettings };
          }
          return {};
        }

        case 'GetInputVolume': {
          const inp = this.inputs[data.inputName];
          const db = inp ? inp.volumeDb : 0;
          return { inputVolumeDb: db, inputVolumeMul: dbToMul(db) };
        }

        case 'SetInputVolume': {
          const inp = this.inputs[data.inputName];
          if (inp) {
            inp.volumeDb = data.inputVolumeDb !== undefined ? Number(data.inputVolumeDb) : mulToDb(Number(data.inputVolumeMul));
            this.emit('InputVolumeChanged', { inputName: data.inputName, inputVolumeDb: inp.volumeDb, inputVolumeMul: dbToMul(inp.volumeDb) });
          }
          return {};
        }

        case 'GetInputMute':
          return { inputMuted: Boolean(this.inputs[data.inputName]?.muted) };

        case 'SetInputMute':
          if (this.inputs[data.inputName]) {
            this.inputs[data.inputName].muted = Boolean(data.inputMuted);
            this.emit('InputMuteStateChanged', { inputName: data.inputName, inputMuted: Boolean(data.inputMuted) });
          }
          return {};

        case 'ToggleInputMute': {
          const inp = this.inputs[data.inputName];
          if (inp) {
            inp.muted = !inp.muted;
            this.emit('InputMuteStateChanged', { inputName: data.inputName, inputMuted: inp.muted });
            return { inputMuted: inp.muted };
          }
          return { inputMuted: false };
        }

        case 'GetInputAudioSyncOffset':
          return { inputAudioSyncOffset: this.inputs[data.inputName]?.syncOffset || 0 };

        case 'SetInputAudioSyncOffset':
          if (this.inputs[data.inputName]) this.inputs[data.inputName].syncOffset = Number(data.inputAudioSyncOffset) || 0;
          return {};

        case 'GetInputAudioBalance':
          return { inputAudioBalance: this.inputs[data.inputName]?.balance ?? 0.5 };

        case 'SetInputAudioBalance':
          if (this.inputs[data.inputName]) this.inputs[data.inputName].balance = Number(data.inputAudioBalance);
          return {};

        case 'GetInputAudioMonitorType':
          return { monitorType: this.inputs[data.inputName]?.monitorType || 'OBS_MONITORING_TYPE_NONE' };

        case 'SetInputAudioMonitorType':
          if (this.inputs[data.inputName]) this.inputs[data.inputName].monitorType = data.monitorType;
          return {};

        case 'GetInputAudioTracks':
          return { inputAudioTracks: { ...(this.inputs[data.inputName]?.tracks || { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false }) } };

        case 'SetInputAudioTracks':
          if (this.inputs[data.inputName]) this.inputs[data.inputName].tracks = { ...data.inputAudioTracks };
          return {};

        case 'GetSourceFilterList':
          return { filters: [...(this.inputs[data.sourceName]?.filters || [])] };

        case 'SetSourceFilterEnabled': {
          const fl = this.inputs[data.sourceName]?.filters?.find((f) => f.filterName === data.filterName);
          if (fl) {
            fl.filterEnabled = Boolean(data.filterEnabled);
            this.emit('SourceFilterEnableStateChanged', data);
          }
          return {};
        }

        case 'CreateSourceFilter': {
          const inp = this.inputs[data.sourceName];
          if (inp) {
            inp.filters.push({
              filterName: data.filterName,
              filterKind: data.filterKind,
              filterEnabled: true,
              filterSettings: data.filterSettings || {},
            });
          }
          return {};
        }

        case 'RemoveSourceFilter': {
          const inp = this.inputs[data.sourceName];
          if (inp) inp.filters = inp.filters.filter((f) => f.filterName !== data.filterName);
          return {};
        }

        case 'GetMediaInputStatus': {
          const m = this.inputs[data.inputName]?.media;
          return m
            ? { mediaState: m.state, mediaDuration: m.duration, mediaCursor: m.cursor }
            : { mediaState: 'OBS_MEDIA_STATE_NONE', mediaDuration: 0, mediaCursor: 0 };
        }

        case 'TriggerMediaInputAction': {
          const m = this.inputs[data.inputName]?.media;
          if (m) {
            if (data.mediaAction.endsWith('_PLAY')) m.state = 'OBS_MEDIA_STATE_PLAYING';
            else if (data.mediaAction.endsWith('_PAUSE')) m.state = 'OBS_MEDIA_STATE_PAUSED';
            else if (data.mediaAction.endsWith('_STOP')) { m.state = 'OBS_MEDIA_STATE_STOPPED'; m.cursor = 0; }
            else if (data.mediaAction.endsWith('_RESTART')) { m.state = 'OBS_MEDIA_STATE_PLAYING'; m.cursor = 0; }
          }
          return {};
        }

        case 'SetMediaInputCursor': {
          const m = this.inputs[data.inputName]?.media;
          if (m) m.cursor = Math.max(0, Math.min(m.duration, Number(data.mediaCursor) || 0));
          return {};
        }

        case 'GetStreamStatus':
          return {
            outputActive: this.streaming,
            outputDuration: this.streamDuration,
            outputBytes: this.streamBytes,
            outputSkippedFrames: this.streaming ? 4 : 0,
            outputTotalFrames: this.streaming ? Math.floor(this.streamDuration / 16.6) : 0,
            outputCongestion: this.streaming ? 0.02 : 0,
            outputReconnecting: false,
          };

        case 'StartStream':
          this.streaming = true; this.streamDuration = 0; this.streamBytes = 0;
          this.emit('StreamStateChanged', { outputActive: true, outputState: 'OBS_WEBSOCKET_OUTPUT_STARTED' });
          return {};

        case 'StopStream':
          this.streaming = false;
          this.streamDuration = 0;
          this.streamBytes = 0;
          this.emit('StreamStateChanged', { outputActive: false, outputState: 'OBS_WEBSOCKET_OUTPUT_STOPPED' });
          return {};

        case 'ToggleStream':
          return this.call(this.streaming ? 'StopStream' : 'StartStream');

        case 'GetRecordStatus':
          return {
            outputActive: this.recording,
            outputPaused: this.recordPaused,
            outputDuration: this.recordDuration,
            outputBytes: this.recordBytes,
          };

        case 'StartRecord':
          this.recording = true; this.recordPaused = false; this.recordDuration = 0; this.recordBytes = 0;
          this.emit('RecordStateChanged', { outputActive: true, outputState: 'OBS_WEBSOCKET_OUTPUT_STARTED' });
          return {};

        case 'StopRecord':
          this.recording = false;
          this.recordPaused = false;
          this.recordDuration = 0;
          this.recordBytes = 0;
          this.emit('RecordStateChanged', { outputActive: false, outputState: 'OBS_WEBSOCKET_OUTPUT_STOPPED', outputPath: '/Videos/obs-demo-recording.mkv' });
          return { outputPath: '/Videos/obs-demo-recording.mkv' };

        case 'ToggleRecord':
          return this.call(this.recording ? 'StopRecord' : 'StartRecord');

        case 'ToggleRecordPause':
          if (this.recording) {
            this.recordPaused = !this.recordPaused;
            this.emit('RecordStateChanged', {
              outputActive: true,
              outputState: this.recordPaused ? 'OBS_WEBSOCKET_OUTPUT_PAUSED' : 'OBS_WEBSOCKET_OUTPUT_RESUMED',
            });
          }
          return {};

        case 'SplitRecordFile':
          return {};

        case 'GetVirtualCamStatus':
          return { outputActive: this.virtualCam };

        case 'ToggleVirtualCam':
          this.virtualCam = !this.virtualCam;
          this.emit('VirtualcamStateChanged', { outputActive: this.virtualCam });
          return { outputActive: this.virtualCam };

        case 'GetReplayBufferStatus':
          return { outputActive: this.replayBuffer };

        case 'ToggleReplayBuffer':
          this.replayBuffer = !this.replayBuffer;
          this.emit('ReplayBufferStateChanged', { outputActive: this.replayBuffer });
          return { outputActive: this.replayBuffer };

        case 'SaveReplayBuffer':
          this.lastReplayPath = `/Videos/Replay_${Date.now()}.mkv`;
          this.emit('ReplayBufferSaved', { savedReplayPath: this.lastReplayPath });
          return {};

        case 'GetProfileList':
          return { currentProfileName: this.currentProfile, profiles: [...this.profiles] };

        case 'SetCurrentProfile':
          this.currentProfile = data.profileName;
          this.emit('CurrentProfileChanged', { profileName: data.profileName });
          return {};

        case 'GetSceneCollectionList':
          return { currentSceneCollectionName: this.currentCollection, sceneCollections: [...this.collections] };

        case 'SetCurrentSceneCollection':
          this.currentCollection = data.sceneCollectionName;
          this.emit('CurrentSceneCollectionChanged', { sceneCollectionName: data.sceneCollectionName });
          return {};

        case 'GetHotkeyList':
          return { hotkeys: [...this.hotkeys] };

        case 'TriggerHotkeyByName':
          if (data.hotkeyName === 'OBSBasic.SaveReplay') return this.call('SaveReplayBuffer');
          if (data.hotkeyName === 'OBSBasic.Transition') return this.call('TriggerStudioModeTransition');
          return {};

        case 'GetSourceScreenshot': {
          const w = Math.min(960, Number(data.imageWidth) || 640);
          const h = Math.round(w * (9 / 16));
          return { imageData: this._renderSceneFrame(data.sourceName || this.currentProgramScene, w, h) };
        }

        default:
          return {};
      }
    }
  }

  global.DemoOBSClient = DemoOBSClient;
})(window);
