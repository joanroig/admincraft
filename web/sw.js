/* Admincraft service worker.
 *
 * Flutter's own service worker is deprecated and now unregisters itself on
 * activation, so caching has to be handled here.
 *
 * Every same-origin request goes to the network first and falls back to the
 * cache only when the network fails. Flutter's build files keep the same URLs
 * from one deployment to the next, so serving them from cache first ran each
 * launch on the previous build and left installed iOS web apps behind. The
 * browser's HTTP cache still revalidates unchanged files with their ETag, so a
 * normal launch does not download the app again.
 *
 * Bump CACHE_VERSION to discard everything cached by a previous version.
 */
'use strict';

const CACHE_VERSION = 'v3';
const CACHE_NAME = `admincraft-${CACHE_VERSION}`;

self.addEventListener('install', (event) => {
  // Take over as soon as possible rather than waiting for every tab to close.
  event.waitUntil(self.skipWaiting());
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      const names = await caches.keys();
      await Promise.all(
        names.filter((name) => name !== CACHE_NAME).map((name) => caches.delete(name))
      );
      await self.clients.claim();
    })()
  );
});

/** Keeps a copy of a successful same-origin response for offline use. */
async function store(request, response) {
  if (!response || !response.ok || response.type !== 'basic') return;
  const cache = await caches.open(CACHE_NAME);
  await cache.put(request, response);
}

async function networkFirst(request, waitUntil) {
  try {
    const response = await fetch(request);
    // Clone before yielding: the browser may start consuming the original
    // response as soon as respondWith receives it. The cache write continues
    // in the background so a cold visitor never waits for Cache Storage.
    waitUntil(store(request, response.clone()).catch(() => undefined));
    return response;
  } catch (e) {
    const cached = await caches.match(request);
    if (cached) return cached;
    throw e;
  }
}

self.addEventListener('fetch', (event) => {
  const request = event.request;

  // Only GET, only this origin. Anything else (the WebSocket, other hosts)
  // must reach the network untouched.
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  event.respondWith(networkFirst(request, (promise) => event.waitUntil(promise)));
});
