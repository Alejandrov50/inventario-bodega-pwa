import { supabase, type Product } from './supabase';
const KEY = 'inventario-catalogo-operario-v2';
export async function loadCatalog():Promise<Map<string,Product>> {
  const cached = localStorage.getItem(KEY);
  let map = new Map<string,Product>();
  if (cached) {
    try { map = new Map((JSON.parse(cached) as Product[]).map(p=>[p.codigo_barras,p])); } catch { localStorage.removeItem(KEY); }
  }
  const {data,error} = await supabase.from('catalogo_operario').select('codigo_barras,nombre,categoria');
  if (!error && data) {
    map = new Map((data as Omit<Product,'stock_teorico'>[]).map(p=>[p.codigo_barras,{...p,stock_teorico:0}]));
    localStorage.setItem(KEY,JSON.stringify([...map.values()]));
  }
  return map;
}