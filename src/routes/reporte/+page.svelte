<script lang="ts">
  import { onMount } from 'svelte';
  import { supabase } from '$lib/supabase';
  type ReportRow={codigo_barras:string;nombre:string;stock_sistema:number;total_contado:number;diferencia:number};
  let rows:ReportRow[]=[]; let loading=false; let message=''; let adminEmail=''; let adminPassword='';
  let session=false; let isSupervisor=false; let checking=true; let confirmReset=false; let resetPhrase='';
  async function refresh() {
    loading=true;
    if (!isSupervisor) { loading=false; rows=[]; return; }
    const {data,error}=await supabase.from('reporte_final_inventario').select('*').order('nombre');
    if(error) message=error.message; else rows=(data||[]) as ReportRow[];
    loading=false;
  }
  onMount(()=>{
    void (async()=>{const {data:{session:current}}=await supabase.auth.getSession(); session=!!current; isSupervisor=current?.user.app_metadata?.role==='supervisor'; checking=false; if(isSupervisor) void refresh();})();
    const {data:{subscription}}=supabase.auth.onAuthStateChange((_event,current)=>{session=!!current;isSupervisor=current?.user.app_metadata?.role==='supervisor';if(isSupervisor)void refresh();else rows=[];});
    const channel=supabase.channel('reporte-conteos').on('postgres_changes',{event:'*',schema:'public',table:'conteos'},()=>{if(isSupervisor)void refresh();}).subscribe();
    return ()=>{subscription.unsubscribe();void supabase.removeChannel(channel);};
  });
  async function login() {
    const {error}=await supabase.auth.signInWithPassword({email:adminEmail,password:adminPassword});
    if(error) {message=error.message;return;}
    const {data:{user}}=await supabase.auth.getUser();
    if(user?.app_metadata?.role!=='supervisor') {await supabase.auth.signOut();message='Esta cuenta no tiene permisos de supervisor.';return;}
    session=true;isSupervisor=true;message='Sesión de supervisor iniciada.';await refresh();
  }
  async function importFile(event:Event) {
    if(!isSupervisor) { message='Acceso denegado.'; return; }
    const file=(event.currentTarget as HTMLInputElement).files?.[0]; if(!file)return;
    const XLSX=await import('xlsx'); const data=await file.arrayBuffer();
    const wb=XLSX.read(data,{type:'array'}); const sheet=wb.Sheets[wb.SheetNames[0]];
    const json=XLSX.utils.sheet_to_json<Record<string,unknown>>(sheet,{defval:''});
    const normalized=json.map(r=>{
      const find=(...keys:string[])=>{const key=Object.keys(r).find(k=>keys.includes(k.trim().toLowerCase()));return key?r[key]:'';};
      return {codigo_barras:String(find('codigo_barras','codigo','código','ean')).trim(),nombre:String(find('nombre','producto','articulo','artículo')).trim(),
        categoria:String(find('categoria','categoría')).trim()||null,stock_teorico:Number(find('stock_teorico','stock','existencia')||0)};
    }).filter(p=>p.codigo_barras&&p.nombre&&Number.isInteger(p.stock_teorico));
    if(!normalized.length){message='No se encontraron filas válidas. Encabezados esperados: codigo_barras, nombre, categoria, stock_teorico.';return;}
    const {error}=await supabase.from('productos').upsert(normalized,{onConflict:'codigo_barras'});
    message=error?error.message:`Catálogo actualizado: ${normalized.length} productos.`; await refresh();
  }
  async function exportExcel() {
    if(!isSupervisor) return;
    const XLSX=await import('xlsx'); const ws=XLSX.utils.json_to_sheet(rows);
    const wb=XLSX.utils.book_new(); XLSX.utils.book_append_sheet(wb,ws,'Inventario');
    XLSX.writeFile(wb,`reporte-inventario-${new Date().toISOString().slice(0,10)}.xlsx`);
  }
  async function exportCSV() {
    if(!isSupervisor) return;
    const XLSX=await import('xlsx'); const ws=XLSX.utils.json_to_sheet(rows);
    const wb=XLSX.utils.book_new(); XLSX.utils.book_append_sheet(wb,ws,'Inventario');
    XLSX.writeFile(wb,`reporte-inventario-${new Date().toISOString().slice(0,10)}.csv`);
  }
  async function resetInventory() {
    if(!isSupervisor||resetPhrase!=='REINICIAR')return;
    const {error}=await supabase.rpc('reiniciar_conteo');
    message=error?error.message:'Conteo reiniciado.';confirmReset=false;resetPhrase='';await refresh();
  }
  $: total=rows.reduce((n,r)=>n+r.total_contado,0);
