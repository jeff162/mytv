// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Lets the installed web build open with no connection.
//
// - App files are fetched network first, so a reachable server always
//   delivers the current build, and a cached copy is used when the server
//   cannot be reached. Every file the app loaded is cached as it passes
//   through, so the first online launch fills the cache with whatever this
//   browser needs (Safari and Chrome load different rendering engines).
// - The font comes from Google on first use and is cached the same way.
// - /api is never cached. The app keeps its data in its own database and
//   syncs when the server answers.
// - A server that does not answer (away from home, say) would otherwise
//   hold every file until the browser gives up, so a cached copy wins
//   after NETWORK_WAIT_MS.
// - build.json is never cached: the app reads it to learn whether the
//   server holds a newer build than the one running.
// - A request made with cache 'reload' waits for the network and for the
//   cached copy to be replaced. The app's Reload to update refetches every
//   cached file that way before reloading the page, so the reload finds
//   only new files; with the cached copy allowed to win the race, a slow
//   download would leave the old file in place.
const CACHE = 'mytv-web-v1';
const NETWORK_WAIT_MS = 4000;
const SHELL = ['./', 'index.html', 'flutter_bootstrap.js', 'main.dart.js', 'manifest.json'];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(CACHE)
      .then((cache) => cache.addAll(SHELL))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  const sameOrigin = url.origin === self.location.origin;
  const isFont = url.hostname === 'fonts.gstatic.com' || url.hostname === 'fonts.googleapis.com';
  if (sameOrigin && url.pathname.startsWith('/api/')) return;
  if (sameOrigin && url.pathname.endsWith('/build.json')) return;
  if (!sameOrigin && !isFont) return;
  event.respondWith(networkFirst(request, sameOrigin));
});

async function networkFirst(request, sameOrigin) {
  const cache = await caches.open(CACHE);
  if (request.cache === 'reload') {
    const response = await fetch(request);
    if (response.ok || response.type === 'opaque') {
      await cache.put(request, response.clone());
    }
    return response;
  }

  const cachedCopy = () =>
    cache
      .match(request, { ignoreSearch: sameOrigin })
      .then((hit) => hit || (request.mode === 'navigate' ? cache.match('index.html') : undefined));

  const network = fetch(request).then((response) => {
    if (response.ok || response.type === 'opaque') {
      cache.put(request, response.clone());
    }
    return response;
  });

  const cached = await cachedCopy();
  if (!cached) return network;

  const timeout = new Promise((resolve) => setTimeout(() => resolve(cached), NETWORK_WAIT_MS));
  return Promise.race([network.catch(() => cached), timeout]);
}
