-- CONTROL · lo que llama la página. Cada función revisa primero que quien llama pueda entrar a CONTROL.
create or replace function control.ctl_yo() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado();
begin return jsonb_build_object('email', e, 'vigia', control._ajuste('vigia_ultima')::timestamptz, 'censo', (select c.recibido_en from control.censo c)); end $fn$;

create or replace function control.ctl_que_corre() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.dueno = 'sin dueño' desc, q.dueno, q.tipo, q.nombre), '[]') from control._que_corre() q);
end $fn$;

create or replace function control.ctl_avisos() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return (select coalesce(jsonb_agg(to_jsonb(t) order by t.gravedad = 'rojo' desc, t.desde desc nulls first), '[]') from (
    select a.origen, a.clave, a.gravedad, a.dueno, a.titulo, a.detalle, a.abierto_en desde, a.veces, a.ultima_en, true se_puede_ver, a.visto_en from control.avisos a where a.origen = 'canal' and a.cerrado_en is null and not control._descartada(a.dueno, a.clave)
    union all select 'control', c.clave, c.gravedad, c.dueno, c.titulo, c.detalle, coalesce(c.desde, a.abierto_en), 1, null, c.se_puede_ver, a.visto_en
      from control._condiciones() c left join control.avisos a on a.origen = 'control' and a.dueno = c.dueno and a.clave = c.clave and a.cerrado_en is null
     where not control._descartada(c.dueno, c.clave)) t);
end $fn$;

drop function if exists control.ctl_visto(text);
create or replace function control.ctl_visto(p_clave text, p_dueno text, p_origen text) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado(); c record;
begin
  if p_origen = 'canal' then
    update control.avisos set visto_en = now(), visto_por = e where origen = 'canal' and dueno = p_dueno and clave = p_clave and cerrado_en is null;
    if not found then raise exception 'Ese aviso ya no está abierto'; end if;
    return;
  end if;
  select * into c from control._condiciones() x where x.clave = p_clave and x.dueno = p_dueno and x.se_puede_ver;
  if not found then raise exception 'Ese aviso ya no está abierto o no se puede marcar'; end if;
  insert into control.avisos as a (origen, dueno, clave, gravedad, titulo, detalle, abierto_en, visto_en, visto_por) values ('control', c.dueno, c.clave, c.gravedad, c.titulo, c.detalle, coalesce(c.desde, now()), now(), e)
    on conflict (origen, dueno, clave) do update set visto_en = now(), visto_por = e, cerrado_en = null;
end $fn$;

-- «No corresponde»: bloquea la pareja dueño + clave hasta que se deshaga
create or replace function control.ctl_descartar(p_clave text, p_dueno text, p_origen text) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado(); c record;
begin
  if p_origen = 'control' and p_clave like 'vencio:%' then raise exception 'Una actividad vencida se renueva o se mata en Solicitudes'; end if;
  if p_origen = 'canal' then
    update control.avisos set descartada_en = now(), descartada_por = e where origen = 'canal' and dueno = p_dueno and clave = p_clave and cerrado_en is null;
    if not found then raise exception 'Ese aviso ya no está abierto'; end if;
    return;
  end if;
  select * into c from control._condiciones() x where x.clave = p_clave and x.dueno = p_dueno;
  if not found then raise exception 'Ese aviso ya no está abierto'; end if;
  insert into control.avisos as a (origen, dueno, clave, gravedad, titulo, detalle, abierto_en, descartada_en, descartada_por, casos)
    values ('control', c.dueno, c.clave, c.gravedad, c.titulo, c.detalle, coalesce(c.desde, now()), now(), e, (select k.nombres from control._censo_casos() k where k.clave = c.clave))
    on conflict (origen, dueno, clave) do update set descartada_en = now(), descartada_por = e, casos = excluded.casos;
end $fn$;

