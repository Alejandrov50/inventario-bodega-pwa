import { supabase } from './supabase';
import { pendingEvents, removeEvents } from './queue';
let running = false;
export type SyncState = 'synced'|'sending'|'offline'|'error';
export async function syncQueue(onState:(s:SyncState)=>void) {
  if (running) return;
  if (!navigator.onLine) { onState('offline'); return; }
  running = true; onState('sending');
  try {
    const rows = await pendingEvents();
    if (!rows.length) { onState('synced'); return; }
    // evento_id UNIQUE en PostgreSQL hace idempotentes los reintentos.
    const { error } = await supabase.from('conteos').upsert(rows,{onConflict:'evento_id',ignoreDuplicates:true});
    if (error) throw error;
    await removeEvents(rows.map(r=>r.evento_id));
    onState('synced');
  } catch (e) {
    console.error('No se pudo sincronizar:',e);
    onState(navigator.onLine ? 'error' : 'offline');
  } finally { running = false; }
}