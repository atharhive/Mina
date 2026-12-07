// This domain served the citizen and responder apps before. Their service worker stays in the
// browsers that visited and keeps showing them. This one replaces it, deletes the saved files,
// removes itself and reloads the page. Saved reports (IndexedDB) are not touched.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil((async () => {
  for (const key of await caches.keys()) await caches.delete(key);
  await self.registration.unregister();
  for (const client of await self.clients.matchAll({ type: "window" })) client.navigate(client.url);
})()));
