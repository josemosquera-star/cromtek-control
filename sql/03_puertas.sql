-- CONTROL · puertas para los orquestadores. Solo se pueden llamar desde la base (rol postgres). Ejemplos en el README.
create or replace function control._norm(p text) returns text language plpgsql stable set search_path to 'pg_catalog' as $fn$
begin
  if btrim(coalesce(p, '')) = '' or length(p) > 40 then raise exception 'Falta el dueño'; end if;
  return coalesce((select d.dueno from control.duenos d where d.clave = lower(btrim(p))), upper(btrim(p)));
end $fn$;

create or replace function control._clave(p text) returns text language plpgsql immutable set search_path to 'pg_catalog' as $fn$
begin
  if btrim(coalesce(p, '')) = '' or length(p) > 200 then raise exception 'La clave va de 1 a 200 letras'; end if;
  return btrim(p);
end $fn$;

-- ---------- alertas ----------
create or replace function control._descartada(p_dueno text, p_clave text) returns boolean language sql stable set search_path to 'pg_catalog' as $fn$
  select exists (select 1 from control.avisos where dueno = p_dueno and clave = p_clave and descartada_en is not null) $fn$;

create or replace function control.descartadas_de(p_dueno text) returns table (clave text, titulo text, cuando timestamptz) language sql stable set search_path to 'pg_catalog' as $fn$
  select a.clave, a.titulo, a.descartada_en from control.avisos a where a.dueno = control._norm(p_dueno) and a.descartada_en is not null order by a.descartada_en desc $fn$;

create or replace function control.avisar(p_dueno text, p_clave text, p_gravedad text, p_titulo text, p_detalle text default null) returns text
language plpgsql set search_path to 'pg_catalog' as $fn$
declare d text := control._norm(p_dueno); c text := control._clave(p_clave); r record;
begin
  if p_gravedad is null or p_gravedad not in ('rojo', 'ambar') then raise exception 'La gravedad es ''rojo'' o ''ambar'''; end if;
  if btrim(coalesce(p_titulo, '')) = '' then raise exception 'Falta el título'; end if;
  if control._descartada(d, c) then return 'no_corresponde'; end if;
  insert into control.avisos as a (origen, dueno, clave, gravedad, titulo, detalle) values ('canal', d, c, p_gravedad, left(btrim(p_titulo), 200), left(p_detalle, 2000))
  on conflict (origen, dueno, clave) do update set gravedad = excluded.gravedad, titulo = excluded.titulo, detalle = excluded.detalle, ultima_en = now(),
    veces = case when a.cerrado_en is null then a.veces + 1 else 1 end,
    abierto_en = case when a.cerrado_en is null then a.abierto_en else now() end,
    visto_en = case when a.cerrado_en is null and not (a.gravedad = 'ambar' and excluded.gravedad = 'rojo') then a.visto_en end,   -- si empeora o vuelve, hay que verla de nuevo
    visto_por = case when a.cerrado_en is null and not (a.gravedad = 'ambar' and excluded.gravedad = 'rojo') then a.visto_por end,
    cerrado_en = null, nota_cierre = null
  returning a.veces, (xmax = 0) nueva into r;
  return case when r.nueva then 'abierta' when r.veces = 1 then 'reabierta' else 'actualizada: ' || r.veces || ' veces' end;
end $fn$;

create or replace function control.resolver(p_dueno text, p_clave text, p_nota text default null) returns text language plpgsql set search_path to 'pg_catalog' as $fn$
declare d text := control._norm(p_dueno); c text := control._clave(p_clave); n integer; s integer; otro text;
begin
  update control.avisos set cerrado_en = now(), nota_cierre = left(p_nota, 500) where origen = 'canal' and dueno = d and clave = c and cerrado_en is null;
  get diagnostics n = row_count;
  delete from control.senales where dueno = d and clave = c;             -- si esa clave era una señal, se deja de esperar
  get diagnostics s = row_count;
  if n + s > 0 then return concat_ws(' y ', case when n > 0 then 'cerrada' end, case when s > 0 then 'señal retirada' end); end if;
  select a.dueno into otro from control.avisos a where a.origen = 'canal' and a.clave = c and a.cerrado_en is null limit 1;
  if otro is not null then raise exception 'Esa alerta es de %: solo % la cierra', otro, otro; end if;
  return 'no estaba abierta';
end $fn$;

