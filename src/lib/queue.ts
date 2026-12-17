import type { CountEvent } from './supabase';
const DB_NAME = 'inventario-local-v1';
const STORE = 'pending';
function openDB(): Promise<IDBDatabase> {
  return new Promise((resolve,reject) => {
    const req = indexedDB.open(DB_NAME,1);
    req.onupgradeneeded = () => {
      if (!req.result.objectStoreNames.contains(STORE)) req.result.createObjectStore(STORE,{keyPath:'evento_id'});
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}
export async function enqueue(event:CountEvent) {
  const db = await openDB();
  await new Promise<void>((resolve,reject) => {
    const tx = db.transaction(STORE,'readwrite'); tx.objectStore(STORE).put(event);
    tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error);
  });
  db.close();
}
export async function pendingEvents():Promise<CountEvent[]> {
  const db = await openDB();
  const rows = await new Promise<CountEvent[]>((resolve,reject) => {
    const req = db.transaction(STORE).objectStore(STORE).getAll();
    req.onsuccess = () => resolve(req.result as CountEvent[]); req.onerror = () => reject(req.error);
  });
  db.close(); return rows;
}
export async function removeEvents(ids:string[]) {
  if (!ids.length) return;
  const db = await openDB();
  await new Promise<void>((resolve,reject) => {
    const tx = db.transaction(STORE,'readwrite'); const store = tx.objectStore(STORE);
    ids.forEach(id => store.delete(id)); tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error);
  });
  db.close();
}
export async function queueSize() { return (await pendingEvents()).length; }