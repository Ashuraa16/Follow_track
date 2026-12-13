import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";
import test from "node:test";

class MemoryStorage {
  #items = new Map();
  getItem(key) { return this.#items.has(String(key)) ? this.#items.get(String(key)) : null; }
  setItem(key, value) { this.#items.set(String(key), String(value)); }
  removeItem(key) { this.#items.delete(String(key)); }
  clear() { this.#items.clear(); }
}

async function createStore() {
  const source = await readFile(new URL("../assets/js/core/guest-storage.js", import.meta.url), "utf8");
  const storage = new MemoryStorage();
  const window = { localStorage: storage };
  runInNewContext(source, {
    window,
    localStorage: storage,
    navigator: {},
    Date,
    JSON,
    Promise,
    Map,
    Set,
    structuredClone,
    console
  });
  return { store: window.FollowTrackGuestStore, storage };
}

test("guest storage falls back to localStorage and supports backup restore", async () => {
  const { store } = await createStore();
  const first = {
    trackId: "track-public-001",
    title: "Guest track",
    contentVersion: 4,
    pack: { format: "learning-quest-content", modules: [] },
    progress: { topics: [0, 2], completedTasks: [1] },
    position: { module: 0, topic: 2 }
  };

  const saved = await store.saveTrack(first);
  assert.equal(saved.storage, "localstorage");

  const restored = await store.getTrack(first.trackId);
  assert.equal(restored.trackId, first.trackId);
  assert.deepEqual(JSON.parse(JSON.stringify(restored.progress)), first.progress);

  const tracks = await store.listTracks();
  assert.equal(tracks.length, 1);

  const backup = await store.exportAll();
  assert.equal(backup.format, "follow-track-guest-backup");
  assert.equal(backup.tracks.length, 1);

  const { store: secondStore } = await createStore();
  const imported = await secondStore.importBackup({
    ...backup,
    tracks: backup.tracks.map(track => ({ ...track, trackId: "track-restored-002" }))
  });
  assert.equal(imported, 1);
  assert.equal((await secondStore.getTrack("track-restored-002")).trackId, "track-restored-002");
});

test("guest active-track metadata and deletion are consistent", async () => {
  const { store } = await createStore();
  await store.saveTrack({
    trackId: "track-public-003",
    pack: { format: "learning-quest-content", modules: [] },
    progress: { topics: [] }
  });

  await store.setActiveTrackId("track-public-003");
  assert.equal(await store.getActiveTrackId(), "track-public-003");

  await store.deleteTrack("track-public-003");
  assert.equal(await store.getTrack("track-public-003"), null);
  assert.equal(await store.getActiveTrackId(), null);
  assert.equal((await store.listTracks()).length, 0);
});
