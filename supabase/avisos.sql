-- Avisos en el móvil. Pegar entero en Supabase > SQL Editor y ejecutar una vez, después de esquema.sql.

create table public.avisos (
  endpoint text primary key check (length(endpoint) < 1000 and endpoint ~ '^https://([a-z0-9.-]+\.)?(fcm\.googleapis\.com|push\.apple\.com|push\.services\.mozilla\.com|notify\.windows\.com)/'),
  p256dh text not null check (length(p256dh) < 200),
  auth text not null check (length(auth) < 100),
  persona smallint not null check (persona in (0, 1)),
  casa_id uuid not null references public.casas on delete cascade,
  user_id uuid not null references auth.users on delete cascade
);
-- Claves con las que se firman los avisos. Las crea la función sola; nunca salen de aquí.
create table public.avisos_claves (
  id smallint primary key default 1 check (id = 1),
  publica text not null,
  privada jsonb not null,
  firmas jsonb not null default '{}'
);
alter table public.avisos enable row level security;
alter table public.avisos_claves enable row level security;
revoke all on public.avisos, public.avisos_claves from anon, authenticated;

-- Para la app
create function public.guardar_aviso(casa uuid, e text, p text, a text, quien int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.es_miembro(casa) then raise exception 'no es miembro'; end if;
  insert into public.avisos values (e, p, a, quien, casa, auth.uid())
  on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth,
    persona = excluded.persona, casa_id = excluded.casa_id, user_id = excluded.user_id;
end $$;
create function public.quitar_aviso(e text) returns void
language sql security definer set search_path = '' as
$$ delete from public.avisos where endpoint = e and user_id = (select auth.uid()) $$;

-- Solo para la función "avisos"
create function public.avisos_clave(pub text, priv jsonb) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if pub is not null then
    insert into public.avisos_claves (publica, privada) values (pub, priv) on conflict do nothing;
  end if;
  return (select row_to_json(c) from public.avisos_claves c);
end $$;
create function public.avisos_firma(aud text, firma jsonb) returns void
language sql security definer set search_path = '' as
$$ update public.avisos_claves set firmas = firmas || jsonb_build_object(aud, firma) where id = 1 $$;
create function public.avisos_para(u uuid, casa uuid, de int) returns json
language sql security definer set search_path = '' as $$
  select case when exists (select 1 from public.miembros m where m.casa_id = casa and m.user_id = u)
    then (select coalesce(json_agg(json_build_object('endpoint', v.endpoint, 'p256dh', v.p256dh, 'auth', v.auth)), '[]'::json)
          from public.avisos v where v.casa_id = casa and v.user_id <> u and v.persona <> de) end $$;
create function public.avisos_caducado(e text) returns void
language sql security definer set search_path = '' as $$ delete from public.avisos where endpoint = e $$;

revoke all on function public.guardar_aviso(uuid, text, text, text, int), public.quitar_aviso(text),
  public.avisos_clave(text, jsonb), public.avisos_firma(text, jsonb), public.avisos_para(uuid, uuid, int),
  public.avisos_caducado(text) from public, anon, authenticated;
grant execute on function public.guardar_aviso(uuid, text, text, text, int), public.quitar_aviso(text) to authenticated;
grant execute on function public.avisos_clave(text, jsonb), public.avisos_firma(text, jsonb),
  public.avisos_para(uuid, uuid, int), public.avisos_caducado(text) to service_role;
