// Service worker: the page opens with the server down (unsaved edits wait in the browser,
// lib/src/tab_copies.dart). The server stamps the build id into this file, so a new build is a new
// worker: it takes over at once and the pages reload (lib/src/build_watch.dart).
// Files go network first, so a tab always runs the newest build; the cache answers only when the
// network does not. Nothing under /api/ is ever kept.
const CACHE = 'ds-__BUILD__'
const PAGE = [
  '/', '/d/', '/flutter_bootstrap.js', '/main.dart.js', '/canvaskit/canvaskit.js', '/canvaskit/canvaskit.wasm',
  '/canvaskit/chromium/canvaskit.js', '/canvaskit/chromium/canvaskit.wasm',
  '/assets/AssetManifest.bin.json', '/assets/FontManifest.json',
]
const keyOf = (url) => {
  const u = new URL(url, self.location.origin)
  return u.origin + u.pathname
}
const isKept = (u) =>
  u.origin === self.location.origin && !u.pathname.startsWith('/api/') && u.pathname !== '/version' && u.pathname !== '/sw.js'

async function keep(cache, path) {
  const resp = await fetch(path, { cache: 'reload' })
  if (!resp.ok) throw new Error(`${resp.status} ${path}`)
  await cache.put(keyOf(path), resp.clone())
  return resp
}

async function precache() {
  const cache = await caches.open(CACHE)
  await Promise.all(PAGE.map((path) => keep(cache, path)))
  // The fonts are named in their manifest; the languages by the server.
  const families = await (await cache.match(keyOf('/assets/FontManifest.json'))).json()
  const fonts = families.flatMap((family) => family.fonts.map((font) => `/assets/${font.asset}`))
  const { locales } = await (await fetch('/api/locales')).json()
  await Promise.all([...fonts, ...locales.map((tag) => `/locales/${tag}.json`)].map((path) => keep(cache, path)))
}

async function dropOld() {
  const names = await caches.keys()
  await Promise.all(names.filter((name) => name !== CACHE).map((name) => caches.delete(name)))
  await self.clients.claim()
}

async function answer(event) {
  const cache = await caches.open(CACHE)
  const key = keyOf(event.request.url)
  try {
    const resp = await fetch(event.request)
    if (resp.ok) event.waitUntil(cache.put(key, resp.clone()))
    return resp
  } catch (err) {
    const hit = await cache.match(key)
    if (hit) return hit
    throw err
  }
}

self.addEventListener('install', (event) => {
  event.waitUntil(precache().then(() => self.skipWaiting()))
})
self.addEventListener('activate', (event) => {
  event.waitUntil(dropOld())
})
self.addEventListener('fetch', (event) => {
  if (event.request.method === 'GET' && isKept(new URL(event.request.url))) event.respondWith(answer(event))
})
