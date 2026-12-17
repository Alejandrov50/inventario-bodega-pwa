import { createClient } from '@supabase/supabase-js';
import { env } from '$env/dynamic/public';

const supabaseUrl = env.PUBLIC_SUPABASE_URL;
const supabaseAnonKey = env.PUBLIC_SUPABASE_ANON_KEY;

if (!supabaseUrl || !supabaseAnonKey) {
  throw new Error('Configura PUBLIC_SUPABASE_URL y PUBLIC_SUPABASE_ANON_KEY en las variables públicas de Cloudflare.');
}
export const supabase = createClient(supabaseUrl, supabaseAnonKey, {
  auth: { persistSession: true, autoRefreshToken: true },
  realtime: { params: { eventsPerSecond: 10 } }
});
export type Product = { codigo_barras:string; nombre:string; categoria:string|null; stock_teorico:number };
export type CountEvent = {
  evento_id:string; usuario_id:string; codigo_barras:string; cantidad:number; operario:string; pasillo_zona:string;
  creado_en:string;
};