create or replace function control.senal(p_dueno text, p_clave text, p_cada_min integer, p_titulo text) returns text language plpgsql set search_path to 'pg_catalog' as $fn$
begin
  if p_cada_min is null or p_cada_min not between 1 and 100000 then raise exception 'p_cada_min va de 1 a 100000 minutos'; end if;
  if btrim(coalesce(p_titulo, '')) = '' then raise exception 'Falta el título'; end if;
  insert into control.senales (dueno, clave, cada_min, titulo) values (control._norm(p_dueno), control._clave(p_clave), p_cada_min, left(btrim(p_titulo), 200))
  on conflict (dueno, clave) do update set cada_min = excluded.cada_min, titulo = excluded.titulo, ultima_en = now();
  return 'anotada';
end $fn$;

-- ---------- actividades periódicas ----------
create or replace function control._horario_ok(p text) returns boolean language sql immutable set search_path to 'pg_catalog' as $fn$
  select coalesce(array_length(f, 1), 0) = 5 and control._campo(f[1], 0, 59) is not null and control._campo(f[2], 0, 23) is not null and control._campo(f[3], 1, 31) is not null
     and control._campo(f[4], 1, 12) is not null and control._campo(f[5], 0, 7) is not null from (select regexp_split_to_array(btrim(p), '\s+') f) x $fn$;

create or replace function control._hoy() returns date language sql stable set search_path to 'pg_catalog' as $fn$ select (now() at time zone 'America/Santiago')::date $fn$;

-- lo que se ve en la página es lo que se aprueba: si cambia una letra, cambia la huella
create or replace function control._sello(s control.solicitudes) returns text language sql stable set search_path to 'pg_catalog' as $fn$
  select md5(jsonb_build_array(s.id, s.dueno, s.nombre, s.donde, s.que_hace, s.horario, s.comando, s.vence::text)::text) $fn$;

create or replace function control._poner_reloj(s control.solicitudes) returns void language plpgsql set search_path to 'pg_catalog' as $fn$
declare j bigint;
begin
  j := cron.schedule(s.nombre, s.horario, s.comando);
  perform cron.alter_job(job_id := j, active := true);
end $fn$;
create or replace function control._quitar_reloj(p_nombre text) returns void language plpgsql set search_path to 'pg_catalog' as $fn$
begin
  if p_nombre = 'control-vigia' then raise exception 'El vigía no se puede quitar: sin él no hay avisos'; end if;
  perform cron.unschedule(j.jobid) from (select jobid from cron.job where jobname = p_nombre) j;
end $fn$;

create or replace function control.solicitar(p_dueno text, p_nombre text, p_donde text, p_que_hace text, p_horario text, p_comando text, p_vence date) returns bigint
language plpgsql set search_path to 'pg_catalog' as $fn$
declare d text := control._norm(p_dueno); n text := btrim(coalesce(p_nombre, '')); h text := nullif(btrim(coalesce(p_horario, '')), ''); v control.solicitudes; p control.solicitudes; r bigint;
begin
  if p_donde is null or p_donde not in ('base', 'claude', 'windows') then raise exception 'p_donde es ''base'', ''claude'' o ''windows'''; end if;
  if length(n) not between 3 and 100 or (p_donde = 'base' and n !~ '^[A-Za-z0-9_.-]{3,60}$') then raise exception 'Nombre no válido: en la base, solo letras sin tilde, números, _ . y -'; end if;
  if n = 'control-vigia' then raise exception 'Ese nombre es de CONTROL'; end if;
  if btrim(coalesce(p_que_hace, '')) = '' or btrim(coalesce(p_comando, '')) = '' then raise exception 'Falta qué hace o el comando'; end if;
  if (p_donde = 'base' and h is null) or (h is not null and not control._horario_ok(h)) then raise exception 'Horario no válido: cinco campos, solo números, * , - y /'; end if;
  if p_vence is null or p_vence <= control._hoy() or p_vence > control._hoy() + 370 then raise exception 'El vencimiento va desde mañana hasta un año más'; end if;
  perform pg_advisory_xact_lock(hashtext('control.solicitudes'));
  select * into v from control.solicitudes s where s.donde = p_donde and s.nombre = n and s.estado in ('aprobada', 'vencida');
  if v.id is not null and v.dueno <> d then raise exception 'Ya existe «%» y es de %', n, v.dueno; end if;
  if v.estado = 'aprobada' and v.horario is not distinct from h and v.comando = p_comando then return v.id; end if;    -- ya está aprobada tal cual
  select * into p from control.solicitudes s where s.donde = p_donde and s.nombre = n and s.estado = 'pendiente';
  if p.id is not null and p.dueno <> d then raise exception 'Ya hay una solicitud pendiente para «%» y es de %', n, p.dueno; end if;
  if p.id is not null and (p.horario, p.comando, p.que_hace, p.vence) is not distinct from (h, p_comando, btrim(p_que_hace), p_vence) then return p.id; end if;
  update control.solicitudes set estado = 'reemplazada', decidida_en = now() where id = p.id;
  insert into control.solicitudes (dueno, nombre, donde, que_hace, horario, comando, vence) values (d, n, p_donde, btrim(p_que_hace), h, p_comando, p_vence) returning id into r;
  return r;