</script>
<main class="mx-auto min-h-screen max-w-5xl p-4 sm:p-8">
  <header class="flex items-center justify-between"><div><a href="/" class="text-sm font-semibold text-blue-700">← Volver al conteo</a><h1 class="mt-2 text-3xl font-black">Panel supervisor</h1></div>{#if isSupervisor}<button class="rounded-xl bg-slate-900 px-4 py-3 font-bold text-white" onclick={()=>void refresh()}>↻ Actualizar</button>{/if}</header>
  {#if message}<p class="my-4 rounded-xl bg-blue-50 p-3 text-sm text-blue-900">{message}</p>{/if}
  {#if checking}
    <p class="mt-8 text-slate-500">Verificando permisos…</p>
  {:else if !isSupervisor}
    <section class="mx-auto mt-8 max-w-md rounded-2xl bg-white p-6 shadow-sm">
      <h2 class="text-xl font-black">Acceso exclusivo del supervisor</h2>
      <p class="mt-2 text-sm text-slate-500">Inicia sesión con tu cuenta autorizada para consultar reportes y administrar el inventario.</p>
      <div class="mt-4 grid gap-2"><input class="rounded-xl border p-3" type="email" placeholder="Correo supervisor" bind:value={adminEmail}/><input class="rounded-xl border p-3" type="password" placeholder="Contraseña" bind:value={adminPassword}/></div>
      <button class="mt-3 rounded-xl bg-slate-900 px-4 py-3 font-bold text-white" onclick={()=>void login()}>Iniciar sesión supervisor</button>
    </section>
  {:else}
  <div class="my-3 flex justify-end"><button class="rounded-lg bg-slate-200 px-3 py-2 text-sm font-semibold" onclick={()=>void supabase.auth.signOut()}>Cerrar sesión</button></div>
  <section class="my-5 grid grid-cols-2 gap-3">
    <div class="rounded-2xl bg-white p-5 shadow-sm"><div class="text-sm text-slate-500">Productos en reporte</div><div class="text-3xl font-black">{rows.length}</div></div>
    <div class="rounded-2xl bg-white p-5 shadow-sm"><div class="text-sm text-slate-500">Unidades contadas</div><div class="text-3xl font-black">{total}</div></div>
  </section>
  <section class="rounded-2xl bg-white p-5 shadow-sm">
    <h2 class="text-xl font-black">Catálogo maestro</h2><p class="mt-1 text-sm text-slate-500">Carga Excel o CSV. Encabezados: codigo_barras, nombre, categoria, stock_teorico.</p>
    <label class="mt-4 inline-flex cursor-pointer rounded-xl bg-slate-900 px-4 py-3 font-bold text-white">Seleccionar archivo<input class="hidden" type="file" accept=".xlsx,.xls,.csv" onchange={importFile}/></label>
  </section>
  <section class="mt-5 rounded-2xl bg-white p-5 shadow-sm">
    <div class="flex flex-wrap items-center justify-between gap-3"><div><h2 class="text-xl font-black">Reporte consolidado</h2><p class="text-sm text-slate-500">{loading?'Actualizando…':`${rows.length} filas`}</p></div><div class="flex gap-2"><button class="rounded-lg bg-emerald-600 px-3 py-2 text-sm font-bold text-white" onclick={()=>void exportExcel()}>Excel</button><button class="rounded-lg bg-slate-200 px-3 py-2 text-sm font-bold" onclick={()=>void exportCSV()}>CSV</button></div></div>
    <div class="mt-4 overflow-x-auto"><table class="w-full min-w-[650px] text-left text-sm"><thead class="bg-slate-100"><tr>{#each ['Código','Producto','Sistema','Contado','Diferencia'] as h}<th class="p-3">{h}</th>{/each}</tr></thead><tbody>{#each rows as r}<tr class="border-b"><td class="p-3 font-mono">{r.codigo_barras}</td><td class="p-3">{r.nombre}</td><td class="p-3">{r.stock_sistema}</td><td class="p-3 font-bold">{r.total_contado}</td><td class="p-3 font-bold" class:text-red-600={r.diferencia!==0}>{r.diferencia}</td></tr>{/each}</tbody></table></div>
  </section>
  <section class="mt-5 rounded-2xl border border-red-200 bg-white p-5 shadow-sm">
    <h2 class="text-xl font-black text-red-700">Zona de administración</h2><p class="mt-1 text-sm text-slate-500">Solo una cuenta autenticada con rol supervisor puede ejecutar el reinicio.</p>
    {#if !session}
      <div class="mt-4 grid gap-2 sm:grid-cols-2"><input class="rounded-xl border p-3" type="email" placeholder="Correo supervisor" bind:value={adminEmail}/><input class="rounded-xl border p-3" type="password" placeholder="Contraseña" bind:value={adminPassword}/></div>
      <button class="mt-3 rounded-xl bg-slate-900 px-4 py-3 font-bold text-white" onclick={()=>void login()}>Iniciar sesión supervisor</button>
    {:else if !confirmReset}
      <button class="mt-4 rounded-xl bg-red-600 px-4 py-3 font-bold text-white" onclick={()=>confirmReset=true}>Reiniciar conteo…</button>
    {:else}
      <p class="mt-3 font-semibold">Escribe REINICIAR para confirmar la eliminación de todos los conteos.</p>
      <input class="mt-2 w-full rounded-xl border p-3" bind:value={resetPhrase} placeholder="REINICIAR"/>
      <div class="mt-3 flex gap-2"><button class="rounded-xl bg-red-600 px-4 py-3 font-bold text-white disabled:opacity-40" disabled={resetPhrase!=='REINICIAR'} onclick={()=>void resetInventory()}>Confirmar reinicio</button><button class="rounded-xl bg-slate-200 px-4 py-3 font-bold" onclick={()=>confirmReset=false}>Cancelar</button></div>
    {/if}
  </section>
  {/if}
</main>