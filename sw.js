/* X Feed service worker: Web Push display + click routing.
   It intentionally does not cache authenticated API responses. */
self.addEventListener('install', (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('push', (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch (_) {
    data = { body: event.data ? event.data.text() : '' };
  }
  const title = data.title || 'X Feed';
  const options = {
    body: data.body || 'มีการแจ้งเตือนใหม่',
    icon: 'icons/icon-192.png',
    badge: 'icons/icon-192.png',
    tag: data.tag || data.notification_id || 'xfeed-notification',
    renotify: false,
    data: { url: data.url || './#/notifications' },
  };
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  let target = new URL('./#/notifications', self.registration.scope).href;
  try {
    const candidate = new URL(
      (event.notification.data && event.notification.data.url) || './#/notifications',
      self.registration.scope,
    );
    // Only ever navigate within this site, whatever the push payload says.
    if (candidate.href.startsWith(self.registration.scope)) {
      target = candidate.href;
    }
  } catch (_) { /* keep default target */ }
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const client of windows) {
      if (client.url.startsWith(self.registration.scope) && 'focus' in client) {
        if ('navigate' in client) await client.navigate(target);
        return client.focus();
      }
    }
    return self.clients.openWindow(target);
  })());
});

self.addEventListener('pushsubscriptionchange', (event) => {
  // The page re-syncs the current subscription on next visit/opt-in check.
  event.waitUntil(Promise.resolve());
});
