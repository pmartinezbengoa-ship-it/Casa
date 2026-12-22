-- Pegar entero en Supabase > SQL Editor y ejecutar una vez.
-- Antes: Authentication > Sign In / Providers > activar "Allow anonymous sign-ins".
-- Cada móvil es un usuario anónimo; entra en la casa con un código secreto.

create table public.casas (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  creada timestamptz not null default now()
);
create table public.miembros (
  casa_id uuid not null references public.casas on delete cascade,
  user_id uuid not null references auth.users on delete cascade,
  primary key (casa_id, user_id)
);
create table public.cosas (
  casa_id uuid not null references public.casas on delete cascade,
  id text not null check (length(id) < 80),
  tipo text not null check (tipo in ('nombres','compra','tareas','gastos','facturas','planes','grupos')),
  datos jsonb not null check (length(datos::text) < 5000),
  borrado boolean not null default false,
  primary key (casa_id, id)
);

alter table public.casas enable row level security;
alter table public.miembros enable row level security;
alter table public.cosas enable row level security;

create function public.es_miembro(c uuid) returns boolean
language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.miembros m where m.casa_id = c and m.user_id = (select auth.uid())) $$;

-- casas y miembros no tienen políticas: solo se tocan desde las funciones de abajo.
create policy ver on public.cosas for select to authenticated using (public.es_miembro(casa_id));
create policy crear on public.cosas for insert to authenticated with check (public.es_miembro(casa_id));
create policy cambiar on public.cosas for update to authenticated using (public.es_miembro(casa_id)) with check (public.es_miembro(casa_id));

create function public.crear_casa() returns json
language plpgsql security definer set search_path = '' as $$
declare c public.casas; k text;
begin
  if auth.uid() is null then raise exception 'sin sesion'; end if;
  k := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12)) || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 4));
  insert into public.casas (codigo) values (k) returning * into c;
  insert into public.miembros values (c.id, auth.uid());
  return json_build_object('id', c.id, 'codigo', c.codigo);
end $$;

create function public.unirse(k text) returns json
language plpgsql security definer set search_path = '' as $$
declare c public.casas;
begin
  if auth.uid() is null then raise exception 'sin sesion'; end if;
  select * into c from public.casas where codigo = upper(regexp_replace(k, '[^0-9A-Za-z]', '', 'g'));
  if c.id is null then return null; end if;
  insert into public.miembros values (c.id, auth.uid()) on conflict do nothing;
  return json_build_object('id', c.id, 'codigo', c.codigo);
end $$;

revoke all on public.casas, public.miembros, public.cosas from anon, authenticated;
grant select, insert, update on public.cosas to authenticated;
revoke all on function public.es_miembro(uuid), public.crear_casa(), public.unirse(text) from public, anon;
grant execute on function public.es_miembro(uuid), public.crear_casa(), public.unirse(text) to authenticated;
