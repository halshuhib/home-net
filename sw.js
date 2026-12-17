// Service Worker لشبكتي المنزلية — الإصدار 1.18.0
// network-first للصفحة حتى لا تعلق النسخة المثبتة على إصدار قديم،
// والنسخة المخزنة هيكل التطبيق فقط عند انقطاع الاتصال.
// حدود صريحة: دون اتصال تفتح الواجهة، لكن بيانات Firebase والدخول والأوامر
// تحتاج اتصالاً؛ لا تُخزَّن طلبات Firebase أو أي نطاق خارجي إطلاقاً.
const CACHE = "home-net-maintenance-2026-12-18";
const CORE = ["./", "./index.html", "./manifest.webmanifest", "./icon.svg"];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(CORE)).then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("message", (event) => {
  if (event.data && event.data.type === "SKIP_WAITING") self.skipWaiting();
});

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== "GET") return;
  // لا نتدخل في Firebase أو الخطوط أو أي نطاق خارجي
  if (url.origin !== self.location.origin) return;
  // فحص النسخة الجديدة (?check=) يذهب للشبكة مباشرة دون تخزين حتى لا يقرأ نسخة قديمة
  if (url.searchParams.has("check")) return;

  if (event.request.mode === "navigate" || url.pathname.endsWith(".html") || url.pathname.endsWith("/")) {
    event.respondWith(
      fetch(event.request)
        .then((res) => {
          if (res.ok) {
            const copy = res.clone();
            caches.open(CACHE).then((cache) => cache.put("./index.html", copy));
          }
          return res;
        })
        .catch(() => caches.match("./index.html"))
    );
    return;
  }

  // أصول ثابتة محلية (manifest والأيقونة): مخزنة أولاً مع تحديث خلفي
  event.respondWith(
    caches.match(event.request).then((cached) => {
      const network = fetch(event.request).then((res) => {
        if (res.ok) {
          const copy = res.clone();
          caches.open(CACHE).then((cache) => cache.put(event.request, copy));
        }
        return res;
      }).catch(() => cached);
      return cached || network;
    })
  );
});
