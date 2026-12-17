import { supabase, type Product } from './supabase';
const KEY = 'inventario-catalogo-v1';
export async function loadCatalog():Promise<Map<string,Product>> {
  const cached = localStorage.getItem(KEY);
  let map = new Map<string,Product>();
  if (cached) {
    try { map = new Map((JSON.parse(cached) as Product[]).map(p=>[p.codigo_barras,p])); } catch { localStorage.removeItem(KEY); }
  }
  const {data,error} = await supabase.from('productos').select('codigo_barras,nombre,categoria,stock_teorico');
  if (!error && data) {
    map = new Map((data as Product[]).map(p=>[p.codigo_barras,p]));
    localStorage.setItem(KEY,JSON.stringify([...map.values()]));
  }
  return map;
}