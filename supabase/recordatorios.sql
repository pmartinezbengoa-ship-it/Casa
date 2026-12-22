-- Avisos a una hora ("¿Habéis bajado la basura?"). Pegar entero en Supabase > SQL Editor y ejecutar,
-- después de avisos.sql y con la función "avisos" actualizada. Se puede repetir sin problema.

create table if not exists public.recordados (
  casa_id uuid not null references public.casas on delete cascade,
  id text not null,
  cuando text not null,
  primary key (casa_id, id, cuando)
);
alter table public.recordados enable row level security;
revoke all on public.recordados from anon, authenticated;

-- Tareas sin hacer cuya hora de aviso ha llegado en la última media hora y aún no se han avisado
create or replace function public.recordatorios_ahora()
returns table (casa_id uuid, id text, cuando text, texto text, quien text)
language sql stable security definer set search_path = '' as $$
  select c.casa_id, c.id, (c.datos->>'f') || ' ' || (c.datos->>'h'),
    left(coalesce(nullif(c.datos->>'p', ''), 'Recordatorio: ' || (c.datos->>'t')), 200), c.datos->>'q'
  from public.cosas c
  where c.tipo = 'tareas' and not c.borrado
    and coalesce(c.datos->>'ok', 'false') = 'false' and c.datos->>'rut' is null
    and c.datos->>'h' ~ '^\d\d:\d\d$'
    and (c.datos->>'f') || ' ' || (c.datos->>'h')
      between to_char((now() - interval '30 minutes') at time zone 'Europe/Madrid', 'YYYY-MM-DD HH24:MI')
          and to_char(now() at time zone 'Europe/Madrid', 'YYYY-MM-DD HH24:MI')
    and not exists (select 1 from public.recordados r
      where r.casa_id = c.casa_id and r.id = c.id and r.cuando = (c.datos->>'f') || ' ' || (c.datos->>'h'))
$$;

-- Las marca como avisadas y devuelve a qué móviles hay que mandarlas
create or replace function public.recordatorios_pendientes() returns json
language plpgsql security definer set search_path = '' as $$
declare r json;
begin
  with p as (select * from public.recordatorios_ahora()),
  m as (insert into public.recordados select p.casa_id, p.id, p.cuando from p on conflict do nothing
        returning recordados.casa_id, recordados.id)
  select coalesce(json_agg(json_build_object('texto', p.texto, 'endpoint', v.endpoint, 'p256dh', v.p256dh, 'auth', v.auth)), '[]'::json)
  into r from m join p using (casa_id, id)
  join public.avisos v on v.casa_id = p.casa_id and (p.quien = '2' or v.persona::text = p.quien);
  return r;
end $$;

revoke all on function public.recordatorios_ahora(), public.recordatorios_pendientes() from public, anon, authenticated;
grant execute on function public.recordatorios_pendientes() to service_role;

-- Cada minuto, si hay algo que avisar, despierta a la función
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('recordatorios-casa', '* * * * *', $$
  select net.http_post(
    url := 'https://fbpeqvjfunuoazgcpeyz.supabase.co/functions/v1/clever-action',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := '{"accion": "recordar"}'::jsonb)
  where exists (select 1 from public.recordatorios_ahora())
$$);
