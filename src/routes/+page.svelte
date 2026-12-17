<script lang="ts">
  import { onMount } from 'svelte';
  import { supabase, type Product, type CountEvent } from '$lib/supabase';
  import { enqueue, pendingEvents } from '$lib/queue';
  import { syncQueue, type SyncState } from '$lib/sync';
  import { loadCatalog } from '$lib/catalog';
  import { beep, vibrate, requestWakeLock } from '$lib/feedback';

  let operator = ''; let zone = ''; let identified = false;
  let loginEmail = ''; let loginPassword = ''; let authUserId = ''; let authError = ''; let authLoading = false;
  let mode:'burst'|'quantity' = 'burst';
  let scannerOn = false; let video:HTMLVideoElement;
  let manualCode = ''; let quantity = '1'; let pendingCode = '';
  let catalog = new Map<string,Product>();
  let currentCode = ''; let currentName = 'Escanea un producto'; let currentCount = 0;
  let localTotal = 0; let status:SyncState = 'synced'; let cameraError = '';
  let lastCode = ''; let lastAt = 0; let stream:MediaStream|null = null;
  let detector:any; let scanTimer:number|undefined; let wakeLock:WakeLockSentinel|null = null;
  let torch = false; let torchAvailable = false;
  let lastSyncTimer:number|undefined;

  onMount(() => {
    zone = localStorage.getItem('inv-zona') || '';
    void (async () => {
      const { data: { session } } = await supabase.auth.getSession();
      if (session) {
        authUserId = session.user.id;
        operator = String(session.user.user_metadata?.nombre || session.user.email || 'Operario');
        identified = !!zone;
        if (identified) void boot();
      }
    })();
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
      authUserId = session?.user.id || '';
      if (!session) { identified = false; operator = ''; }
    });
    const online = () => void syncQueue(s=>status=s);
    window.addEventListener('online',online);
    lastSyncTimer = window.setInterval(()=>void syncQueue(s=>status=s),3000);
    return () => { subscription.unsubscribe(); window.removeEventListener('online',online); if(lastSyncTimer) clearInterval(lastSyncTimer); stopScanner(); wakeLock?.release(); };
  });
  async function boot() {
    if (!identified) return;
    catalog = await loadCatalog();
    const rows = await pendingEvents(); localTotal = rows.filter(r=>r.usuario_id===authUserId).reduce((n,r)=>n+r.cantidad,0);
    void syncQueue(s=>status=s);
  }
  async function loginOperator() {
    authError = ''; authLoading = true;
    const { data, error } = await supabase.auth.signInWithPassword({ email: loginEmail.trim(), password: loginPassword });
    authLoading = false;
    if (error || !data.session) { authError = error?.message || 'No se pudo iniciar sesión.'; return; }
    if (!zone.trim()) { authError = 'Escribe tu pasillo o zona.'; await supabase.auth.signOut(); return; }
    authUserId = data.session.user.id;
    operator = String(data.session.user.user_metadata?.nombre || data.session.user.email || 'Operario');
    zone = zone.trim(); localStorage.setItem('inv-zona', zone);
    identified = true; void boot();
  }
  async function logoutOperator() {
    if ((await pendingEvents()).some(row=>row.usuario_id===authUserId)) { alert('Hay conteos pendientes de esta cuenta. Conéctate y sincroniza antes de cerrar sesión.'); return; }
    await supabase.auth.signOut(); identified = false; authUserId = ''; operator = '';
  }
  async function registerCode(raw:string, manual=false) {
    const code=raw.trim(); if(!code || !identified) return;
    const now=Date.now();
    if(!manual && code===lastCode && now-lastAt<1200) return;
    lastCode=code; lastAt=now;
    currentCode=code; const product=catalog.get(code);
    currentName=product?.nombre || '⚠️ Producto no registrado';
    beep(); vibrate();
    if(mode==='quantity') { pendingCode=code; quantity='1'; stopScanner(); return; }
    await addCount(code,1);
  }
  async function addCount(code:string, amount:number) {
    if(!Number.isInteger(amount)||amount<1||amount>100000) return;
    const event:CountEvent={evento_id:crypto.randomUUID(),usuario_id:authUserId,codigo_barras:code,cantidad:amount,operario:operator,
      pasillo_zona:zone,creado_en:new Date().toISOString()};
    // UI optimista: el contador se actualiza antes de esperar a Supabase.
    currentCode=code; currentName=catalog.get(code)?.nombre || '⚠️ Producto no registrado';
    currentCount+=amount; localTotal+=amount;
    try { await enqueue(event); const size=(await pendingEvents()).length; if(size>=5) void syncQueue(s=>status=s); }
    catch(e) { console.error(e); status='error'; alert('No se pudo guardar en el almacenamiento local. Detén el conteo y verifica el dispositivo.'); }
  }
  async function confirmQuantity() {
    const n=Number(quantity); if(!Number.isInteger(n)||n<1) return;
    await addCount(pendingCode,n); pendingCode=''; scannerOn=false;
  }
  async function startScanner() {
    cameraError=''; scannerOn=true; wakeLock=await requestWakeLock();
    try {
      stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'environment'}},audio:false});
      video.srcObject=stream; await video.play();
      const track=stream.getVideoTracks()[0];
      const caps=track.getCapabilities?.() as MediaTrackCapabilities & {torch?:boolean};
      torchAvailable=!!caps?.torch;
      if ('BarcodeDetector' in window) {
        const B=(window as any).BarcodeDetector;
        const supported=await B.getSupportedFormats();
        const formats=['ean_13','ean_8','upc_a','upc_e','code_128','code_39','qr_code'].filter(f=>supported.includes(f));
        detector=new B({formats});
        scanTimer=window.setInterval(async()=>{
          if(!video?.videoWidth) return;
          try { const codes=await detector.detect(video); if(codes[0]?.rawValue) void registerCode(codes[0].rawValue); } catch {}
        },130);
      } else {
        const {BrowserMultiFormatReader}=await import('@zxing/browser');
        const reader=new BrowserMultiFormatReader();
        reader.decodeFromVideoElement(video,(result)=>{
          if(result) void registerCode(result.getText());
        });
      }
    } catch(e) {
      cameraError='No se pudo iniciar la cámara. Revisa permisos o utiliza el campo manual.';
      scannerOn=false; console.error(e);
    }
  }
  function stopScanner() {
    if(scanTimer) clearInterval(scanTimer); scanTimer=undefined;
    stream?.getTracks().forEach(t=>t.stop()); stream=null;
    if(video) video.srcObject=null;
    scannerOn=false; torch=false; torchAvailable=false;
    wakeLock?.release(); wakeLock=null;
  }
  async function toggleTorch() {
    const track=stream?.getVideoTracks()[0]; if(!track||!torchAvailable) return;
    torch=!torch;
    try { await track.applyConstraints({advanced:[{torch} as any]}); } catch { torch=false; }
  }
  async function submitManual() {
    const code=manualCode.trim(); if(!code) return;
    manualCode=''; await registerCode(code,true);
  }
  $: statusLabel=status==='synced'?'🟢 Sincronizado':status==='sending'?'🟡 Enviando…':status==='offline'?'🔴 Sin red · Guardado local':'🟠 Error de sincronización';
