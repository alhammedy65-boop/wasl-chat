const CACHE = 'wasl-v4';
const SHELL = ['./', './index.html', './manifest.webmanifest', './icon-192.png', './icon-512.png'];

self.addEventListener('install', event => {
  event.waitUntil(caches.open(CACHE).then(cache => cache.addAll(SHELL)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', event => {
  event.waitUntil(caches.keys().then(keys => Promise.all(
    keys.filter(key => /^wasl-v\d+$/.test(key) && key !== CACHE).map(key => caches.delete(key))
  )).then(() => self.clients.claim()));
});
self.addEventListener('fetch', event => {
  if (event.request.method !== 'GET' || new URL(event.request.url).origin !== location.origin ||
      event.request.url.includes('config.js')) return;
  event.respondWith(fetch(event.request).catch(() => caches.match(event.request)));
});
self.addEventListener('push', event => {
  let data;
  try { data = event.data?.json(); } catch { return; }
  if (data?.kind !== 'message') return;
  event.waitUntil(self.registration.showNotification('وصل | Wasl', {
    body: 'وصلتك رسالة جديدة',
    icon: new URL('icon-192.png', self.registration.scope).href,
    tag: 'wasl-message'
  }));
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const scope = self.registration.scope;
    const appWindow = windows.find(window => window.url === scope || window.url === scope + 'index.html');
    if (appWindow) return appWindow.focus();
    return self.clients.openWindow(scope);
  })());
});
