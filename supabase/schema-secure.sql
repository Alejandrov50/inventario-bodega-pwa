-- Esquema seguro para Inventario Bodega PWA.
-- Ejecutar SOLO después de desplegar la versión de la app que inicia sesión
-- y envía usuario_id en cada evento de conteo.
-- Crea tablas, vista, RLS y permisos para supervisor/operarios autenticados.

create extension if not exists pgcrypto;

create table if not exists public.productos (
  codigo_barras text primary key,
  nombre text not null,
  categoria text,
  stock_teorico integer not null default 0
);

create table if not exists public.conteos (
  id bigint generated always as identity primary key,
  evento_id uuid not null unique default gen_random_uuid(),
  usuario_id uuid not null references auth.users(id) on delete restrict,
  codigo_barras text not null,
  cantidad integer not null default 1 check (cantidad > 0),
  operario text not null,
  pasillo_zona text,
  creado_en timestamptz not null default now()
);

-- Migración segura para la tabla creada por la versión inicial del proyecto.
-- Los conteos históricos quedan con usuario_id NULL; los nuevos se validan contra auth.uid().
alter table public.conteos
  add column if not exists usuario_id uuid references auth.users(id) on delete restrict;

create index if not exists conteos_codigo_idx on public.conteos(codigo_barras);
create index if not exists conteos_usuario_idx on public.conteos(usuario_id);
create index if not exists conteos_fecha_idx on public.conteos(creado_en desc);

create or replace view public.catalogo_operario
as
select codigo_barras, nombre, categoria
from public.productos;

create or replace view public.reporte_final_inventario
as
select
  coalesce(p.codigo_barras, c.codigo_barras) as codigo_barras,
  coalesce(p.nombre, 'PRODUCTO NO REGISTRADO') as nombre,
  coalesce(p.stock_teorico, 0)::bigint as stock_sistema,
  coalesce(c.total_contado, 0)::bigint as total_contado,
  (coalesce(c.total_contado, 0) - coalesce(p.stock_teorico, 0))::bigint as diferencia
from public.productos p
full outer join (
  select codigo_barras, sum(cantidad)::bigint as total_contado
  from public.conteos
  group by codigo_barras
) c on c.codigo_barras = p.codigo_barras
where (select auth.jwt()->'app_metadata'->>'role') = 'supervisor';

alter table public.productos enable row level security;
alter table public.conteos enable row level security;

-- Eliminar permisos/políticas de la configuración abierta anterior.
revoke all on public.productos from anon, authenticated;
revoke all on public.conteos from anon, authenticated;
revoke all on public.reporte_final_inventario from anon, authenticated;
revoke all on public.catalogo_operario from anon, authenticated;

drop policy if exists catalog_read on public.productos;
drop policy if exists catalog_read_authenticated on public.productos;
drop policy if exists supervisor_read_products on public.productos;
drop policy if exists catalog_upsert on public.productos;
drop policy if exists catalog_update on public.productos;
drop policy if exists supervisor_insert_products on public.productos;
drop policy if exists supervisor_update_products on public.productos;
drop policy if exists operators_insert_counts on public.conteos;
-- Retirar también los nombres usados por el esquema inicial; las políticas permisivas
-- se combinan con OR y, si quedan activas, anularían el aislamiento por usuario.
drop policy if exists counts_read on public.conteos;
drop policy if exists counts_insert on public.conteos;
drop policy if exists supervisor_read_counts on public.conteos;
drop policy if exists supervisor_delete_counts on public.conteos;

-- Los operarios solo ven campos públicos del catálogo, nunca el stock teórico.
grant select on public.catalogo_operario to authenticated;
create policy supervisor_read_products
on public.productos for select to authenticated
using ((select auth.jwt()->'app_metadata'->>'role') = 'supervisor');

-- Solo supervisor puede importar/modificar catálogo.
grant insert, update on public.productos to authenticated;
create policy supervisor_insert_products
on public.productos for insert to authenticated
with check ((select auth.jwt()->'app_metadata'->>'role') = 'supervisor');

create policy supervisor_update_products
on public.productos for update to authenticated
using ((select auth.jwt()->'app_metadata'->>'role') = 'supervisor')
with check ((select auth.jwt()->'app_metadata'->>'role') = 'supervisor');

-- Solo usuarios con sesión pueden insertar sus propios conteos.
grant insert on public.conteos to authenticated;
create policy operator_insert_own_counts
on public.conteos for insert to authenticated
with check (
  auth.uid() = usuario_id
  and cantidad > 0
  and length(trim(operario)) > 0
);

-- Solo supervisor puede leer todos los conteos o eliminarlos.
grant select, delete on public.conteos to authenticated;
create policy supervisor_read_counts
on public.conteos for select to authenticated
using ((select auth.jwt()->'app_metadata'->>'role') = 'supervisor');

create policy supervisor_delete_counts
on public.conteos for delete to authenticated
using ((select auth.jwt()->'app_metadata'->>'role') = 'supervisor');

-- La vista de reporte es de lectura para autenticados, pero su WHERE
-- valida el rol supervisor y solo devuelve filas para ese rol.
grant select on public.reporte_final_inventario to authenticated;

create or replace function public.reiniciar_conteo()
returns void
language plpgsql
security invoker
set search_path = public
as $$
begin
  if coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'supervisor' then
    raise exception 'No autorizado: se requiere rol supervisor';
  end if;
  delete from public.conteos;
end;
$$;

revoke all on function public.reiniciar_conteo() from public, anon;
grant execute on function public.reiniciar_conteo() to authenticated;
grant usage, select on sequence public.conteos_id_seq to authenticated;

-- Habilitar realtime para el panel supervisor.
do $$
begin
  alter publication supabase_realtime add table public.conteos;
exception
  when duplicate_object then null;
  when undefined_object then null;
end $$;

-- Asignar rol supervisor desde SQL Editor después de crear el usuario en
-- Authentication > Users. Sustituir el correo y ejecutar por separado:
-- update auth.users
-- set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb)
--   || '{"role":"supervisor"}'::jsonb
-- where email = 'TU_CORREO';
--
-- Crear 12 usuarios desde Authentication > Users y mantenerles role='operator'
-- (o sin role). Nunca exponer service_role key en el navegador.
