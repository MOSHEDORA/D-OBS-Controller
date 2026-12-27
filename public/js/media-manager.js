/**
 * Dual-Mode Media Manager for Images & Videos
 * Supports:
 *  1) Uploading to Companion Server (returns BOTH localPath for native OBS
 *     image_source/ffmpeg_source AND httpUrl for zero-config streaming)
 *  2) Standalone Demo/Preview local blob references
 */
(function (global) {
  'use strict';

  class OBSMediaManager {
    constructor(discovery) {
      this.discovery = discovery;
      this.demoLibrary = [];
    }

    get helperBaseUrl() {
      const custom = localStorage.getItem('d_obs_controller_helper_url') || '';
      if (custom.trim()) return custom.trim().replace(/\/+$/, '');
      return this.discovery.companionBaseUrl || '';
    }

    hasServer() {
      return Boolean(this.helperBaseUrl);
    }

    async listMedia() {
      if (!this.helperBaseUrl) return { mediaDir: 'Browser Session (Demo)', items: [...this.demoLibrary] };
      const res = await fetch(`${this.helperBaseUrl}/api/media`);
      if (!res.ok) throw new Error('Unable to load media library from helper server');
      return res.json();
    }

    uploadFile(file, onProgress) {
      // If running with companion / Python helper server, stream directly to disk
      if (this.helperBaseUrl) {
        return new Promise((resolve, reject) => {
          const xhr = new XMLHttpRequest();
          xhr.open('POST', `${this.helperBaseUrl}/api/media/upload`, true);
          xhr.setRequestHeader('X-Filename', encodeURIComponent(file.name));
          xhr.setRequestHeader('Content-Type', file.type || 'application/octet-stream');

          xhr.upload.onprogress = (ev) => {
            if (ev.lengthComputable && typeof onProgress === 'function') {
              onProgress(Math.round((ev.loaded / ev.total) * 100), ev.loaded, ev.total);
            }
          };

          xhr.onload = () => {
            try {
              const data = JSON.parse(xhr.responseText);
              if (xhr.status >= 200 && xhr.status < 300 && data.item) {
                resolve(data.item);
              } else {
                reject(new Error(data.error || `Upload failed (${xhr.status})`));
              }
            } catch (_) {
              reject(new Error(`Invalid server response (${xhr.status})`));
            }
          };

          xhr.onerror = () => reject(new Error('Network error during media upload'));
          xhr.send(file);
        });
      }

      // Fallback: browser-local blob object (works cleanly in Demo Mode)
      const blobUrl = URL.createObjectURL(file);
      const isVideo = file.type.startsWith('video/');
      const isImage = file.type.startsWith('image/');
      const item = {
        id: 'local_' + Date.now(),
        filename: file.name,
        originalName: file.name,
        kind: isImage ? 'image' : isVideo ? 'video' : 'audio',
        mimeType: file.type || 'application/octet-stream',
        size: file.size,
        uploadedAt: new Date().toISOString(),
        localPath: '',
        httpUrl: blobUrl,
        previewUrl: blobUrl,
        isLocalOnly: true,
      };
      this.demoLibrary.unshift(item);
      if (typeof onProgress === 'function') onProgress(100, file.size, file.size);
      return Promise.resolve(item);
    }

    async deleteFile(filename) {
      if (!this.helperBaseUrl) {
        this.demoLibrary = this.demoLibrary.filter((i) => i.filename !== filename);
        return { deleted: filename };
      }
      const res = await fetch(`${this.helperBaseUrl}/api/media/${encodeURIComponent(filename)}`, {
        method: 'DELETE',
      });
      if (!res.ok) throw new Error('Delete failed');
      return res.json();
    }

    formatBytes(bytes) {
      if (!bytes) return '0 B';
      const units = ['B', 'KB', 'MB', 'GB'];
      const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
      return `${(bytes / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${units[i]}`;
    }
  }

  global.OBSMediaManager = OBSMediaManager;
})(window);
