import { build, files, version } from '$service-worker';
const CACHE = `inventario-${version}`;
const ASSETS = [...build, ...files, '/'];
self.addEventListener('install', (event:any) => {
  event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(ASSETS)));
  self.skipWaiting();
});
self.addEventListener('activate', (event:any) => {
  event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k!==CACHE).map(k=>caches.delete(k)))));
  self.clients.claim();
});
self.addEventListener('fetch', (event:any) => {
  const request=event.request as Request;
  if(request.method!=='GET' || new URL(request.url).origin!==self.location.origin) return;
  event.respondWith(caches.match(request).then(cached=>cached || fetch(request).then(response=>{
    if(response.ok){const copy=response.clone();void caches.open(CACHE).then(cache=>cache.put(request,copy));}
    return response;
  }).catch(()=>caches.match('/'))));
});