</script>

{#if !identified}
  <main class="min-h-screen flex items-center justify-center p-5">
    <section class="w-full max-w-md rounded-3xl bg-white p-6 shadow-xl">
      <div class="mb-5 text-3xl">📦</div><h1 class="text-2xl font-black">Iniciar conteo</h1>
      <p class="mt-2 text-slate-500">Identifícate una vez para comenzar a registrar productos.</p>
      <label class="mt-6 block text-sm font-semibold">Correo del operario</label>
      <input type="email" class="mt-2 w-full rounded-xl border p-4 text-lg" bind:value={loginEmail} placeholder="operario@empresa.com" autocomplete="username" />
      <label class="mt-4 block text-sm font-semibold">Contraseña</label>
      <input type="password" class="mt-2 w-full rounded-xl border p-4 text-lg" bind:value={loginPassword} placeholder="Contraseña" autocomplete="current-password" />
      <label class="mt-4 block text-sm font-semibold">Pasillo / Zona</label>
      <input class="mt-2 w-full rounded-xl border p-4 text-lg" bind:value={zone} placeholder="Ej. A-03" />
      {#if authError}<p class="mt-3 text-sm text-red-600">{authError}</p>{/if}
      <button class="mt-6 w-full rounded-xl bg-slate-900 p-4 font-bold text-white" disabled={authLoading} onclick={() => void loginOperator()}>{authLoading ? 'Ingresando…' : 'Iniciar sesión y comenzar'}</button>
    </section>
  </main>
{:else}
  <main class="mx-auto min-h-screen max-w-xl bg-slate-100 pb-8">
    <header class="sticky top-0 z-10 flex items-center justify-between bg-slate-900 px-4 py-3 text-white">
      <div><div class="font-black">INVENTARIO</div><div class="text-xs text-slate-300">{operator} · {zone}</div></div>
      <button class="rounded-lg bg-white/10 px-3 py-2 text-sm font-semibold" onclick={() => void logoutOperator()}>Cerrar sesión</button>
    </header>
    <div class="p-4">
      <div class="mb-3 flex items-center justify-between text-xs font-semibold text-slate-600"><span>{statusLabel}</span><span>{localTotal} unidades en este dispositivo</span></div>
      <section class="overflow-hidden rounded-2xl bg-black shadow-lg">
        <div class="relative aspect-video">
          <video bind:this={video} class="h-full w-full object-cover" playsinline muted></video>
          {#if !scannerOn}<div class="absolute inset-0 flex items-center justify-center text-white/70"><div class="text-center"><div class="text-4xl">▦</div><p class="mt-2 text-sm">Cámara apagada</p></div></div>{/if}
          <div class="pointer-events-none absolute left-[12%] right-[12%] top-1/2 h-20 -translate-y-1/2 rounded-xl border-2 border-emerald-400 shadow-[0_0_0_999px_rgba(0,0,0,.24)]"></div>
        </div>
        <div class="flex gap-2 p-3">
          {#if scannerOn}
            <button class="flex-1 rounded-xl bg-red-600 p-3 font-bold text-white" onclick={stopScanner}>Apagar cámara</button>
            <button class="rounded-xl bg-amber-400 px-5 font-black text-black disabled:opacity-40" disabled={!torchAvailable} onclick={toggleTorch}>{torch?'Linterna OFF':'🔦 Linterna'}</button>
          {:else}
            <button class="w-full rounded-xl bg-emerald-500 p-4 text-lg font-black text-slate-950" onclick={startScanner}>📷 Activar escáner</button>
          {/if}
        </div>
      </section>
      {#if cameraError}<p class="mt-2 text-sm text-red-600">{cameraError}</p>{/if}
      <section class="mt-4 rounded-2xl bg-white p-4 shadow-sm">
        <label class="text-sm font-bold text-slate-600">Código manual / pistola Bluetooth</label>
        <form class="mt-2 flex gap-2" onsubmit={(e)=>{e.preventDefault();void submitManual();}}>
          <input class="min-w-0 flex-1 rounded-xl border-2 border-slate-200 p-3 text-lg" bind:value={manualCode} placeholder="Escanea o escribe…" autofocus />
          <button class="rounded-xl bg-slate-900 px-5 font-bold text-white">OK</button>
        </form>
      </section>
      <section class="mt-4 rounded-2xl bg-white p-4 shadow-sm">
        <div class="mb-3 text-sm font-bold text-slate-600">MODO DE CONTEO</div>
        <div class="grid grid-cols-2 gap-2 rounded-xl bg-slate-100 p-1">
          <button class:bg-slate-900={mode==='burst'} class:text-white={mode==='burst'} class="rounded-lg p-3 text-sm font-bold" onclick={()=>mode='burst'}>Ráfaga +1</button>
          <button class:bg-slate-900={mode==='quantity'} class:text-white={mode==='quantity'} class="rounded-lg p-3 text-sm font-bold" onclick={()=>mode='quantity'}>Cantidad</button>
        </div>
      </section>
      <section class="mt-4 rounded-2xl bg-white p-5 shadow-sm">
        <div class="text-xs font-bold uppercase tracking-wide text-slate-400">Último producto</div>
        <h2 class="mt-2 text-lg font-black">{currentName}</h2>
        <div class="mt-1 break-all font-mono text-sm text-slate-500">{currentCode || '—'}</div>
        <div class="my-4 text-center"><div class="text-xs font-bold uppercase text-slate-400">Unidades sumadas en pantalla</div><div class="text-6xl font-black tabular-nums">{currentCount}</div></div>
        <button disabled={!currentCode} class="w-full rounded-2xl bg-emerald-500 p-5 text-xl font-black text-slate-950 disabled:opacity-40" onclick={()=>void addCount(currentCode,1)}>＋ SUMAR +1 MANUAL</button>
      </section>
      {#if pendingCode}
        <div class="fixed inset-0 z-30 flex items-end bg-black/60 p-3 sm:items-center sm:justify-center">
          <section class="w-full rounded-3xl bg-white p-6 sm:max-w-sm">
            <h2 class="text-xl font-black">Cantidad a registrar</h2><p class="mt-1 text-sm text-slate-500">{catalog.get(pendingCode)?.nombre || pendingCode}</p>
            <input type="number" inputmode="numeric" min="1" bind:value={quantity} class="my-5 w-full rounded-2xl border-2 p-5 text-center text-5xl font-black" />
            <button class="w-full rounded-2xl bg-emerald-500 p-5 text-xl font-black" onclick={()=>void confirmQuantity()}>CONFIRMAR CANTIDAD</button>
            <button class="mt-3 w-full p-3 font-semibold text-slate-500" onclick={()=>pendingCode=''}>Cancelar</button>
          </section>
        </div>
      {/if}
      <p class="mt-4 text-center text-xs text-slate-400">La cola local se sincroniza cada 3 segundos o al acumular 5 lecturas. Mantén esta pestaña abierta para sincronizar.</p>
    </div>
  </main>
{/if}