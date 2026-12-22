// Red primero, para recibir siempre la última versión; copia guardada si no hay conexión.
const C="casa-5";
self.addEventListener("install",e=>{e.waitUntil(caches.open(C).then(c=>c.addAll(["./","manifest.webmanifest","icons/perros-verde-192.png"])));self.skipWaiting()});
self.addEventListener("activate",e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x.startsWith("casa-")&&x!==C).map(x=>caches.delete(x)))).then(()=>self.clients.claim())));
self.addEventListener("fetch",e=>{
  if(e.request.method!=="GET"||new URL(e.request.url).origin!==location.origin)return;
  // GitHub deja usar la copia del navegador 10 minutos: la página se pide siempre fresca
  e.respondWith((e.request.mode==="navigate"?fetch(e.request.url,{cache:"no-cache"}):fetch(e.request)).then(r=>{if(r.ok){const k=r.clone();e.waitUntil(caches.open(C).then(c=>c.put(e.request,k)))}return r}).catch(()=>caches.match(e.request).then(r=>r||caches.match("./"))));
});
self.addEventListener("push",e=>{let t="Hay novedades en casa";try{t=e.data.json().texto||t}catch{}
  e.waitUntil(self.registration.showNotification("Casa",{body:t,icon:"icons/perros-verde-192.png",badge:"icons/perros-verde-192.png"}))});
self.addEventListener("notificationclick",e=>{e.notification.close();
  e.waitUntil(self.clients.matchAll({type:"window",includeUncontrolled:true}).then(v=>v[0]?v[0].focus():self.clients.openWindow("./")))});
