const CACHE = 'jotcalc-cache-v6'
// Scope-relative: at the root this resolves to '/' and '/index.html' exactly
// as before; under a subpath (for example example.com/jotcalc/) it resolves to the app's
// own shell instead of the host's root page — absolute paths would precache
// and offline-fallback to whatever sits at the domain root (hit 2026-09-06
// preparing the public deploy: the parking page).
const SCOPE = new URL('./', self.location.href)
const INDEX_URL = new URL('index.html', SCOPE).href
const PRECACHE = [SCOPE.href, INDEX_URL]

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(PRECACHE)).then(() => self.skipWaiting())
  )
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim())
  )
})

/**
 * Navigations are NETWORK-FIRST: every online load gets fresh HTML, so a
 * redeploy (new hashed assets, old ones wiped) never pairs stale cached
 * markup with deleted files — the QA-2 blank screen, where the cached
 * index.html requested a 404 asset and `serve -s` answered text/html that
 * failed as a module. Cached HTML is the OFFLINE fallback only.
 *
 * Other same-origin GETs are STALE-WHILE-REVALIDATE into a runtime cache:
 * the first online visit fills it, so the offline fallback's HTML finds its
 * hashed assets in the cache and offline reloads still render.
 */
self.addEventListener('fetch', (event) => {
  const { request } = event
  if (request.method !== 'GET') return
  const url = new URL(request.url)
  if (url.origin !== self.location.origin) return
  // The update check must always see the server's current file.
  if (url.pathname.endsWith('/version.json')) return

  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request)
        .then((response) => {
          const copy = response.clone()
          caches.open(CACHE).then((cache) => cache.put(request, copy))
          return response
        })
        .catch(() => caches.match(request).then((cached) => cached || caches.match(INDEX_URL)))
    )
    return
  }

  event.respondWith(
    caches.match(request).then((cached) => {
      const network = fetch(request)
        .then((response) => {
          if (response.ok) {
            const copy = response.clone()
            caches.open(CACHE).then((cache) => cache.put(request, copy))
          }
          return response
        })
        .catch(() => {
          if (cached) return cached
          throw new Error('offline and not cached')
        })
      return cached || network
    })
  )
})
