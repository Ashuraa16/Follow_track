(function () {
  "use strict";

  const DB_NAME = "follow-track-guest";
  const DB_VERSION = 1;
  const TRACK_STORE = "tracks";
  const META_STORE = "meta";
  const INDEX_KEY = "ft_guest_track_index_v1";
  const ACTIVE_KEY = "ft_guest_active_track_v1";
  let databasePromise = null;

  function clone(value) {
    if (typeof structuredClone === "function") return structuredClone(value);
    return JSON.parse(JSON.stringify(value));
  }

  function openDatabase() {
    if (databasePromise) return databasePromise;
    databasePromise = new Promise((resolve, reject) => {
      if (!("indexedDB" in window)) {
        reject(new Error("IndexedDB is not available in this browser."));
        return;
      }
      const request = indexedDB.open(DB_NAME, DB_VERSION);
      request.onupgradeneeded = () => {
        const db = request.result;
        if (!db.objectStoreNames.contains(TRACK_STORE)) {
          db.createObjectStore(TRACK_STORE, { keyPath: "trackId" });
        }
        if (!db.objectStoreNames.contains(META_STORE)) {
          db.createObjectStore(META_STORE, { keyPath: "key" });
        }
      };
      request.onsuccess = () => {
        const db = request.result;
        db.onversionchange = () => db.close();
        resolve(db);
      };
      request.onerror = () => reject(request.error || new Error("Could not open browser storage."));
      request.onblocked = () => reject(new Error("Browser storage is busy in another Follow Track tab. Close the other tab and retry."));
    });
    return databasePromise;
  }

  function runTransaction(storeName, mode, operation) {
    return openDatabase().then(db => new Promise((resolve, reject) => {
      const transaction = db.transaction(storeName, mode);
      const store = transaction.objectStore(storeName);
      let result;
      try {
        result = operation(store);
      } catch (error) {
        transaction.abort();
        reject(error);
        return;
      }
      transaction.oncomplete = () => resolve(result?.result);
      transaction.onerror = () => reject(transaction.error || new Error("Browser storage transaction failed."));
      transaction.onabort = () => reject(transaction.error || new Error("Browser storage transaction was cancelled."));
    }));
  }

  function readFallbackIndex() {
    try {
      const value = JSON.parse(localStorage.getItem(INDEX_KEY) || "[]");
      return Array.isArray(value) ? value.filter(x => typeof x === "string") : [];
    } catch {
      return [];
    }
  }

  function saveFallbackIndex(ids) {
    localStorage.setItem(INDEX_KEY, JSON.stringify([...new Set(ids)]));
  }

  async function saveTrack(record) {
    if (!record || typeof record.trackId !== "string" || !record.trackId) {
      throw new Error("A valid track ID is required for local progress storage.");
    }
    const value = {
      ...clone(record),
      schemaVersion: 1,
      updatedAt: new Date().toISOString()
    };
    try {
      await runTransaction(TRACK_STORE, "readwrite", store => store.put(value));
      return { storage: "indexeddb", updatedAt: value.updatedAt };
    } catch (error) {
      try {
        localStorage.setItem("ft_guest_track_" + value.trackId, JSON.stringify(value));
        saveFallbackIndex([...readFallbackIndex(), value.trackId]);
        return { storage: "localstorage", updatedAt: value.updatedAt };
      } catch (fallbackError) {
        throw new Error(fallbackError?.name === "QuotaExceededError"
          ? "Browser storage is full. Export a backup or free device storage before continuing."
          : (error?.message || "Could not save guest progress."));
      }
    }
  }

  async function getTrack(trackId) {
    try {
      const value = await runTransaction(TRACK_STORE, "readonly", store => store.get(trackId));
      if (value) return value;
    } catch {
      // Fall back for browsers where IndexedDB is unavailable.
    }
    try {
      const raw = localStorage.getItem("ft_guest_track_" + trackId);
      return raw ? JSON.parse(raw) : null;
    } catch {
      return null;
    }
  }

  async function listTracks() {
    const byId = new Map();
    try {
      const values = await runTransaction(TRACK_STORE, "readonly", store => store.getAll());
      if (Array.isArray(values)) values.forEach(value => {
        if (value?.trackId) byId.set(value.trackId, value);
      });
    } catch {
      // Merge the localStorage fallback below.
    }
    readFallbackIndex().forEach(id => {
      if (byId.has(id)) return;
      try {
        const value = JSON.parse(localStorage.getItem("ft_guest_track_" + id) || "null");
        if (value?.trackId) byId.set(value.trackId, value);
      } catch {
        // Ignore an unreadable fallback record; do not hide other tracks.
      }
    });
    return [...byId.values()].sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  }

  async function deleteTrack(trackId) {
    try {
      await runTransaction(TRACK_STORE, "readwrite", store => store.delete(trackId));
    } catch {
      // Continue to clear the fallback copy.
    }
    try {
      localStorage.removeItem("ft_guest_track_" + trackId);
      saveFallbackIndex(readFallbackIndex().filter(id => id !== trackId));
    } catch {
      // IndexedDB deletion already succeeded where available.
    }
    if (await getActiveTrackId() === trackId) await setActiveTrackId(null);
  }

  async function setActiveTrackId(trackId) {
    try {
      await runTransaction(META_STORE, "readwrite", store => store.put({ key: "activeTrackId", value: trackId || null }));
    } catch {
      // localStorage fallback below
    }
    try {
      if (trackId) localStorage.setItem(ACTIVE_KEY, trackId);
      else localStorage.removeItem(ACTIVE_KEY);
    } catch {
      // IndexedDB is the primary store.
    }
  }

  async function getActiveTrackId() {
    try {
      const value = await runTransaction(META_STORE, "readonly", store => store.get("activeTrackId"));
      if (value?.value) return value.value;
    } catch {
      // localStorage fallback below
    }
    try { return localStorage.getItem(ACTIVE_KEY); }
    catch { return null; }
  }

  async function requestPersistentStorage() {
    if (!navigator.storage?.persist) return false;
    try { return await navigator.storage.persist(); }
    catch { return false; }
  }

  async function exportAll() {
    const tracks = await listTracks();
    return {
      format: "follow-track-guest-backup",
      schemaVersion: 1,
      exportedAt: new Date().toISOString(),
      tracks: clone(tracks)
    };
  }

  async function importBackup(backup) {
    if (!backup || backup.format !== "follow-track-guest-backup"
      || backup.schemaVersion !== 1 || !Array.isArray(backup.tracks)) {
      throw new Error("This is not a supported Follow Track guest backup.");
    }
    const results = [];
    for (const track of backup.tracks) {
      if (!track || typeof track.trackId !== "string" || !track.pack || !track.progress) continue;
      results.push(await saveTrack(track));
    }
    return results.length;
  }

  window.FollowTrackGuestStore = Object.freeze({
    saveTrack,
    getTrack,
    listTracks,
    deleteTrack,
    setActiveTrackId,
    getActiveTrackId,
    requestPersistentStorage,
    exportAll,
    importBackup
  });
})();
