const cacheName = "macremote-offline-v1";
const assets = ["/offline.html", "/offline.css", "/offline.js"];

self.addEventListener("install", event => {
    event.waitUntil((async () => {
        const cache = await caches.open(cacheName);
        await cache.addAll(assets);
        await self.skipWaiting();
    })());
});

self.addEventListener("activate", event => {
    event.waitUntil((async () => {
        const names = await caches.keys();
        await Promise.all(names.filter(name => name.startsWith("macremote-offline-") && name !== cacheName)
            .map(name => caches.delete(name)));
        await self.clients.claim();
    })());
});

async function navigate(request) {
    try {
        const response = await fetch(request, { cache: "no-store", signal: AbortSignal.timeout(6000) });
        if (response.status < 500) return response;
    } catch {
        // A sleeping Mac may never answer the navigation request.
    }
    return await caches.match("/offline.html", { cacheName }) || Response.error();
}

self.addEventListener("fetch", event => {
    const { request } = event;
    const url = new URL(request.url);
    if (request.method !== "GET" || url.origin !== self.location.origin) return;
    if (request.mode === "navigate" && ["/", "/index.html"].includes(url.pathname)) {
        event.respondWith(navigate(request));
    } else if (assets.includes(url.pathname)) {
        event.respondWith(caches.match(request, { cacheName }).then(hit => hit || fetch(request)));
    }
});
