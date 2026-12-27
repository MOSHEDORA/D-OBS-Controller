/**
 * D-OBS Controller — Mobile-First PWA Application Controller
 * Connects to real OBS Studio WebSocket v5 servers (with LAN auto-detect)
 * OR runs seamlessly in Demo Studio Mode with live animated previews.
 */
(function () {
  'use strict';

  // ---------------------------------------------------------------------------
  // Utilities
  // ---------------------------------------------------------------------------

  const $ = (id) => document.getElementById(id);

  function esc(str) {
    return String(str ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function formatDuration(ms) {
    const total = Math.max(0, Math.floor((Number(ms) || 0) / 1000));
    const h = String(Math.floor(total / 3600)).padStart(2, '0');
    const m = String(Math.floor((total % 3600) / 60)).padStart(2, '0');
    const s = String(total % 60).padStart(2, '0');
    return `${h}:${m}:${s}`;
  }

  function formatShortTime(ms) {
    const total = Math.max(0, Math.floor((Number(ms) || 0) / 1000));
    const m = String(Math.floor(total / 60)).padStart(2, '0');
    const s = String(total % 60).padStart(2, '0');
    return `${m}:${s}`;
  }

  function dbToSlider(db) {
    // Map -60..+6 dB perceptually to 0..100 slider
    if (db <= -60) return 0;
    const clamped = Math.max(-60, Math.min(6, db));
    return Math.round(((clamped + 60) / 66) * 100);
  }

  function sliderToDb(val) {
    const v = Number(val);
    if (v <= 0) return -100;
    return -60 + (v / 100) * 66;
  }

  function formatDb(db) {
    if (db <= -59.5) return '-∞ dB';
    return `${db >= 0 ? '' : ''}${Number(db).toFixed(1)} dB`;
  }

  function mulToMeterPercent(mul) {
    if (!mul || mul <= 0.0005) return 0;
    const db = 20 * Math.log10(mul);
    return Math.max(0, Math.min(100, ((db + 60) / 60) * 100));
  }

  function hexToAbgr(hex) {
    const clean = hex.replace('#', '');
    const r = parseInt(clean.slice(0, 2), 16) || 0;
    const g = parseInt(clean.slice(2, 4), 16) || 0;
    const b = parseInt(clean.slice(4, 6), 16) || 0;
    return (0xff << 24) | (b << 16) | (g << 8) | r;
  }

  function friendlyKind(kind = '') {
    if (kind.includes('image')) return { label: 'Image', badge: 'IMG' };
    if (kind.includes('ffmpeg') || kind.includes('vlc')) return { label: 'Media / Video', badge: 'VID' };
    if (kind.includes('browser')) return { label: 'Browser Overlay', badge: 'WEB' };
    if (kind.includes('text_')) return { label: 'Text', badge: 'TXT' };
    if (kind.includes('color_source')) return { label: 'Color', badge: 'CLR' };
    if (kind.includes('v4l2') || kind.includes('dshow') || kind.includes('av_capture')) return { label: 'Camera', badge: 'CAM' };
    if (kind.includes('game_capture')) return { label: 'Game Capture', badge: 'GAM' };
    if (kind.includes('display') || kind.includes('screen') || kind.includes('monitor')) return { label: 'Display', badge: 'DSP' };
    if (kind.includes('window')) return { label: 'Window', badge: 'WIN' };
    if (kind.includes('input_capture')) return { label: 'Audio In', badge: 'MIC' };
    if (kind.includes('output_capture')) return { label: 'Audio Out', badge: 'AUD' };
    return { label: kind || 'Source', badge: 'SRC' };
  }

  function toast(message, type = 'info') {
    const el = document.createElement('div');
    el.className = `toast ${type === 'error' ? 'error' : type === 'success' ? 'success' : ''}`;
    el.textContent = message;
    $('toastContainer').appendChild(el);
    setTimeout(() => {
      el.style.opacity = '0';
      el.style.transition = 'opacity 0.2s';
      setTimeout(() => el.remove(), 220);
    }, 2800);
  }

  // ---------------------------------------------------------------------------
  // Application State
  // ---------------------------------------------------------------------------

  const discovery = new window.OBSDiscovery();
  const mediaManager = new window.OBSMediaManager(discovery);

  const state = {
    client: null,
    serverLabel: 'Demo Studio',
    inputKinds: [],
    studioMode: false,
    scenes: [],
    currentProgramScene: '',
    currentPreviewScene: '',
    sceneItems: [],
    scenesGridView: false,
    transitions: [],
    currentTransition: '',
    transitionDuration: 300,
    profiles: [],
    currentProfile: '',
    collections: [],
    currentCollection: '',
    audioInputs: [], // { name, kind, volumeDb, muted }
    mediaInputs: [], // { name, kind, state, duration, cursor }
    mediaLibrary: [],
    hotkeys: [],
    streaming: false,
    streamDuration: 0,
    streamBytes: 0,
    recording: false,
    recordPaused: false,
    recordDuration: 0,
    virtualCam: false,
    replayBuffer: false,
    stats: { cpuUsage: 0, activeFps: 60, outputSkippedFrames: 0 },
    previewIntervalMs: 1000,
    lastBytes: 0,
    lastBytesTs: Date.now(),
    kbps: 0,
    fullscreenTarget: null,
    allMutedToggle: false,
  };

  let previewTimer = null;
  let statsTimer = null;
  let mediaPollTimer = null;
  let eventUnsubs = [];

  // ---------------------------------------------------------------------------
  // Modal / Bottom Sheet Helpers
  // ---------------------------------------------------------------------------

  function openModal(title, htmlContent, onMount) {
    $('modalTitle').textContent = title;
    $('modalBody').innerHTML = htmlContent;
    $('modalOverlay').hidden = false;
    if (typeof onMount === 'function') onMount($('modalBody'));
  }

  function closeModal() {
    $('modalOverlay').hidden = true;
    $('modalBody').innerHTML = '';
  }

  $('modalCloseBtn').addEventListener('click', closeModal);
  $('modalOverlay').addEventListener('click', (e) => {
    if (e.target === $('modalOverlay')) closeModal();
  });

  // ---------------------------------------------------------------------------
  // Dock Navigation (Mobile)
  // ---------------------------------------------------------------------------

  function switchDock(target) {
    document.querySelectorAll('.nav-tab').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.target === target);
    });
    document.querySelectorAll('.dock').forEach((dock) => {
      dock.classList.toggle('active', dock.dataset.dock === target);
    });
    if (target === 'media') {
      refreshMediaLibrary();
      refreshMediaControls();
    }
  }

  document.querySelectorAll('.nav-tab').forEach((btn) => {
    btn.addEventListener('click', () => switchDock(btn.dataset.target));
  });

  // ---------------------------------------------------------------------------
  // Client Lifecycle & Event Binding
  // ---------------------------------------------------------------------------

  function clearClientTimers() {
    clearInterval(previewTimer);
    clearInterval(statsTimer);
    clearInterval(mediaPollTimer);
    previewTimer = statsTimer = mediaPollTimer = null;
    for (const u of eventUnsubs) {
      try { u(); } catch (_) {}
    }
    eventUnsubs = [];
  }

  function updateConnectionUI(mode, label) {
    state.serverLabel = label;
    $('connLabel').textContent = label;
    const dot = $('connDot');
    dot.className = 'status-dot ' + (mode === 'live' ? 'online' : mode === 'demo' ? 'demo' : 'offline');
  }

  async function activateClient(client, mode, label) {
    clearClientTimers();
    if (state.client && state.client !== client) {
      state.client.disconnect();
    }
    state.client = client;
    updateConnectionUI(mode, label);

    bindObsEvents(client);
    await hydrateAll();
    startPollingLoops();
  }

  async function connectDemo() {
    const demo = new window.DemoOBSClient();
    await demo.connect();
    await activateClient(demo, 'demo', 'Demo Studio');
    toast('Demo Studio active — all OBS controls simulated live', 'info');
  }

  async function connectRealOBS({ host, port = 4455, password = '', useProxy = false, name = '' }) {
    const client = new window.OBSClient();
    const info = await client.connect({ host, port, password, useProxy });
    discovery.saveServer({
      host,
      port,
      password,
      useProxy,
      name: name || host,
      obsStudioVersion: info.obsStudioVersion,
    });
    await activateClient(client, 'live', `${name || host}:${port}`);
    toast(`Connected to OBS ${info.obsStudioVersion}`, 'success');
    closeModal();
  }

  function bindObsEvents(c) {
    const sub = (ev, fn) => eventUnsubs.push(c.on(ev, fn));

    sub('ConnectionClosed', () => {
      updateConnectionUI('offline', 'Disconnected');
      toast('OBS connection lost', 'error');
    });

    sub('CurrentProgramSceneChanged', ({ sceneName }) => {
      state.currentProgramScene = sceneName;
      renderScenes();
      refreshMonitors();
      if (!state.studioMode) refreshSceneItems();
    });

    sub('CurrentPreviewSceneChanged', ({ sceneName }) => {
      state.currentPreviewScene = sceneName;
      renderScenes();
      refreshMonitors();
      if (state.studioMode) refreshSceneItems();
    });

    sub('SceneCreated', () => refreshScenes());
    sub('SceneRemoved', () => refreshScenes());
    sub('SceneNameChanged', () => refreshScenes());

    sub('StudioModeStateChanged', ({ studioModeEnabled }) => {
      state.studioMode = Boolean(studioModeEnabled);
      renderStudioMode();
      refreshSceneItems();
      refreshMonitors();
    });

    sub('CurrentSceneTransitionChanged', ({ transitionName }) => {
      state.currentTransition = transitionName;
      renderTransitions();
    });

    sub('CurrentSceneTransitionDurationChanged', ({ transitionDuration }) => {
      state.transitionDuration = transitionDuration;
      $('transitionDurationInput').value = transitionDuration;
    });

    sub('SceneItemCreated', () => { refreshSceneItems(); refreshAudioInputs(); refreshMediaControls(); });
    sub('SceneItemRemoved', () => refreshSceneItems());
    sub('SceneItemListReindexed', () => refreshSceneItems());
    sub('SceneItemEnableStateChanged', ({ sceneItemId, sceneItemEnabled }) => {
      const it = state.sceneItems.find((i) => i.sceneItemId === sceneItemId);
      if (it) it.sceneItemEnabled = sceneItemEnabled;
      renderSources();
      refreshMonitors();
    });
    sub('SceneItemLockStateChanged', ({ sceneItemId, sceneItemLocked }) => {
      const it = state.sceneItems.find((i) => i.sceneItemId === sceneItemId);
      if (it) it.sceneItemLocked = sceneItemLocked;
      renderSources();
    });

    sub('InputCreated', () => { refreshAudioInputs(); refreshMediaControls(); });
    sub('InputRemoved', () => { refreshAudioInputs(); refreshMediaControls(); });

    sub('InputMuteStateChanged', ({ inputName, inputMuted }) => {
      const inp = state.audioInputs.find((a) => a.name === inputName);
      if (inp) inp.muted = inputMuted;
      updateMixerDom(inputName);
    });

    sub('InputVolumeChanged', ({ inputName, inputVolumeDb }) => {
      const inp = state.audioInputs.find((a) => a.name === inputName);
      if (inp) inp.volumeDb = inputVolumeDb;
      updateMixerDom(inputName);
    });

    sub('InputVolumeMeters', ({ inputs }) => {
      if (!Array.isArray(inputs)) return;
      for (const m of inputs) {
        const channels = m.inputLevelsMul || [];
        let peak = 0;
        for (const ch of channels) {
          if (Array.isArray(ch)) peak = Math.max(peak, ch[1] || ch[0] || 0);
        }
        const bar = document.querySelector(`[data-meter-for="${CSS.escape(m.inputName)}"]`);
        if (bar) {
          bar.style.width = `${mulToMeterPercent(peak)}%`;
        }
      }
    });

    sub('StreamStateChanged', ({ outputActive }) => {
      state.streaming = Boolean(outputActive);
      renderOutputControls();
    });

    sub('RecordStateChanged', ({ outputActive, outputState }) => {
      state.recording = Boolean(outputActive);
      state.recordPaused = outputState === 'OBS_WEBSOCKET_OUTPUT_PAUSED';
      renderOutputControls();
    });

    sub('VirtualcamStateChanged', ({ outputActive }) => {
      state.virtualCam = Boolean(outputActive);
      renderOutputControls();
    });

    sub('ReplayBufferStateChanged', ({ outputActive }) => {
      state.replayBuffer = Boolean(outputActive);
      renderOutputControls();
    });

    sub('ReplayBufferSaved', ({ savedReplayPath }) => {
      toast(`Replay saved${savedReplayPath ? ': ' + savedReplayPath.split(/[/\\]/).pop() : ''}`, 'success');
    });

    sub('CurrentProfileChanged', () => refreshProfilesAndCollections());
    sub('CurrentSceneCollectionChanged', () => hydrateAll());
  }

  // ---------------------------------------------------------------------------
  // Data Hydration & Polling
  // ---------------------------------------------------------------------------

  function activeEditScene() {
    return state.studioMode && state.currentPreviewScene
      ? state.currentPreviewScene
      : state.currentProgramScene;
  }

  async function safeCall(req, data) {
    try {
      return await state.client.call(req, data);
    } catch (_) {
      return null;
    }
  }

  async function hydrateAll() {
    if (!state.client) return;
    const kindsRes = await safeCall('GetInputKindList');
    if (kindsRes?.inputKinds) state.inputKinds = kindsRes.inputKinds;

    const studioRes = await safeCall('GetStudioModeEnabled');
    state.studioMode = Boolean(studioRes?.studioModeEnabled);

    await Promise.all([
      refreshScenes(),
      refreshTransitions(),
      refreshProfilesAndCollections(),
      refreshOutputStatuses(),
      refreshHotkeys(),
      refreshAudioInputs(),
      refreshMediaLibrary(),
    ]);

    renderStudioMode();
    await refreshSceneItems();
    await refreshMediaControls();
    await refreshMonitors();
  }

  async function refreshScenes() {
    const res = await safeCall('GetSceneList');
    if (!res) return;
    state.scenes = (res.scenes || []).slice().reverse().map((s) => s.sceneName);
    state.currentProgramScene = res.currentProgramSceneName || state.scenes[0] || '';
    state.currentPreviewScene = res.currentPreviewSceneName || state.currentProgramScene;
    renderScenes();
  }

  async function refreshSceneItems() {
    const targetScene = activeEditScene();
    if (!targetScene) return;
    const res = await safeCall('GetSceneItemList', { sceneName: targetScene });
    if (!res) return;
    // OBS stores bottom-to-top; reverse for natural top-to-bottom layer UI
    state.sceneItems = (res.sceneItems || []).slice().reverse();
    renderSources();
  }

  async function refreshTransitions() {
    const res = await safeCall('GetSceneTransitionList');
    if (!res) return;
    state.transitions = (res.transitions || []).map((t) => t.transitionName);
    state.currentTransition = res.currentSceneTransitionName || state.transitions[0] || '';
    state.transitionDuration = Number(res.currentSceneTransitionDuration) || 300;
    renderTransitions();
  }

  async function refreshProfilesAndCollections() {
    const [pRes, cRes] = await Promise.all([
      safeCall('GetProfileList'),
      safeCall('GetSceneCollectionList'),
    ]);
    if (pRes) {
      state.profiles = pRes.profiles || [];
      state.currentProfile = pRes.currentProfileName || '';
      const sel = $('profileSelect');
      sel.innerHTML = state.profiles.map((p) => `<option value="${esc(p)}" ${p === state.currentProfile ? 'selected' : ''}>${esc(p)}</option>`).join('');
    }
    if (cRes) {
      state.collections = cRes.sceneCollections || [];
      state.currentCollection = cRes.currentSceneCollectionName || '';
      const sel = $('collectionSelect');
      sel.innerHTML = state.collections.map((c) => `<option value="${esc(c)}" ${c === state.currentCollection ? 'selected' : ''}>${esc(c)}</option>`).join('');
    }
  }

  async function refreshAudioInputs() {
    const res = await safeCall('GetInputList');
    if (!res?.inputs) return;
    const candidates = res.inputs.filter((inp) => {
      const k = inp.inputKind || '';
      return !['image_source', 'text_ft2_source_v2', 'text_gdiplus_v2', 'text_gdiplus_v3', 'color_source_v3', 'color_source_v2', 'color_source', 'v4l2_input'].includes(k);
    });
    const list = [];
    await Promise.all(
      candidates.map(async (inp) => {
        const [vol, mute] = await Promise.all([
          safeCall('GetInputVolume', { inputName: inp.inputName }),
          safeCall('GetInputMute', { inputName: inp.inputName }),
        ]);
        if (vol && mute !== null) {
          list.push({
            name: inp.inputName,
            kind: inp.inputKind,
            volumeDb: Number(vol.inputVolumeDb ?? 0),
            muted: Boolean(mute.inputMuted),
          });
        }
      })
    );
    // Keep Mic/Desktop first for intuitive OBS order
    list.sort((a, b) => {
      const score = (x) => (x.name.includes('Mic') ? 0 : x.name.includes('Desktop') ? 1 : 2);
      return score(a) - score(b) || a.name.localeCompare(b.name);
    });
    state.audioInputs = list;
    renderMixer();
  }

  async function refreshMediaControls() {
    const res = await safeCall('GetInputList');
    if (!res?.inputs) return;
    const mediaSources = res.inputs.filter((i) =>
      ['ffmpeg_source', 'vlc_source'].includes(i.inputKind)
    );
    const items = [];
    await Promise.all(
      mediaSources.map(async (src) => {
        const st = await safeCall('GetMediaInputStatus', { inputName: src.inputName });
        items.push({
          name: src.inputName,
          kind: src.inputKind,
          state: st?.mediaState || 'OBS_MEDIA_STATE_NONE',
          duration: st?.mediaDuration || 0,
          cursor: st?.mediaCursor || 0,
        });
      })
    );
    state.mediaInputs = items;
    renderMediaControls();
  }

  async function refreshMediaLibrary() {
    try {
      const data = await mediaManager.listMedia();
      state.mediaLibrary = data.items || [];
      renderMediaLibrary();
    } catch (_) {}
  }

  async function refreshOutputStatuses() {
    const [st, rec, vcam, rep] = await Promise.all([
      safeCall('GetStreamStatus'),
      safeCall('GetRecordStatus'),
      safeCall('GetVirtualCamStatus'),
      safeCall('GetReplayBufferStatus'),
    ]);
    if (st) {
      state.streaming = Boolean(st.outputActive);
      state.streamDuration = st.outputDuration || 0;
      const now = Date.now();
      const dt = Math.max(1, (now - state.lastBytesTs) / 1000);
      if (state.streaming && st.outputBytes >= state.lastBytes && state.lastBytes > 0) {
        state.kbps = Math.round(((st.outputBytes - state.lastBytes) * 8) / 1000 / dt);
      } else if (!state.streaming) {
        state.kbps = 0;
      }
      state.lastBytes = st.outputBytes || 0;
      state.lastBytesTs = now;
      state.stats.outputSkippedFrames = st.outputSkippedFrames || 0;
    }
    if (rec) {
      state.recording = Boolean(rec.outputActive);
      state.recordPaused = Boolean(rec.outputPaused);
      state.recordDuration = rec.outputDuration || 0;
    }
    if (vcam) state.virtualCam = Boolean(vcam.outputActive);
    if (rep) state.replayBuffer = Boolean(rep.outputActive);
    renderOutputControls();
  }

  async function refreshHotkeys() {
    const res = await safeCall('GetHotkeyList');
    if (res?.hotkeys) {
      // Pick the most useful remote hotkeys for quick-action buttons
      const preferred = res.hotkeys.filter((h) =>
        /SaveReplay|Screenshot|Transition|mute|StartStream|StopStream|StartRecord|StopRecord/i.test(h)
      );
      state.hotkeys = (preferred.length ? preferred : res.hotkeys).slice(0, 8);
      renderHotkeys();
    }
  }

  async function refreshMonitors() {
    if (!state.client || !state.client.identified || state.previewIntervalMs === 0) return;
    if (state.currentProgramScene) {
      const pgm = await safeCall('GetSourceScreenshot', {
        sourceName: state.currentProgramScene,
        imageFormat: 'jpg',
        imageWidth: 640,
        imageCompressionQuality: 68,
      });
      if (pgm?.imageData) {
        $('programImg').src = pgm.imageData;
        $('programPlaceholder').hidden = true;
        if (state.fullscreenTarget === 'program') $('fullscreenImg').src = pgm.imageData;
      }
    }
    if (state.studioMode && state.currentPreviewScene) {
      const pvw = await safeCall('GetSourceScreenshot', {
        sourceName: state.currentPreviewScene,
        imageFormat: 'jpg',
        imageWidth: 480,
        imageCompressionQuality: 64,
      });
      if (pvw?.imageData) {
        $('previewImg').src = pvw.imageData;
        $('previewPlaceholder').hidden = true;
        if (state.fullscreenTarget === 'preview') $('fullscreenImg').src = pvw.imageData;
      }
    }
  }

  function startPollingLoops() {
    clearInterval(previewTimer);
    clearInterval(statsTimer);
    clearInterval(mediaPollTimer);

    if (state.previewIntervalMs > 0) {
      previewTimer = setInterval(refreshMonitors, state.previewIntervalMs);
    }

    statsTimer = setInterval(async () => {
      if (!state.client?.identified) return;
      const [statsRes] = await Promise.all([
        safeCall('GetStats'),
        refreshOutputStatuses(),
      ]);
      if (statsRes) state.stats = { ...state.stats, ...statsRes };
      renderStats();
    }, 1000);

    mediaPollTimer = setInterval(() => {
      if (!state.client?.identified) return;
      const mediaDockVisible =
        document.querySelector('.dock[data-dock="media"]')?.classList.contains('active') ||
        window.innerWidth >= 960;
      if (mediaDockVisible && state.mediaInputs.length) refreshMediaControls();
    }, 1500);
  }

  // ---------------------------------------------------------------------------
  // Render Functions
  // ---------------------------------------------------------------------------

  function renderStudioMode() {
    $('previewMonitor').hidden = !state.studioMode;
    $('studioBar').hidden = !state.studioMode;
    $('monitorsGrid').classList.toggle('studio-active', state.studioMode);
    $('studioModeTopBtn').classList.toggle('active', state.studioMode);
    $('btnStudioMode').classList.toggle('is-active', state.studioMode);
    $('programSceneLabel').textContent = state.currentProgramScene || '—';
    $('previewSceneLabel').textContent = state.currentPreviewScene || '—';
    $('sourcesSceneHint').textContent = activeEditScene() ? `· ${activeEditScene()}` : '';
  }

  function renderTransitions() {
    const html = state.transitions
      .map((t) => `<option value="${esc(t)}" ${t === state.currentTransition ? 'selected' : ''}>${esc(t)}</option>`)
      .join('');
    $('transitionSelect').innerHTML = html;
    $('quickTransitionSelect').innerHTML = html;
    $('transitionDurationInput').value = state.transitionDuration;
  }

  function renderOutputControls() {
    $('pillLive').hidden = !state.streaming;
    $('pillRec').hidden = !state.recording;
    $('pillVcam').hidden = !state.virtualCam;
    $('programMonitor').classList.toggle('is-live', state.streaming);

    const streamBtn = $('btnStream');
    streamBtn.classList.toggle('is-live', state.streaming);
    streamBtn.querySelector('.ctrl-label').textContent = state.streaming ? 'Stop Streaming' : 'Start Streaming';

    const recBtn = $('btnRecord');
    recBtn.classList.toggle('is-rec', state.recording);
    recBtn.querySelector('.ctrl-label').textContent = state.recording ? 'Stop Recording' : 'Start Recording';

    const pauseBtn = $('btnPauseRecord');
    pauseBtn.disabled = !state.recording;
    pauseBtn.textContent = state.recordPaused ? 'Resume' : 'Pause';
    pauseBtn.classList.toggle('is-active', state.recordPaused);

    const vcamBtn = $('btnVirtualCam');
    vcamBtn.classList.toggle('is-active', state.virtualCam);
    vcamBtn.querySelector('.ctrl-label').textContent = state.virtualCam ? 'Stop Virtual Camera' : 'Start Virtual Camera';

    const repBtn = $('btnReplayBuffer');
    repBtn.classList.toggle('is-active', state.replayBuffer);
    repBtn.querySelector('.ctrl-label').textContent = state.replayBuffer ? 'Stop Replay Buffer' : 'Start Replay Buffer';
    $('btnSaveReplay').disabled = !state.replayBuffer;
  }

  function renderStats() {
    $('statStreamTime').textContent = formatDuration(state.streamDuration);
    $('statStreamTime').parentElement.classList.toggle('stat-live-on', state.streaming);
    $('statRecTime').textContent = formatDuration(state.recordDuration);
    $('statRecTime').parentElement.classList.toggle('stat-rec-on', state.recording);
    $('statCpu').textContent = `${Number(state.stats.cpuUsage || 0).toFixed(1)}%`;
    $('statFps').textContent = Number(state.stats.activeFps || 0).toFixed(1);
    $('statDrop').textContent = String(state.stats.outputSkippedFrames || 0);
    $('statKbps').textContent = String(state.kbps || 0);
  }

  function renderScenes() {
    $('programSceneLabel').textContent = state.currentProgramScene || '—';
    $('previewSceneLabel').textContent = state.currentPreviewScene || '—';
    $('sourcesSceneHint').textContent = activeEditScene() ? `· ${activeEditScene()}` : '';

    const container = $('scenesList');
    if (!state.scenes.length) {
      container.innerHTML = `<div class="empty-state">No scenes found. Tap + to create one.</div>`;
      return;
    }

    container.innerHTML = `<div class="scenes-container ${state.scenesGridView ? 'grid-view' : ''}">
      ${state.scenes
        .map((scene) => {
          const isPgm = scene === state.currentProgramScene;
          const isPvw = state.studioMode && scene === state.currentPreviewScene;
          return `<div class="scene-row ${isPgm ? 'is-program' : ''} ${isPvw ? 'is-preview' : ''}" data-scene="${esc(scene)}">
            <div class="scene-row-main">
              <span class="scene-name">${esc(scene)}</span>
            </div>
            <div class="scene-badges">
              ${isPvw ? '<span class="scene-tag scene-tag-pvw">PVW</span>' : ''}
              ${isPgm ? '<span class="scene-tag scene-tag-pgm">PGM</span>' : ''}
              <button type="button" class="scene-menu-btn" data-scene-menu="${esc(scene)}" title="Scene options" aria-label="Options for ${esc(scene)}">⋮</button>
            </div>
          </div>`;
        })
        .join('')}
    </div>`;

    container.querySelectorAll('.scene-row').forEach((row) => {
      row.addEventListener('click', async (e) => {
        if (e.target.closest('[data-scene-menu]')) return;
        const name = row.dataset.scene;
        if (state.studioMode) {
          await safeCall('SetCurrentPreviewScene', { sceneName: name });
        } else {
          await safeCall('SetCurrentProgramScene', { sceneName: name });
        }
      });
    });

    container.querySelectorAll('[data-scene-menu]').forEach((btn) => {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        openSceneOptionsModal(btn.dataset.sceneMenu);
      });
    });
  }

  function renderSources() {
    const list = $('sourcesList');
    if (!state.sceneItems.length) {
      list.innerHTML = `<div class="empty-state">No sources in <strong>${esc(activeEditScene())}</strong>.<br/>Tap <strong>Add Image</strong>, <strong>Add Video</strong>, or <strong>+ Add</strong> above.</div>`;
      return;
    }

    list.innerHTML = state.sceneItems
      .map((item, idx) => {
        const fk = friendlyKind(item.inputKind);
        const vis = item.sceneItemEnabled !== false;
        const locked = Boolean(item.sceneItemLocked);
        return `<div class="source-row ${vis ? '' : 'hidden-item'}" data-item-id="${item.sceneItemId}">
          <span class="source-kind-icon">${esc(fk.badge)}</span>
          <div class="source-info" data-edit-item="${item.sceneItemId}">
            <div class="source-name">${esc(item.sourceName)}</div>
            <div class="source-kind-label">${esc(fk.label)}</div>
          </div>
          <div class="source-controls">
            <button type="button" class="src-toggle-btn" data-move-up="${item.sceneItemId}" ${idx === 0 ? 'disabled' : ''} title="Move Up">↑</button>
            <button type="button" class="src-toggle-btn" data-move-down="${item.sceneItemId}" ${idx === state.sceneItems.length - 1 ? 'disabled' : ''} title="Move Down">↓</button>
            <button type="button" class="src-toggle-btn ${vis ? '' : 'is-off'}" data-toggle-vis="${item.sceneItemId}" title="Toggle Visibility">
              ${vis
                ? '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>'
                : '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-6.72-1.07a3 3 0 1 1-4.24-4.24"/><line x1="1" y1="1" x2="23" y2="23"/></svg>'}
            </button>
            <button type="button" class="src-toggle-btn ${locked ? 'is-locked' : ''}" data-toggle-lock="${item.sceneItemId}" title="Toggle Lock">
              ${locked
                ? '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>'
                : '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 9.9-1"/></svg>'}
            </button>
          </div>
        </div>`;
      })
      .join('');

    const sceneName = activeEditScene();

    list.querySelectorAll('[data-edit-item]').forEach((el) => {
      el.addEventListener('click', () => {
        const id = Number(el.dataset.editItem);
        const item = state.sceneItems.find((i) => i.sceneItemId === id);
        if (item) openSourceInspectorModal(sceneName, item);
      });
    });

    list.querySelectorAll('[data-toggle-vis]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const id = Number(btn.dataset.toggleVis);
        const item = state.sceneItems.find((i) => i.sceneItemId === id);
        if (!item) return;
        await safeCall('SetSceneItemEnabled', { sceneName, sceneItemId: id, sceneItemEnabled: !item.sceneItemEnabled });
      });
    });

    list.querySelectorAll('[data-toggle-lock]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const id = Number(btn.dataset.toggleLock);
        const item = state.sceneItems.find((i) => i.sceneItemId === id);
        if (!item) return;
        await safeCall('SetSceneItemLocked', { sceneName, sceneItemId: id, sceneItemLocked: !item.sceneItemLocked });
      });
    });

    list.querySelectorAll('[data-move-up]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const id = Number(btn.dataset.moveUp);
        const uiIdx = state.sceneItems.findIndex((i) => i.sceneItemId === id);
        if (uiIdx <= 0) return;
        const obsIdx = state.sceneItems.length - 1 - (uiIdx - 1);
        await safeCall('SetSceneItemIndex', { sceneName, sceneItemId: id, sceneItemIndex: obsIdx });
      });
    });

    list.querySelectorAll('[data-move-down]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const id = Number(btn.dataset.moveDown);
        const uiIdx = state.sceneItems.findIndex((i) => i.sceneItemId === id);
        if (uiIdx < 0 || uiIdx >= state.sceneItems.length - 1) return;
        const obsIdx = state.sceneItems.length - 1 - (uiIdx + 1);
        await safeCall('SetSceneItemIndex', { sceneName, sceneItemId: id, sceneItemIndex: obsIdx });
      });
    });
  }

  function renderMixer() {
    const container = $('mixerList');
    if (!state.audioInputs.length) {
      container.innerHTML = `<div class="empty-state">No audio inputs detected.</div>`;
      return;
    }

    container.innerHTML = state.audioInputs
      .map((inp) => `<div class="mixer-channel" data-audio-card="${esc(inp.name)}">
        <div class="mixer-channel-head">
          <span class="mixer-channel-name">${esc(inp.name)}</span>
          <span class="mixer-db" data-db-for="${esc(inp.name)}">${formatDb(inp.volumeDb)}</span>
          <button type="button" class="dock-icon-btn" style="width:24px;height:24px;font-size:12px;" data-audio-props="${esc(inp.name)}" title="Audio properties">⚙</button>
        </div>
        <div class="vu-meter ${inp.muted ? 'muted' : ''}" data-vu-wrap="${esc(inp.name)}">
          <div class="vu-meter-bg"></div>
          <div class="vu-meter-fill" data-meter-for="${esc(inp.name)}"></div>
        </div>
        <div class="mixer-row">
          <button type="button" class="mute-btn ${inp.muted ? 'is-muted' : ''}" data-mute-for="${esc(inp.name)}" title="Mute / Unmute">
            ${inp.muted
              ? '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="23" y1="9" x2="17" y2="15"/><line x1="17" y1="9" x2="23" y2="15"/></svg>'
              : '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/></svg>'}
          </button>
          <input type="range" class="fader-slider" min="0" max="100" value="${dbToSlider(inp.volumeDb)}" data-slider-for="${esc(inp.name)}" aria-label="${esc(inp.name)} volume" />
        </div>
      </div>`)
      .join('');

    container.querySelectorAll('[data-slider-for]').forEach((slider) => {
      let lastSent = 0;
      slider.addEventListener('input', () => {
        const name = slider.dataset.sliderFor;
        const db = sliderToDb(slider.value);
        const inp = state.audioInputs.find((a) => a.name === name);
        if (inp) inp.volumeDb = db;
        const lbl = document.querySelector(`[data-db-for="${CSS.escape(name)}"]`);
        if (lbl) lbl.textContent = formatDb(db);
        const now = Date.now();
        if (now - lastSent > 40) {
          lastSent = now;
          safeCall('SetInputVolume', { inputName: name, inputVolumeDb: db });
        }
      });
      slider.addEventListener('change', () => {
        safeCall('SetInputVolume', { inputName: slider.dataset.sliderFor, inputVolumeDb: sliderToDb(slider.value) });
      });
    });

    container.querySelectorAll('[data-mute-for]').forEach((btn) => {
      btn.addEventListener('click', () => {
        safeCall('ToggleInputMute', { inputName: btn.dataset.muteFor });
      });
    });

    container.querySelectorAll('[data-audio-props]').forEach((btn) => {
      btn.addEventListener('click', () => openAudioPropertiesModal(btn.dataset.audioProps));
    });
  }

  function updateMixerDom(inputName) {
    const inp = state.audioInputs.find((a) => a.name === inputName);
    if (!inp) return;
    const dbEl = document.querySelector(`[data-db-for="${CSS.escape(inputName)}"]`);
    if (dbEl) dbEl.textContent = formatDb(inp.volumeDb);
    const slider = document.querySelector(`[data-slider-for="${CSS.escape(inputName)}"]`);
    if (slider && document.activeElement !== slider) slider.value = dbToSlider(inp.volumeDb);
    const muteBtn = document.querySelector(`[data-mute-for="${CSS.escape(inputName)}"]`);
    if (muteBtn) muteBtn.classList.toggle('is-muted', inp.muted);
    const wrap = document.querySelector(`[data-vu-wrap="${CSS.escape(inputName)}"]`);
    if (wrap) wrap.classList.toggle('muted', inp.muted);
  }

  function renderMediaControls() {
    const el = $('mediaControlsList');
    if (!state.mediaInputs.length) {
      el.innerHTML = `<div class="empty-state">No media/video sources in this scene collection.<br/>Upload a video to control playback here.</div>`;
      return;
    }

    el.innerHTML = state.mediaInputs
      .map((m) => {
        const playing = m.state === 'OBS_MEDIA_STATE_PLAYING';
        const paused = m.state === 'OBS_MEDIA_STATE_PAUSED';
        const label = playing ? 'PLAYING' : paused ? 'PAUSED' : m.state.replace('OBS_MEDIA_STATE_', '');
        const pct = m.duration > 0 ? Math.round((m.cursor / m.duration) * 1000) : 0;
        return `<div class="media-card">
          <div class="media-card-head">
            <strong class="truncate">${esc(m.name)}</strong>
            <span class="media-state-tag ${playing ? 'playing' : paused ? 'paused' : ''}">${esc(label)}</span>
          </div>
          <div class="media-scrub-row">
            <span>${formatShortTime(m.cursor)}</span>
            <input type="range" min="0" max="1000" value="${pct}" data-media-seek="${esc(m.name)}" data-media-dur="${m.duration}" />
            <span>${formatShortTime(m.duration)}</span>
          </div>
          <div class="media-btns">
            <button type="button" class="obs-btn obs-btn-sm flex-1" data-media-act="RESTART" data-media-name="${esc(m.name)}">⏮ Restart</button>
            <button type="button" class="obs-btn obs-btn-sm obs-btn-accent flex-1" data-media-act="${playing ? 'PAUSE' : 'PLAY'}" data-media-name="${esc(m.name)}">${playing ? '⏸ Pause' : '▶ Play'}</button>
            <button type="button" class="obs-btn obs-btn-sm flex-1" data-media-act="STOP" data-media-name="${esc(m.name)}">⏹ Stop</button>
          </div>
        </div>`;
      })
      .join('');

    el.querySelectorAll('[data-media-act]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        await safeCall('TriggerMediaInputAction', {
          inputName: btn.dataset.mediaName,
          mediaAction: `OBS_WEBSOCKET_MEDIA_INPUT_ACTION_${btn.dataset.mediaAct}`,
        });
        setTimeout(refreshMediaControls, 150);
      });
    });

    el.querySelectorAll('[data-media-seek]').forEach((slider) => {
      slider.addEventListener('change', async () => {
        const dur = Number(slider.dataset.mediaDur) || 0;
        if (dur > 0) {
          const cursor = Math.round((Number(slider.value) / 1000) * dur);
          await safeCall('SetMediaInputCursor', { inputName: slider.dataset.mediaSeek, mediaCursor: cursor });
          refreshMediaControls();
        }
      });
    });
  }

  function renderMediaLibrary() {
    const grid = $('mediaLibraryGrid');
    if (!state.mediaLibrary.length) {
      grid.innerHTML = `<div class="empty-state" style="grid-column:1/-1;">No uploaded images or videos yet.<br/>Tap <strong>+ Upload</strong> to send media from your phone directly to OBS.</div>`;
      return;
    }

    grid.innerHTML = state.mediaLibrary
      .map((item) => {
        const thumb = item.kind === 'image'
          ? `<img src="${esc(item.httpUrl || item.previewUrl)}" alt="${esc(item.originalName)}" class="media-thumb" />`
          : item.kind === 'video'
            ? `<video src="${esc(item.httpUrl || item.previewUrl)}" class="media-thumb" muted preload="metadata"></video>`
            : `<div class="media-thumb" style="display:flex;align-items:center;justify-content:center;color:var(--text-muted);font-weight:700;">AUDIO</div>`;
        return `<div class="media-tile">
          ${thumb}
          <div class="media-tile-body">
            <div class="media-tile-name" title="${esc(item.originalName)}">${esc(item.originalName)}</div>
            <div class="media-tile-meta">${item.kind.toUpperCase()} · ${mediaManager.formatBytes(item.size)}</div>
            <div class="media-tile-actions">
              <button type="button" class="obs-btn obs-btn-sm obs-btn-accent flex-1" data-lib-add="${esc(item.filename)}">Add</button>
              <button type="button" class="obs-btn obs-btn-sm obs-btn-danger" data-lib-del="${esc(item.filename)}" title="Delete">✕</button>
            </div>
          </div>
        </div>`;
      })
      .join('');

    grid.querySelectorAll('[data-lib-add]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const item = state.mediaLibrary.find((i) => i.filename === btn.dataset.libAdd);
        if (item) openAddUploadedMediaModal(item);
      });
    });

    grid.querySelectorAll('[data-lib-del]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        try {
          await mediaManager.deleteFile(btn.dataset.libDel);
          toast('Removed from media library', 'info');
          refreshMediaLibrary();
        } catch (err) {
          toast(err.message, 'error');
        }
      });
    });
  }

  function renderHotkeys() {
    const grid = $('hotkeysGrid');
    if (!state.hotkeys.length) {
      grid.innerHTML = `<span style="color:var(--text-muted);font-size:11px;">No hotkeys exposed.</span>`;
      return;
    }
    grid.innerHTML = state.hotkeys
      .map((hk) => {
        const pretty = hk.replace(/^OBSBasic\.|^libobs\./, '').replace(/_/g, ' ');
        return `<button type="button" class="obs-btn obs-btn-sm truncate" data-hotkey="${esc(hk)}" title="${esc(hk)}">${esc(pretty)}</button>`;
      })
      .join('');
    grid.querySelectorAll('[data-hotkey]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        await safeCall('TriggerHotkeyByName', { hotkeyName: btn.dataset.hotkey });
        toast(`Triggered: ${btn.textContent}`, 'success');
      });
    });
  }

  // ---------------------------------------------------------------------------
  // Modals: Auto-Detect & Connect OBS Server
  // ---------------------------------------------------------------------------

  async function openConnectModal() {
    const saved = discovery.getSavedServers();
    const hasCompanion = Boolean(discovery.companionBaseUrl);
    const companionInfo = discovery.companionInfo;

    openModal(
      'Connect & Auto-Detect OBS Server',
      `
      <div class="helper-note">
        ${hasCompanion
          ? `<strong>LAN Companion Active</strong> (${esc(companionInfo.primaryIp)}:${esc(companionInfo.port)}) — Full mDNS + subnet auto-detection, media upload & WebSocket proxy ready.`
          : `<strong>Standalone Mode</strong> — Direct browser-to-OBS WebSocket v5 mode. Run <code>node server.js</code> on your PC for automatic LAN discovery & direct image/video uploads.`}
      </div>

      <div>
        <div class="form-row" style="align-items:center;margin-bottom:8px;">
          <input type="text" id="scanSubnetInput" class="obs-input flex-1" placeholder="Auto subnet (e.g. 192.168.1)" />
          <input type="number" id="scanPortInput" class="obs-input" style="width:76px;" value="4455" placeholder="Port" />
          <button type="button" id="btnRunScan" class="obs-btn obs-btn-accent">Scan LAN</button>
        </div>
        <div id="discoveredContainer" style="display:flex;flex-direction:column;gap:6px;">
          <div class="empty-state" style="padding:12px;">Tap <strong>Scan LAN</strong> to auto-detect OBS Studio servers on your network.</div>
        </div>
      </div>

      ${saved.length ? `
      <div class="control-group" style="margin:0;">
        <div class="control-group-title">Saved Servers</div>
        <div style="display:flex;flex-direction:column;gap:6px;">
          ${saved.map((s) => `
            <div class="discovered-card">
              <div class="discovered-info">
                <div class="discovered-name">${esc(s.name || s.host)}</div>
                <div class="discovered-meta">${esc(s.host)}:${esc(s.port)} ${s.obsStudioVersion ? '· OBS ' + esc(s.obsStudioVersion) : ''}</div>
              </div>
              <button type="button" class="obs-btn obs-btn-sm obs-btn-accent" data-saved-connect="${esc(s.host)}:${esc(s.port)}">Connect</button>
              <button type="button" class="obs-btn obs-btn-sm" data-saved-del="${esc(s.host)}:${esc(s.port)}" title="Remove">✕</button>
            </div>
          `).join('')}
        </div>
      </div>` : ''}

      <div class="control-group" style="margin:0;">
        <div class="control-group-title">Manual Connection (OBS WebSocket v5)</div>
        <div class="form-row">
          <label class="field-label flex-1">
            <span>Host / IP Address</span>
            <input type="text" id="manualHost" class="obs-input" placeholder="192.168.1.50" value="${saved[0]?.host ? esc(saved[0].host) : ''}" />
          </label>
          <label class="field-label" style="width:82px;">
            <span>Port</span>
            <input type="number" id="manualPort" class="obs-input" value="4455" />
          </label>
        </div>
        <label class="field-label">
          <span>WebSocket Password (if enabled in OBS)</span>
          <input type="password" id="manualPass" class="obs-input" placeholder="Leave blank if authentication is off" />
        </label>
        ${hasCompanion ? `
        <label class="checkbox-row">
          <input type="checkbox" id="manualUseProxy" ${location.protocol === 'https:' ? 'checked' : ''} />
          <span>Route via Companion WebSocket Proxy (recommended on mobile)</span>
        </label>` : ''}
        <div id="connectError" style="color:#ff8080;font-size:11.5px;margin-bottom:6px;" hidden></div>
        <button type="button" id="btnManualConnect" class="obs-btn obs-btn-accent obs-btn-full">Connect to OBS</button>
      </div>

      <div style="display:flex;gap:8px;flex-wrap:wrap;">
        <button type="button" id="btnEnterDemo" class="obs-btn flex-1">Use Demo Studio Mode</button>
        ${hasCompanion ? `<a href="/api/download-helper/obs-media-helper.py" class="obs-btn flex-1" style="text-decoration:none;">Download Python Helper</a>` : ''}
      </div>

      <div style="font-size:11px;color:var(--text-muted);line-height:1.5;">
        <strong>Enable in OBS Studio:</strong> Tools → WebSocket Server Settings → check <em>Enable WebSocket server</em> (default port <code>4455</code>).
      </div>
      `,
      (root) => {
        const showErr = (msg) => {
          const e = root.querySelector('#connectError');
          e.textContent = msg;
          e.hidden = !msg;
        };

        root.querySelector('#btnRunScan').addEventListener('click', async () => {
          const btn = root.querySelector('#btnRunScan');
          const box = root.querySelector('#discoveredContainer');
          const port = Number(root.querySelector('#scanPortInput').value) || 4455;
          const subnet = root.querySelector('#scanSubnetInput').value.trim();
          btn.disabled = true;
          btn.textContent = 'Scanning…';
          box.innerHTML = `<div class="empty-state" style="padding:12px;">Scanning network for OBS WebSocket servers on port ${port}…</div>`;
          try {
            const res = await discovery.scan({ port, subnet });
            if (!res.servers.length) {
              box.innerHTML = `<div class="empty-state" style="padding:12px;">No OBS servers found on ${esc(res.scannedSubnets.join(', '))} (port ${port}).<br/>Ensure OBS WebSocket Server is enabled & firewall allows port ${port}.</div>`;
            } else {
              box.innerHTML = res.servers.map((srv) => `
                <div class="discovered-card">
                  <div class="discovered-info">
                    <div class="discovered-name">${esc(srv.name || srv.host)} ${srv.authRequired ? '🔒' : ''}</div>
                    <div class="discovered-meta">${esc(srv.host)}:${esc(srv.port)} · OBS ${esc(srv.obsStudioVersion)} · ${srv.latencyMs}ms · ${esc(srv.discoveryMethod)}</div>
                  </div>
                  <button type="button" class="obs-btn obs-btn-sm obs-btn-accent" data-disc-pick="${esc(srv.host)}" data-disc-port="${srv.port}" data-disc-name="${esc(srv.name || srv.host)}" data-disc-auth="${srv.authRequired ? '1' : '0'}">Connect</button>
                </div>
              `).join('');
              box.querySelectorAll('[data-disc-pick]').forEach((pickBtn) => {
                pickBtn.addEventListener('click', async () => {
                  const host = pickBtn.dataset.discPick;
                  const p = Number(pickBtn.dataset.discPort);
                  const nm = pickBtn.dataset.discName;
                  const auth = pickBtn.dataset.discAuth === '1';
                  root.querySelector('#manualHost').value = host;
                  root.querySelector('#manualPort').value = p;
                  if (auth) {
                    root.querySelector('#manualPass').focus();
                    showErr('This OBS server requires a password. Enter it below and tap Connect to OBS.');
                    return;
                  }
                  try {
                    await connectRealOBS({
                      host,
                      port: p,
                      name: nm,
                      useProxy: Boolean(root.querySelector('#manualUseProxy')?.checked),
                    });
                  } catch (err) {
                    showErr(err.message);
                  }
                });
              });
            }
          } catch (err) {
            box.innerHTML = `<div class="empty-state" style="color:#ff8080;">${esc(err.message)}</div>`;
          } finally {
            btn.disabled = false;
            btn.textContent = 'Scan LAN';
          }
        });

        root.querySelector('#btnManualConnect').addEventListener('click', async () => {
          const host = root.querySelector('#manualHost').value.trim();
          const port = Number(root.querySelector('#manualPort').value) || 4455;
          const password = root.querySelector('#manualPass').value;
          const useProxy = Boolean(root.querySelector('#manualUseProxy')?.checked);
          if (!host) return showErr('Enter an IP address or hostname.');
          showErr('');
          try {
            await connectRealOBS({ host, port, password, useProxy });
          } catch (err) {
            showErr(err.message);
          }
        });

        root.querySelectorAll('[data-saved-connect]').forEach((btn) => {
          btn.addEventListener('click', async () => {
            const [h, p] = btn.dataset.savedConnect.split(':');
            const s = discovery.getSavedServers().find((x) => x.host === h && Number(x.port) === Number(p));
            if (!s) return;
            try {
              await connectRealOBS(s);
            } catch (err) {
              showErr(err.message);
            }
          });
        });

        root.querySelectorAll('[data-saved-del]').forEach((btn) => {
          btn.addEventListener('click', () => {
            const [h, p] = btn.dataset.savedDel.split(':');
            discovery.removeSavedServer(h, Number(p));
            openConnectModal();
          });
        });

        root.querySelector('#btnEnterDemo').addEventListener('click', async () => {
          await connectDemo();
          closeModal();
        });
      }
    );
  }

  // ---------------------------------------------------------------------------
  // Modals: Add Source, Upload Image & Video
  // ---------------------------------------------------------------------------

  function openAddSourceModal() {
    const sceneName = activeEditScene();
    openModal(
      `Add Source to "${sceneName}"`,
      `
      <div class="option-grid">
        <button type="button" class="option-tile" data-add-action="upload-image">
          <strong>Upload Image</strong>
          <span>Pick photo from phone</span>
        </button>
        <button type="button" class="option-tile" data-add-action="upload-video">
          <strong>Upload Video</strong>
          <span>Pick clip from phone</span>
        </button>
        <button type="button" class="option-tile" data-add-action="library">
          <strong>Media Library</strong>
          <span>Reuse uploaded files</span>
        </button>
        <button type="button" class="option-tile" data-add-action="text">
          <strong>Text Overlay</strong>
          <span>Title or lower third</span>
        </button>
        <button type="button" class="option-tile" data-add-action="browser">
          <strong>Browser Source</strong>
          <span>Web overlay / URL</span>
        </button>
        <button type="button" class="option-tile" data-add-action="color">
          <strong>Color Source</strong>
          <span>Solid backdrop layer</span>
        </button>
        <button type="button" class="option-tile" data-add-action="path-image">
          <strong>Image (PC Path)</strong>
          <span>Local file path on OBS</span>
        </button>
        <button type="button" class="option-tile" data-add-action="path-media">
          <strong>Media (Path / URL)</strong>
          <span>MP4, MKV, RTSP, HTTP</span>
        </button>
      </div>
      `,
      (root) => {
        root.querySelectorAll('[data-add-action]').forEach((btn) => {
          btn.addEventListener('click', () => {
            const act = btn.dataset.addAction;
            if (act === 'upload-image') { closeModal(); $('hiddenImageInput').click(); }
            else if (act === 'upload-video') { closeModal(); $('hiddenVideoInput').click(); }
            else if (act === 'library') { closeModal(); switchDock('media'); }
            else if (act === 'text') openCreateTextModal();
            else if (act === 'browser') openCreateBrowserModal();
            else if (act === 'color') openCreateColorModal();
            else if (act === 'path-image') openCreatePathSourceModal('image');
            else if (act === 'path-media') openCreatePathSourceModal('media');
          });
        });
      }
    );
  }

  async function handlePickedFile(file) {
    if (!file) return;
    openModal(
      `Uploading ${file.name}`,
      `
      <div style="font-size:12px;color:var(--text-secondary);" id="uploadStatus">Preparing upload (${mediaManager.formatBytes(file.size)})…</div>
      <div class="upload-progress"><div class="upload-progress-bar" id="uploadBar"></div></div>
      `
    );
    try {
      const item = await mediaManager.uploadFile(file, (pct, loaded, total) => {
        const bar = $('uploadBar');
        const st = $('uploadStatus');
        if (bar) bar.style.width = `${pct}%`;
        if (st) st.textContent = `Uploading ${pct}% (${mediaManager.formatBytes(loaded)} / ${mediaManager.formatBytes(total)})`;
      });
      await refreshMediaLibrary();
      openAddUploadedMediaModal(item);
    } catch (err) {
      closeModal();
      toast(`Upload failed: ${err.message}`, 'error');
    }
  }

  function openAddUploadedMediaModal(item) {
    const sceneName = activeEditScene();
    const isVideo = item.kind === 'video' || item.kind === 'audio';
    const hasLocalPath = Boolean(item.localPath);
    const defaultName = item.originalName.replace(/\.[^.]+$/, '').slice(0, 40) || 'Media';

    openModal(
      `Add ${isVideo ? 'Video / Media' : 'Image'} to OBS`,
      `
      ${item.kind === 'image'
        ? `<img src="${esc(item.httpUrl || item.previewUrl)}" style="width:100%;max-height:180px;object-fit:contain;background:#0a0b0e;border-radius:6px;" alt="Preview" />`
        : `<video src="${esc(item.httpUrl || item.previewUrl)}" controls style="width:100%;max-height:180px;background:#0a0b0e;border-radius:6px;"></video>`}

      <label class="field-label">
        <span>Source Name</span>
        <input type="text" id="upSourceName" class="obs-input" value="${esc(defaultName)}" />
      </label>

      <label class="field-label">
        <span>How OBS should load this file</span>
        <select id="upLoadMode" class="obs-select">
          ${hasLocalPath ? `<option value="local">Native PC Local File (best quality & reliability)</option>` : ''}
          <option value="stream">Zero-Setup HTTP Stream (${isVideo ? 'Media Source' : 'Browser Source'})</option>
        </select>
      </label>

      ${isVideo ? `
      <label class="checkbox-row">
        <input type="checkbox" id="upLoop" checked />
        <span>Loop video continuously</span>
      </label>
      <label class="checkbox-row">
        <input type="checkbox" id="upRestart" checked />
        <span>Restart playback when scene becomes active</span>
      </label>` : ''}

      <div class="helper-note" style="font-family:var(--font-mono);font-size:10.5px;word-break:break-all;">
        ${hasLocalPath ? `<strong>Local:</strong> ${esc(item.localPath)}<br/>` : ''}
        <strong>URL:</strong> ${esc(item.httpUrl)}
      </div>

      <button type="button" id="btnConfirmAddMedia" class="obs-btn obs-btn-accent obs-btn-full">Add to "${esc(sceneName)}"</button>
      `,
      (root) => {
        root.querySelector('#btnConfirmAddMedia').addEventListener('click', async () => {
          const baseName = root.querySelector('#upSourceName').value.trim() || defaultName;
          const inputName = `${baseName} (${Date.now().toString(36).slice(-3)})`;
          const mode = root.querySelector('#upLoadMode').value;
          const loop = Boolean(root.querySelector('#upLoop')?.checked);
          const restart = Boolean(root.querySelector('#upRestart')?.checked);

          let inputKind;
          let inputSettings;

          if (item.kind === 'image') {
            if (mode === 'local' && item.localPath) {
              inputKind = 'image_source';
              inputSettings = { file: item.localPath, previewUrl: item.httpUrl || item.previewUrl };
            } else if (state.client?.isDemo) {
              inputKind = 'image_source';
              inputSettings = { file: item.httpUrl || item.previewUrl, previewUrl: item.httpUrl || item.previewUrl };
            } else {
              inputKind = 'browser_source';
              inputSettings = {
                url: item.httpUrl,
                width: 1280,
                height: 720,
                css: 'body{margin:0;background:transparent;display:flex;align-items:center;justify-content:center;height:100vh;overflow:hidden}img{max-width:100%;max-height:100%;object-fit:contain}',
              };
            }
          } else {
            inputKind = 'ffmpeg_source';
            inputSettings = mode === 'local' && item.localPath
              ? { local_file: item.localPath, is_local_file: true, looping: loop, restart_on_activate: restart }
              : { input: item.httpUrl, is_local_file: false, looping: loop, restart_on_activate: restart };
          }

          try {
            await state.client.call('CreateInput', {
              sceneName,
              inputName,
              inputKind,
              inputSettings,
              sceneItemEnabled: true,
            });
            closeModal();
            toast(`Added "${baseName}" to ${sceneName}`, 'success');
            await refreshSceneItems();
            await refreshMediaControls();
            await refreshMonitors();
          } catch (err) {
            toast(`Failed to add source: ${err.message}`, 'error');
          }
        });
      }
    );
  }

  function pickTextKind() {
    if (state.inputKinds.includes('text_gdiplus_v3')) return 'text_gdiplus_v3';
    if (state.inputKinds.includes('text_gdiplus_v2')) return 'text_gdiplus_v2';
    return 'text_ft2_source_v2';
  }

  function pickColorKind() {
    if (state.inputKinds.includes('color_source_v3')) return 'color_source_v3';
    if (state.inputKinds.includes('color_source_v2')) return 'color_source_v2';
    return 'color_source';
  }

  function openCreateTextModal() {
    const sceneName = activeEditScene();
    openModal(
      'Add Text Source',
      `
      <label class="field-label"><span>Source Name</span><input type="text" id="txtName" class="obs-input" value="Text Overlay" /></label>
      <label class="field-label"><span>Display Text</span><input type="text" id="txtContent" class="obs-input" value="LIVE NOW" /></label>
      <label class="field-label"><span>Color</span><input type="color" id="txtColor" class="obs-input" value="#ffffff" style="padding:3px;height:38px;" /></label>
      <button type="button" id="btnCreateText" class="obs-btn obs-btn-accent obs-btn-full">Create Text Source</button>
      `,
      (root) => {
        root.querySelector('#btnCreateText').addEventListener('click', async () => {
          const inputName = root.querySelector('#txtName').value.trim() || 'Text Overlay';
          const text = root.querySelector('#txtContent').value;
          const color = hexToAbgr(root.querySelector('#txtColor').value);
          try {
            await state.client.call('CreateInput', {
              sceneName,
              inputName,
              inputKind: pickTextKind(),
              inputSettings: { text, color },
              sceneItemEnabled: true,
            });
            closeModal();
            toast(`Added "${inputName}"`, 'success');
            refreshMonitors();
          } catch (err) {
            toast(err.message, 'error');
          }
        });
      }
    );
  }

  function openCreateBrowserModal() {
    const sceneName = activeEditScene();
    openModal(
      'Add Browser Source',
      `
      <label class="field-label"><span>Source Name</span><input type="text" id="brName" class="obs-input" value="Web Overlay" /></label>
      <label class="field-label"><span>URL</span><input type="url" id="brUrl" class="obs-input" placeholder="https://..." /></label>
      <div class="form-row">
        <label class="field-label flex-1"><span>Width</span><input type="number" id="brW" class="obs-input" value="1920" /></label>
        <label class="field-label flex-1"><span>Height</span><input type="number" id="brH" class="obs-input" value="1080" /></label>
      </div>
      <button type="button" id="btnCreateBr" class="obs-btn obs-btn-accent obs-btn-full">Create Browser Source</button>
      `,
      (root) => {
        root.querySelector('#btnCreateBr').addEventListener('click', async () => {
          const inputName = root.querySelector('#brName').value.trim() || 'Web Overlay';
          const url = root.querySelector('#brUrl').value.trim();
          const width = Number(root.querySelector('#brW').value) || 1920;
          const height = Number(root.querySelector('#brH').value) || 1080;
          if (!url) return toast('Enter a valid URL', 'error');
          try {
            await state.client.call('CreateInput', {
              sceneName,
              inputName,
              inputKind: 'browser_source',
              inputSettings: { url, width, height, fps: 30 },
              sceneItemEnabled: true,
            });
            closeModal();
            toast(`Added "${inputName}"`, 'success');
          } catch (err) {
            toast(err.message, 'error');
          }
        });
      }
    );
  }

  function openCreateColorModal() {
    const sceneName = activeEditScene();
    openModal(
      'Add Color Source',
      `
      <label class="field-label"><span>Source Name</span><input type="text" id="clrName" class="obs-input" value="Color Backdrop" /></label>
      <label class="field-label"><span>Color</span><input type="color" id="clrHex" class="obs-input" value="#2e66b8" style="padding:3px;height:38px;" /></label>
      <button type="button" id="btnCreateClr" class="obs-btn obs-btn-accent obs-btn-full">Create Color Source</button>
      `,
      (root) => {
        root.querySelector('#btnCreateClr').addEventListener('click', async () => {
          const inputName = root.querySelector('#clrName').value.trim() || 'Color Backdrop';
          const color = hexToAbgr(root.querySelector('#clrHex').value);
          try {
            await state.client.call('CreateInput', {
              sceneName,
              inputName,
              inputKind: pickColorKind(),
              inputSettings: { color, width: 1920, height: 1080 },
              sceneItemEnabled: true,
            });
            closeModal();
            toast(`Added "${inputName}"`, 'success');
            refreshMonitors();
          } catch (err) {
            toast(err.message, 'error');
          }
        });
      }
    );
  }

  function openCreatePathSourceModal(kind) {
    const sceneName = activeEditScene();
    const isImg = kind === 'image';
    openModal(
      isImg ? 'Add Image from PC Path' : 'Add Media from Path / URL',
      `
      <label class="field-label"><span>Source Name</span><input type="text" id="psName" class="obs-input" value="${isImg ? 'PC Image' : 'PC Video'}" /></label>
      <label class="field-label"><span>${isImg ? 'Absolute File Path on OBS PC' : 'Local File Path or Stream URL'}</span><input type="text" id="psPath" class="obs-input" placeholder="${isImg ? 'C:\\Media\\logo.png or /home/user/logo.png' : 'https://... or /path/video.mp4'}" /></label>
      ${!isImg ? `<label class="checkbox-row"><input type="checkbox" id="psLoop" checked /><span>Loop media</span></label>` : ''}
      <button type="button" id="btnCreatePs" class="obs-btn obs-btn-accent obs-btn-full">Add Source</button>
      `,
      (root) => {
        root.querySelector('#btnCreatePs').addEventListener('click', async () => {
          const inputName = root.querySelector('#psName').value.trim() || 'Source';
          const val = root.querySelector('#psPath').value.trim();
          if (!val) return toast('Enter a file path or URL', 'error');
          const isUrl = /^https?:|^rtsp:|^rtmp:/i.test(val);
          const inputKind = isImg ? 'image_source' : 'ffmpeg_source';
          const inputSettings = isImg
            ? { file: val }
            : isUrl
              ? { input: val, is_local_file: false, looping: Boolean(root.querySelector('#psLoop')?.checked) }
              : { local_file: val, is_local_file: true, looping: Boolean(root.querySelector('#psLoop')?.checked) };
          try {
            await state.client.call('CreateInput', {
              sceneName,
              inputName,
              inputKind,
              inputSettings,
              sceneItemEnabled: true,
            });
            closeModal();
            toast(`Added "${inputName}"`, 'success');
          } catch (err) {
            toast(err.message, 'error');
          }
        });
      }
    );
  }

  // ---------------------------------------------------------------------------
  // Modals: Scene Options, Source Inspector & Filters, Audio Properties, Settings
  // ---------------------------------------------------------------------------

  function openSceneOptionsModal(sceneName) {
    openModal(
      `Scene: ${sceneName}`,
      `
      <label class="field-label">
        <span>Rename Scene</span>
        <div class="form-row">
          <input type="text" id="renameSceneInput" class="obs-input flex-1" value="${esc(sceneName)}" />
          <button type="button" id="btnRenameScene" class="obs-btn obs-btn-accent">Rename</button>
        </div>
      </label>
      <div class="form-row" style="margin-top:6px;">
        <button type="button" id="btnSetPgm" class="obs-btn flex-1">Send to Program</button>
        <button type="button" id="btnDeleteScene" class="obs-btn obs-btn-danger flex-1">Delete Scene</button>
      </div>
      `,
      (root) => {
        root.querySelector('#btnRenameScene').addEventListener('click', async () => {
          const newSceneName = root.querySelector('#renameSceneInput').value.trim();
          if (!newSceneName || newSceneName === sceneName) return;
          try {
            await state.client.call('SetSceneName', { sceneName, newSceneName });
            closeModal();
            toast('Scene renamed', 'success');
          } catch (err) {
            toast(err.message, 'error');
          }
        });
        root.querySelector('#btnSetPgm').addEventListener('click', async () => {
          await safeCall('SetCurrentProgramScene', { sceneName });
          closeModal();
        });
        root.querySelector('#btnDeleteScene').addEventListener('click', async () => {
          if (state.scenes.length <= 1) return toast('Cannot delete the only scene', 'error');
          try {
            await state.client.call('RemoveScene', { sceneName });
            closeModal();
            toast(`Deleted "${sceneName}"`, 'info');
          } catch (err) {
            toast(err.message, 'error');
          }
        });
      }
    );
  }

  async function openSourceInspectorModal(sceneName, item) {
    const [trRes, filterRes] = await Promise.all([
      safeCall('GetSceneItemTransform', { sceneName, sceneItemId: item.sceneItemId }),
      safeCall('GetSourceFilterList', { sourceName: item.sourceName }),
    ]);
    const tr = trRes?.sceneItemTransform || item.sceneItemTransform || {};
    const filters = filterRes?.filters || [];

    openModal(
      item.sourceName,
      `
      <div class="control-group" style="margin:0;">
        <div class="control-group-title">Transform</div>
        <div class="transform-grid">
          <label class="field-label"><span>Position X</span><input type="number" id="trPosX" class="obs-input" value="${Math.round(tr.positionX || 0)}" /></label>
          <label class="field-label"><span>Position Y</span><input type="number" id="trPosY" class="obs-input" value="${Math.round(tr.positionY || 0)}" /></label>
          <label class="field-label"><span>Scale X</span><input type="number" step="0.05" id="trScaleX" class="obs-input" value="${Number(tr.scaleX ?? 1).toFixed(2)}" /></label>
          <label class="field-label"><span>Scale Y</span><input type="number" step="0.05" id="trScaleY" class="obs-input" value="${Number(tr.scaleY ?? 1).toFixed(2)}" /></label>
          <label class="field-label"><span>Rotation (°)</span><input type="number" step="1" id="trRot" class="obs-input" value="${Math.round(tr.rotation || 0)}" /></label>
          <label class="field-label"><span>Crop Top</span><input type="number" id="trCropT" class="obs-input" value="${Math.round(tr.cropTop || 0)}" /></label>
          <label class="field-label"><span>Crop Bottom</span><input type="number" id="trCropB" class="obs-input" value="${Math.round(tr.cropBottom || 0)}" /></label>
          <label class="field-label"><span>Crop Left / Right</span><input type="number" id="trCropL" class="obs-input" value="${Math.round(tr.cropLeft || 0)}" /></label>
        </div>
        <div style="display:flex;gap:6px;margin-top:8px;">
          <button type="button" id="btnApplyTransform" class="obs-btn obs-btn-accent flex-1">Apply Transform</button>
          <button type="button" id="btnResetTransform" class="obs-btn">Reset</button>
        </div>
      </div>

      <div class="control-group" style="margin:0;">
        <div class="control-group-title">Filters (${filters.length})</div>
        <div id="modalFiltersList" style="display:flex;flex-direction:column;gap:5px;margin-bottom:8px;">
          ${filters.length
            ? filters.map((f) => `
              <div class="filter-row">
                <label class="checkbox-row" style="margin:0;flex:1;">
                  <input type="checkbox" data-flt-toggle="${esc(f.filterName)}" ${f.filterEnabled ? 'checked' : ''} />
                  <span><strong>${esc(f.filterName)}</strong></span>
                </label>
                <button type="button" class="obs-btn obs-btn-sm obs-btn-danger" data-flt-del="${esc(f.filterName)}">✕</button>
              </div>`).join('')
            : `<div style="color:var(--text-muted);font-size:11.5px;">No filters applied.</div>`}
        </div>
        <div class="form-row">
          <select id="newFilterKind" class="obs-select flex-1">
            <option value="color_filter_v2">Color Correction</option>
            <option value="chroma_key_filter_v2">Chroma Key</option>
            <option value="sharpness_filter_v2">Sharpen</option>
            <option value="gain_filter">Gain</option>
            <option value="noise_suppress_filter_v2">Noise Suppression</option>
            <option value="compressor_filter">Compressor</option>
            <option value="limiter_filter">Limiter</option>
          </select>
          <button type="button" id="btnAddFilter" class="obs-btn obs-btn-sm">+ Filter</button>
        </div>
      </div>

      <div class="form-row">
        <button type="button" id="btnDupItem" class="obs-btn flex-1">Duplicate</button>
        <button type="button" id="btnRemoveItem" class="obs-btn obs-btn-danger flex-1">Remove from Scene</button>
      </div>
      `,
      (root) => {
        root.querySelector('#btnApplyTransform').addEventListener('click', async () => {
          const patch = {
            positionX: Number(root.querySelector('#trPosX').value) || 0,
            positionY: Number(root.querySelector('#trPosY').value) || 0,
            scaleX: Number(root.querySelector('#trScaleX').value) || 1,
            scaleY: Number(root.querySelector('#trScaleY').value) || 1,
            rotation: Number(root.querySelector('#trRot').value) || 0,
            cropTop: Math.max(0, Number(root.querySelector('#trCropT').value) || 0),
            cropBottom: Math.max(0, Number(root.querySelector('#trCropB').value) || 0),
            cropLeft: Math.max(0, Number(root.querySelector('#trCropL').value) || 0),
            cropRight: Math.max(0, Number(root.querySelector('#trCropL').value) || 0),
          };
          try {
            await state.client.call('SetSceneItemTransform', {
              sceneName,
              sceneItemId: item.sceneItemId,
              sceneItemTransform: patch,
            });
            toast('Transform updated', 'success');
            refreshMonitors();
          } catch (err) {
            toast(err.message, 'error');
          }
        });

        root.querySelector('#btnResetTransform').addEventListener('click', async () => {
          await safeCall('SetSceneItemTransform', {
            sceneName,
            sceneItemId: item.sceneItemId,
            sceneItemTransform: { positionX: 0, positionY: 0, scaleX: 1, scaleY: 1, rotation: 0, cropTop: 0, cropBottom: 0, cropLeft: 0, cropRight: 0 },
          });
          toast('Transform reset', 'info');
          openSourceInspectorModal(sceneName, item);
        });

        root.querySelectorAll('[data-flt-toggle]').forEach((cb) => {
          cb.addEventListener('change', async () => {
            await safeCall('SetSourceFilterEnabled', {
              sourceName: item.sourceName,
              filterName: cb.dataset.fltToggle,
              filterEnabled: cb.checked,
            });
          });
        });

        root.querySelectorAll('[data-flt-del]').forEach((btn) => {
          btn.addEventListener('click', async () => {
            await safeCall('RemoveSourceFilter', { sourceName: item.sourceName, filterName: btn.dataset.fltDel });
            openSourceInspectorModal(sceneName, item);
          });
        });

        root.querySelector('#btnAddFilter').addEventListener('click', async () => {
          const sel = root.querySelector('#newFilterKind');
          const filterKind = sel.value;
          const filterName = `${sel.options[sel.selectedIndex].text} ${filters.length + 1}`;
          try {
            await state.client.call('CreateSourceFilter', { sourceName: item.sourceName, filterName, filterKind });
            toast(`Added ${filterName}`, 'success');
            openSourceInspectorModal(sceneName, item);
          } catch (err) {
            toast(err.message, 'error');
          }
        });

        root.querySelector('#btnDupItem').addEventListener('click', async () => {
          await safeCall('DuplicateSceneItem', { sceneName, sceneItemId: item.sceneItemId });
          closeModal();
          toast('Source duplicated', 'success');
        });

        root.querySelector('#btnRemoveItem').addEventListener('click', async () => {
          await safeCall('RemoveSceneItem', { sceneName, sceneItemId: item.sceneItemId });
          closeModal();
          toast(`Removed "${item.sourceName}"`, 'info');
        });
      }
    );
  }

  async function openAudioPropertiesModal(inputName) {
    const [syncRes, balRes, monRes, trkRes] = await Promise.all([
      safeCall('GetInputAudioSyncOffset', { inputName }),
      safeCall('GetInputAudioBalance', { inputName }),
      safeCall('GetInputAudioMonitorType', { inputName }),
      safeCall('GetInputAudioTracks', { inputName }),
    ]);
    const syncOffset = syncRes?.inputAudioSyncOffset || 0;
    const balance = balRes?.inputAudioBalance ?? 0.5;
    const monitorType = monRes?.monitorType || 'OBS_MONITORING_TYPE_NONE';
    const tracks = trkRes?.inputAudioTracks || { 1: true, 2: false, 3: false, 4: false, 5: false, 6: false };

    openModal(
      `Audio: ${inputName}`,
      `
      <label class="field-label">
        <span>Audio Monitoring</span>
        <select id="audMonitor" class="obs-select">
          <option value="OBS_MONITORING_TYPE_NONE" ${monitorType === 'OBS_MONITORING_TYPE_NONE' ? 'selected' : ''}>Monitor Off</option>
          <option value="OBS_MONITORING_TYPE_MONITOR_ONLY" ${monitorType === 'OBS_MONITORING_TYPE_MONITOR_ONLY' ? 'selected' : ''}>Monitor Only (mute output)</option>
          <option value="OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT" ${monitorType === 'OBS_MONITORING_TYPE_MONITOR_AND_OUTPUT' ? 'selected' : ''}>Monitor and Output</option>
        </select>
      </label>
      <label class="field-label">
        <span>Sync Offset (ms)</span>
        <input type="number" id="audSync" class="obs-input" value="${syncOffset}" step="10" />
      </label>
      <label class="field-label">
        <span>Pan / Balance (L ↔ R): <strong id="audBalLbl">${Math.round(balance * 100)}%</strong></span>
        <input type="range" id="audBalance" min="0" max="100" value="${Math.round(balance * 100)}" style="accent-color:var(--accent);" />
      </label>
      <div class="field-label">
        <span>Audio Tracks</span>
        <div class="tracks-grid">
          ${[1, 2, 3, 4, 5, 6].map((n) => `
            <label class="track-chip">
              <input type="checkbox" data-aud-track="${n}" ${tracks[n] ? 'checked' : ''} />
              <span>Track ${n}</span>
            </label>`).join('')}
        </div>
      </div>
      <button type="button" id="btnSaveAudioProps" class="obs-btn obs-btn-accent obs-btn-full">Save Audio Properties</button>
      `,
      (root) => {
        root.querySelector('#audBalance').addEventListener('input', (e) => {
          root.querySelector('#audBalLbl').textContent = `${e.target.value}%`;
        });
        root.querySelector('#btnSaveAudioProps').addEventListener('click', async () => {
          const newTracks = {};
          root.querySelectorAll('[data-aud-track]').forEach((cb) => {
            newTracks[cb.dataset.audTrack] = cb.checked;
          });
          await Promise.all([
            safeCall('SetInputAudioMonitorType', { inputName, monitorType: root.querySelector('#audMonitor').value }),
            safeCall('SetInputAudioSyncOffset', { inputName, inputAudioSyncOffset: Number(root.querySelector('#audSync').value) || 0 }),
            safeCall('SetInputAudioBalance', { inputName, inputAudioBalance: Number(root.querySelector('#audBalance').value) / 100 }),
            safeCall('SetInputAudioTracks', { inputName, inputAudioTracks: newTracks }),
          ]);
          closeModal();
          toast('Audio properties saved', 'success');
        });
      }
    );
  }

  function openSettingsModal() {
    const customHelper = localStorage.getItem('d_obs_controller_helper_url') || '';
    openModal(
      'App & Helper Server Settings',
      `
      <div class="helper-note">
        <strong>Media Upload Server:</strong><br/>
        ${mediaManager.hasServer()
          ? `Connected to <code>${esc(mediaManager.helperBaseUrl)}</code>`
          : `Not configured — uploads work in local Demo preview mode. Run <code>node server.js</code> or <code>python3 obs-media-helper.py</code> on your OBS PC for real uploads.`}
      </div>
      <label class="field-label">
        <span>Custom Media Helper URL (optional)</span>
        <input type="url" id="customHelperUrl" class="obs-input" placeholder="http://192.168.1.50:8081" value="${esc(customHelper)}" />
      </label>
      <div style="display:flex;gap:8px;">
        <button type="button" id="btnSaveHelper" class="obs-btn obs-btn-accent flex-1">Save Helper URL</button>
        <button type="button" id="btnClearHelper" class="obs-btn">Reset</button>
      </div>
      <div class="control-group" style="margin:0;">
        <div class="control-group-title">Server Info</div>
        <div style="font-family:var(--font-mono);font-size:11px;color:var(--text-secondary);line-height:1.6;">
          Mode: ${state.client?.isDemo ? 'Demo Studio Simulator' : 'Live OBS WebSocket v5'}<br/>
          OBS Host: ${esc(state.client?.serverInfo?.host || '—')}:${esc(state.client?.serverInfo?.port || '—')}<br/>
          OBS Version: ${esc(state.client?.serverInfo?.obsStudioVersion || '—')}<br/>
          WS Version: ${esc(state.client?.serverInfo?.obsWebSocketVersion || '—')}
        </div>
      </div>
      <button type="button" id="btnSettingsConnect" class="obs-btn obs-btn-full">Open Auto-Detect / Switch Server</button>
      `,
      (root) => {
        root.querySelector('#btnSaveHelper').addEventListener('click', async () => {
          const val = root.querySelector('#customHelperUrl').value.trim().replace(/\/+$/, '');
          localStorage.setItem('d_obs_controller_helper_url', val);
          await discovery.detectCompanion(val);
          await refreshMediaLibrary();
          toast('Helper server URL updated', 'success');
          closeModal();
        });
        root.querySelector('#btnClearHelper').addEventListener('click', async () => {
          localStorage.removeItem('d_obs_controller_helper_url');
          await discovery.detectCompanion();
          await refreshMediaLibrary();
          toast('Helper URL reset to auto-detect', 'info');
          closeModal();
        });
        root.querySelector('#btnSettingsConnect').addEventListener('click', () => openConnectModal());
      }
    );
  }

  // ---------------------------------------------------------------------------
  // Global UI Event Wiring
  // ---------------------------------------------------------------------------

  $('serverBadgeBtn').addEventListener('click', openConnectModal);
  $('connectBtn').addEventListener('click', openConnectModal);
  $('btnSwitchServer').addEventListener('click', openConnectModal);
  $('openSettingsBtn').addEventListener('click', openSettingsModal);

  $('quickMediaBtn').addEventListener('click', openAddSourceModal);
  $('addSourceBtn').addEventListener('click', openAddSourceModal);
  $('stripUploadImageBtn').addEventListener('click', () => $('hiddenImageInput').click());
  $('stripUploadVideoBtn').addEventListener('click', () => $('hiddenVideoInput').click());
  $('stripAddTextBtn').addEventListener('click', openCreateTextModal);
  $('mediaUploadFromTabBtn').addEventListener('click', () => $('hiddenAnyMediaInput').click());
  $('openMediaLibraryBtn').addEventListener('click', () => switchDock('media'));
  $('refreshMediaBtn').addEventListener('click', () => { refreshMediaLibrary(); refreshMediaControls(); });

  $('hiddenImageInput').addEventListener('change', (e) => { handlePickedFile(e.target.files?.[0]); e.target.value = ''; });
  $('hiddenVideoInput').addEventListener('change', (e) => { handlePickedFile(e.target.files?.[0]); e.target.value = ''; });
  $('hiddenAnyMediaInput').addEventListener('change', (e) => { handlePickedFile(e.target.files?.[0]); e.target.value = ''; });

  $('scenesViewToggle').addEventListener('click', () => {
    state.scenesGridView = !state.scenesGridView;
    renderScenes();
  });

  $('addSceneBtn').addEventListener('click', () => {
    openModal(
      'Create New Scene',
      `
      <label class="field-label"><span>Scene Name</span><input type="text" id="newSceneName" class="obs-input" placeholder="e.g. BRB Camera" /></label>
      <button type="button" id="btnDoAddScene" class="obs-btn obs-btn-accent obs-btn-full">Create Scene</button>
      `,
      (root) => {
        const inp = root.querySelector('#newSceneName');
        inp.focus();
        root.querySelector('#btnDoAddScene').addEventListener('click', async () => {
          const name = inp.value.trim();
          if (!name) return;
          try {
            await state.client.call('CreateScene', { sceneName: name });
            closeModal();
            toast(`Scene "${name}" created`, 'success');
          } catch (err) {
            toast(err.message, 'error');
          }
        });
      }
    );
  });

  // Studio mode & transitions
  async function toggleStudioMode() {
    await safeCall('SetStudioModeEnabled', { studioModeEnabled: !state.studioMode });
  }
  $('studioModeTopBtn').addEventListener('click', toggleStudioMode);
  $('btnStudioMode').addEventListener('click', toggleStudioMode);
  $('btnTransition').addEventListener('click', async () => {
    await safeCall('SetTBarPosition', { position: 0, release: true });
    await safeCall('TriggerStudioModeTransition');
    $('tbarSlider').value = 0;
  });
  $('btnCut').addEventListener('click', async () => {
    const prev = state.currentTransition;
    await safeCall('SetTBarPosition', { position: 0, release: true });
    await safeCall('SetCurrentSceneTransition', { transitionName: 'Cut' });
    await safeCall('TriggerStudioModeTransition');
    $('tbarSlider').value = 0;
    if (prev && prev !== 'Cut') {
      setTimeout(() => safeCall('SetCurrentSceneTransition', { transitionName: prev }), 150);
    }
  });

  $('tbarSlider').addEventListener('input', (e) => {
    safeCall('SetTBarPosition', { position: Number(e.target.value) / 100, release: false });
  });
  $('tbarSlider').addEventListener('change', async (e) => {
    const v = Number(e.target.value);
    if (v >= 98) {
      await safeCall('SetTBarPosition', { position: 1, release: true });
      e.target.value = 0;
      refreshMonitors();
    } else if (v <= 2) {
      await safeCall('SetTBarPosition', { position: 0, release: true });
      e.target.value = 0;
    } else {
      // Stay right where dragged and hold OBS T-bar at exact position
      await safeCall('SetTBarPosition', { position: v / 100, release: false });
    }
  });

  $('transitionSelect').addEventListener('change', (e) => safeCall('SetCurrentSceneTransition', { transitionName: e.target.value }));
  $('quickTransitionSelect').addEventListener('change', (e) => safeCall('SetCurrentSceneTransition', { transitionName: e.target.value }));
  $('transitionDurationInput').addEventListener('change', (e) => safeCall('SetCurrentSceneTransitionDuration', { transitionDuration: Number(e.target.value) || 300 }));

  // Primary Controls Dock
  $('btnStream').addEventListener('click', () => safeCall('ToggleStream'));
  $('btnRecord').addEventListener('click', () => safeCall('ToggleRecord'));
  $('btnPauseRecord').addEventListener('click', () => safeCall('ToggleRecordPause'));
  $('btnSplitRecord').addEventListener('click', async () => {
    await safeCall('SplitRecordFile');
    toast('Split recording file requested', 'info');
  });
  $('btnVirtualCam').addEventListener('click', () => safeCall('ToggleVirtualCam'));
  $('btnReplayBuffer').addEventListener('click', () => safeCall('ToggleReplayBuffer'));
  $('btnSaveReplay').addEventListener('click', () => safeCall('SaveReplayBuffer'));

  $('profileSelect').addEventListener('change', (e) => safeCall('SetCurrentProfile', { profileName: e.target.value }));
  $('collectionSelect').addEventListener('change', (e) => safeCall('SetCurrentSceneCollection', { sceneCollectionName: e.target.value }));

  $('previewRateSelect').addEventListener('change', (e) => {
    state.previewIntervalMs = Number(e.target.value);
    startPollingLoops();
    if (state.previewIntervalMs === 0) {
      $('programPlaceholder').hidden = false;
      $('programPlaceholder').textContent = 'Preview paused';
    } else {
      refreshMonitors();
    }
  });

  $('muteAllBtn').addEventListener('click', async () => {
    state.allMutedToggle = !state.allMutedToggle;
    $('muteAllBtn').textContent = state.allMutedToggle ? 'Unmute All' : 'Mute All';
    await Promise.all(
      state.audioInputs.map((a) => safeCall('SetInputMute', { inputName: a.name, inputMuted: state.allMutedToggle }))
    );
  });

  // Fullscreen monitor
  $('fullscreenPreviewBtn').addEventListener('click', () => {
    state.fullscreenTarget = 'program';
    $('fullscreenTitle').textContent = `PROGRAM · ${state.currentProgramScene}`;
    $('fullscreenImg').src = $('programImg').src;
    $('fullscreenOverlay').hidden = false;
  });
  $('closeFullscreenBtn').addEventListener('click', () => {
    state.fullscreenTarget = null;
    $('fullscreenOverlay').hidden = true;
  });

  // ---------------------------------------------------------------------------
  // Bootstrap
  // ---------------------------------------------------------------------------

  async function init() {
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('/sw.js').catch(() => {});
    }

    const customHelper = localStorage.getItem('d_obs_controller_helper_url') || '';
    await discovery.detectCompanion(customHelper);

    // Start in Demo Studio immediately so the interface is alive & gorgeous right away;
    // users can tap "Connect" to auto-detect & switch to any OBS server on their network.
    await connectDemo();
  }

  init();
})();