end $fn$;

create or replace function control.solicitud(p_id bigint) returns jsonb language plpgsql stable set search_path to 'pg_catalog' as $fn$
declare s control.solicitudes;
begin
  select * into s from control.solicitudes where id = p_id;
  if s.id is null then raise exception 'No existe la solicitud %', p_id; end if;
  return jsonb_build_object('id', s.id, 'dueno', s.dueno, 'nombre', s.nombre, 'donde', s.donde, 'estado', s.estado, 'vence', s.vence, 'nota', s.nota, 'hecha_en', s.hecha_en,
    'que_sigue', case when s.estado = 'pendiente' then 'esperar: todavía no la creas'
      when s.estado = 'aprobada' and s.donde <> 'base' and s.hecha_en is null then 'créala y llama a control.solicitud_hecha(' || s.id || ')'
      when s.estado in ('vencida', 'muerta') and s.donde <> 'base' and s.apagada_en is null then 'apágala y llama a control.solicitud_hecha(' || s.id || ')'
      when s.estado = 'aprobada' then 'nada: está corriendo' else 'nada' end);
end $fn$;

create or replace function control.solicitud_hecha(p_id bigint) returns text language plpgsql set search_path to 'pg_catalog' as $fn$
declare s control.solicitudes;
begin
  select * into s from control.solicitudes where id = p_id for update;
  if s.id is null then raise exception 'No existe la solicitud %', p_id; end if;
  if s.donde = 'base' then raise exception 'Los relojes de la base los crea y los quita CONTROL: no hay nada que confirmar'; end if;
  if s.estado = 'aprobada' then update control.solicitudes set hecha_en = now() where id = p_id; return 'creada'; end if;
  if s.estado in ('vencida', 'muerta') then update control.solicitudes set apagada_en = now() where id = p_id; return 'apagada'; end if;
  raise exception 'La solicitud % está %: no se puede crear', p_id, s.estado;
end $fn$;

-- ---------- relevo de las condiciones provisorias ----------
create or replace function control.relevar(p_dueno text, p_condicion text) returns text language plpgsql set search_path to 'pg_catalog' as $fn$
declare d text := control._norm(p_dueno); c control.condiciones;
begin
  select * into c from control.condiciones where condicion = btrim(p_condicion);
  if c.condicion is null then raise exception 'No existe esa condición. Las hay: %', (select string_agg(condicion, ', ' order by condicion) from control.condiciones where activa); end if;
  if c.dueno <> d then raise exception 'Esa condición es de %', c.dueno; end if;
  update control.condiciones set activa = false, relevada_en = coalesce(relevada_en, now()) where condicion = c.condicion;
  return 'apagada';
end $fn$;

-- ---------- permisos ----------
create or replace function control.puede(p_email text, p_permiso text) returns boolean language sql stable security definer set search_path to 'pg_catalog' as $fn$
  select exists (select 1 from control.permisos where email = lower(btrim(p_email)) and permiso = p_permiso) $fn$;

create or replace function control.permiso_nuevo(p_dueno text, p_permiso text, p_titulo text) returns text language plpgsql set search_path to 'pg_catalog' as $fn$
declare d text := control._norm(p_dueno); otro text;
begin
  if p_permiso is null or p_permiso !~ '^[a-z]+:[a-z_]+$' or btrim(coalesce(p_titulo, '')) = '' then raise exception 'El permiso se escribe app:rol, con título'; end if;
  select l.dueno into otro from control.permisos_lista l where split_part(l.permiso, ':', 1) = split_part(p_permiso, ':', 1) and l.dueno <> d limit 1;
  if otro is not null then raise exception 'Los permisos % son de %', split_part(p_permiso, ':', 1), otro; end if;
  insert into control.permisos_lista (permiso, dueno, titulo) values (p_permiso, d, left(btrim(p_titulo), 60)) on conflict (permiso) do update set titulo = excluded.titulo;
  return 'listo: nadie lo tiene hasta que se marque en la página';
end $fn$;