create or replace function control.ctl_descartadas() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return (select coalesce(jsonb_agg(jsonb_build_object('clave', a.clave, 'dueno', a.dueno, 'titulo', a.titulo, 'detalle', case when a.casos is not null then a.detalle end, 'cuando', a.descartada_en) order by a.descartada_en desc), '[]') from control.avisos a where a.descartada_en is not null);
end $fn$;

-- deshacer: si el problema sigue abierto, la alerta vuelve a verse
create or replace function control.ctl_corresponde(p_clave text, p_dueno text) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  update control.avisos set descartada_en = null, descartada_por = null, visto_en = null, visto_por = null where dueno = p_dueno and clave = p_clave and descartada_en is not null;
  if not found then raise exception 'Esa alerta no estaba marcada'; end if;
end $fn$;

-- ---------- pestaña «Solicitudes» ----------
create or replace function control.ctl_solicitudes() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return (select coalesce(jsonb_agg(to_jsonb(s) || jsonb_build_object('sello', control._sello(s), 'dias', s.vence - control._hoy(), 'fija', s.nombre = 'control-vigia',
      'reemplaza', (select jsonb_build_object('horario', v.horario, 'comando', v.comando) from control.solicitudes v where s.estado = 'pendiente' and v.donde = s.donde and v.nombre = s.nombre and v.estado in ('aprobada', 'vencida')))
      order by s.pedida_en desc, s.id desc), '[]') from control.solicitudes s
    where s.estado in ('pendiente', 'aprobada', 'vencida') or (s.estado = 'muerta' and s.donde <> 'base' and s.apagada_en is null) or s.decidida_en > now() - interval '30 days');
end $fn$;

create or replace function control.ctl_decidir(p_id bigint, p_sello text, p_aprobar boolean, p_nota text default null) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado(); s control.solicitudes; hay boolean;
begin
  if p_aprobar is null then raise exception 'Falta la decisión'; end if;
  perform pg_advisory_xact_lock(hashtext('control.solicitudes'));
  select * into s from control.solicitudes where id = p_id for update;
  if s.id is null or s.estado <> 'pendiente' then raise exception 'Esa solicitud ya no está pendiente'; end if;
  if control._sello(s) is distinct from p_sello then raise exception 'La solicitud cambió desde que la viste. Vuelve a leerla'; end if;
  if p_aprobar then
    if s.vence < control._hoy() then raise exception 'La fecha de vencimiento ya pasó. Recházala y que la pidan de nuevo'; end if;
    update control.solicitudes set estado = 'reemplazada' where donde = s.donde and nombre = s.nombre and estado in ('aprobada', 'vencida');
    if s.donde = 'base' then perform control._poner_reloj(s); end if;
    update control.solicitudes set estado = 'aprobada', decidida_en = now(), decidida_por = e, nota = left(p_nota, 500) where id = s.id;
  else
    select exists (select 1 from control.solicitudes where donde = s.donde and nombre = s.nombre and estado = 'aprobada') into hay;    -- si era un cambio, sigue lo que ya estaba aprobado
    if s.donde = 'base' and not hay then perform control._quitar_reloj(s.nombre); end if;
    update control.solicitudes set estado = 'rechazada', decidida_en = now(), decidida_por = e, nota = left(p_nota, 500) where id = s.id;
  end if;
end $fn$;

create or replace function control.ctl_renovar(p_ids bigint[], p_vence date) returns integer language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado(); s control.solicitudes; n integer := 0;
begin
  if p_vence is null or p_vence <= control._hoy() or p_vence > control._hoy() + 370 then raise exception 'La nueva fecha va desde mañana hasta un año más'; end if;
  perform pg_advisory_xact_lock(hashtext('control.solicitudes'));
  for s in select * from control.solicitudes x where x.id = any (p_ids) and x.estado in ('aprobada', 'vencida') for update loop
    if s.donde = 'base' and s.estado = 'vencida' then perform control._poner_reloj(s); end if;
    update control.solicitudes set estado = 'aprobada', vence = p_vence, decidida_en = now(), decidida_por = e,
      hecha_en = case when apagada_en is null then hecha_en end, de_origen = de_origen and apagada_en is null, apagada_en = null where id = s.id;
    n := n + 1;
  end loop;
  return n;
