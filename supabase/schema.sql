-- INVENTARIO PWA: ejecutar completo en Supabase SQL Editor.
create extension if not exists pgcrypto;

create table if not exists public.productos (
  codigo_barras text primary key,
  nombre text not null,
  categoria text,
  stock_teorico integer default 0
);

-- evento_id se agrega para idempotencia: los reintentos offline no duplican lecturas.
create table if not exists public.conteos (
  id bigint generated always as identity primary key,
  codigo_barras text not null,
  cantidad integer not null default 1 check (cantidad > 0),
  operario text not null,
  pasillo_zona text,
  creado_en timestamptz default now(),
  evento_id uuid not null default gen_random_uuid() unique
);
create index if not exists conteos_codigo_barras_idx on public.conteos(codigo_barras);
create index if not exists conteos_creado_en_idx on public.conteos(creado_en desc);

create or replace view public.reporte_final_inventario as
with sumas as (
  select codigo_barras, sum(cantidad)::bigint as total_contado
  from public.conteos group by codigo_barras
)
select
  coalesce(p.codigo_barras,c.codigo_barras) as codigo_barras,
  coalesce(p.nombre,'⚠️ PRODUCTO NO REGISTRADO') as nombre,
  coalesce(p.stock_teorico,0)::bigint as stock_sistema,
  coalesce(c.total_contado,0)::bigint as total_contado,
  (coalesce(c.total_contado,0)-coalesce(p.stock_teorico,0))::bigint as diferencia
from public.productos p
full outer join sumas c on c.codigo_barras=p.codigo_barras;

alter table public.productos enable row level security;
alter table public.conteos enable row level security;

-- Operación compartida sencilla: cualquier cliente con la publishable/anon key puede
-- leer catálogo y conteos, insertar conteos e importar catálogo. NO es privacidad.
grant select, insert, update on public.productos to anon, authenticated;
grant select, insert on public.conteos to anon, authenticated;
grant delete on public.conteos to authenticated;
grant select on public.reporte_final_inventario to anon, authenticated;

drop policy if exists "catalog_read" on public.productos;
create policy "catalog_read" on public.productos for select to anon, authenticated using (true);
drop policy if exists "catalog_upsert" on public.productos;
create policy "catalog_upsert" on public.productos for insert to anon, authenticated with check (true);
drop policy if exists "catalog_update" on public.productos;
create policy "catalog_update" on public.productos for update to anon, authenticated using (true) with check (true);
drop policy if exists "counts_read" on public.conteos;
create policy "counts_read" on public.conteos for select to anon, authenticated using (true);
drop policy if exists "counts_insert" on public.conteos;
create policy "counts_insert" on public.conteos for insert to anon, authenticated with check (cantidad > 0);
drop policy if exists "supervisor_delete_counts" on public.conteos;
create policy "supervisor_delete_counts" on public.conteos for delete to authenticated
using (coalesce(auth.jwt()->'app_metadata'->>'role','') = 'supervisor');

-- El rol supervisor se asigna en app_metadata del usuario Auth desde entorno confiable.
create or replace function public.reiniciar_conteo()
returns void language plpgsql security invoker set search_path=public
as $$
begin
  if coalesce(auth.jwt()->'app_metadata'->>'role','') <> 'supervisor' then
    raise exception 'No autorizado: se requiere rol supervisor';
  end if;
  delete from public.conteos;
end;
$$;
revoke all on function public.reiniciar_conteo() from public, anon;
grant execute on function public.reiniciar_conteo() to authenticated;

-- Secuencia para identity si el cliente necesita permisos explícitos en despliegues estrictos.
grant usage, select on sequence public.conteos_id_seq to anon, authenticated;

-- Activar eventos Postgres Changes para el panel supervisor.
do $$ begin
  alter publication supabase_realtime add table public.conteos;
exception when duplicate_object then null;
when undefined_object then null;
end $$;

-- Para el supervisor: crea usuario en Authentication > Users y asígnale app_metadata:
-- { "role": "supervisor" } mediante Admin API desde un entorno seguro.
-- NUNCA incluyas service_role key en la PWA.