end $fn$;

create or replace function control.ctl_matar(p_id bigint) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado(); s control.solicitudes;
begin
  perform pg_advisory_xact_lock(hashtext('control.solicitudes'));
  select * into s from control.solicitudes where id = p_id and estado in ('aprobada', 'vencida') for update;
  if s.id is null then raise exception 'Esa actividad ya no está vigente'; end if;
  if s.donde = 'base' then perform control._quitar_reloj(s.nombre); end if;
  update control.solicitudes set estado = 'muerta', decidida_en = now(), decidida_por = e where id = s.id;
  delete from control.senales where dueno = s.dueno and clave = s.nombre;
end $fn$;

-- ---------- pestaña «Usuarios» ----------
create or replace function control.ctl_usuarios() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return jsonb_build_object(
    'permisos', (select coalesce(jsonb_agg(jsonb_build_object('permiso', l.permiso, 'dueno', l.dueno, 'titulo', l.titulo, 'fijo', l.fijo,
        'conectado', l.dueno = 'CONTROL' or exists (select 1 from pg_proc p where p.pronamespace <> 'control'::regnamespace and p.prosrc ~ 'control\.puede' and strpos(p.prosrc, split_part(l.permiso, ':', 1) || ':') > 0)) order by l.permiso), '[]') from control.permisos_lista l),
    'personas', (select coalesce(jsonb_agg(jsonb_build_object('email', p.email, 'nombre', p.nombre, 'programa', p.programa, 'cuenta', u.id is not null, 'ultima', u.last_sign_in_at,
        'tiene', (select coalesce(jsonb_agg(x.permiso), '[]') from control.permisos x where x.email = p.email)) order by p.programa, p.nombre), '[]')
      from control.personas p left join auth.users u on lower(u.email) = p.email));
end $fn$;

create or replace function control.ctl_permiso(p_email text, p_permiso text, p_tiene boolean) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado();
begin
  if p_tiene is null then raise exception 'Falta marcar o desmarcar'; end if;
  if not exists (select 1 from control.personas where email = p_email and not programa) then raise exception 'Esa persona no está en la lista, o es un programa'; end if;
  if not exists (select 1 from control.permisos_lista where permiso = p_permiso and not fijo) then raise exception 'Ese permiso no se cambia desde aquí'; end if;
  if p_tiene then insert into control.permisos (email, permiso, por) values (p_email, p_permiso, e) on conflict do nothing;
  else delete from control.permisos where email = p_email and permiso = p_permiso; end if;
end $fn$;

create or replace function control.ctl_persona(p_email text, p_nombre text) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare m text := lower(btrim(coalesce(p_email, '')));
begin
  perform control._autorizado();
  if m !~ '^[a-z0-9._-]+@cromtek\.cl$' then raise exception 'El correo debe ser @cromtek.cl'; end if;
  if btrim(coalesce(p_nombre, '')) = '' then raise exception 'Escribe el nombre'; end if;
  insert into control.personas (email, nombre) values (m, left(btrim(p_nombre), 80)) on conflict (email) do nothing;
end $fn$;

-- la pregunta que hace la función de borde «usuarios» antes de tocar una clave, con la sesión de quien la llama
create or replace function control.ctl_clave_permitida(p_email text) returns text language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  if not exists (select 1 from control.personas where email = lower(btrim(p_email)) and not programa) then raise exception 'Esa persona no está en la lista, o es un programa'; end if;
  return lower(btrim(p_email));
end $fn$;

-- ---------- permisos de la base: la página solo llama a ctl_*; las puertas, solo desde la base ----------
revoke all on all tables in schema control from public, anon, authenticated, service_role;
revoke all on all functions in schema control from public, anon, authenticated, service_role;
grant usage on schema control to authenticated;
do $do$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'control'::regnamespace and p.proname like 'ctl\_%' loop execute 'grant execute on function ' || f || ' to authenticated'; end loop;
end $do$;
