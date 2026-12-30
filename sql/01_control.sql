-- CONTROL · estructura y funciones. Solo LEE los esquemas de los demás; solo ESCRIBE en control.*
-- Los datos de otros esquemas se leen dentro de funciones, no con vistas: una vista impediría a los dueños cambiar sus tablas.
create schema if not exists control;
revoke all on schema control from public, anon, authenticated;
comment on schema control is 'CONTROL: qué corre solo en operaciones y qué falló. Solo lee los demás esquemas.';

create table if not exists control.usuarios (
  email text primary key check (email = lower(email)), activo boolean not null default true, creado_en timestamptz not null default now());
create table if not exists control.duenos (
  clave text primary key, dueno text not null);                      -- clave = esquema o prefijo del nombre
create table if not exists control.ajustes (
  clave text primary key, valor text not null, nota text);
create table if not exists control.declarados (
  nombre text primary key, dueno text not null, donde text not null, -- 'Claude' | 'Windows' | 'Función de borde'
  para_que text not null, gatillo text not null,
  horario text,                                                       -- cron de 5 campos, hora de Chile; vacío = no tiene hora
  margen_min integer not null default 120,                            -- cuánto se espera su huella
  huella text,                                                        -- cuál de las huellas fijas de control._huella
  vence date not null, declarado_en timestamptz not null default now());
create table if not exists control.horarios_vistos (
  jobid bigint primary key, horario text not null, activo boolean not null, visto_desde timestamptz not null default now(),
  respuesta_http integer, respuesta_en timestamptz);                  -- última respuesta de la función de borde que llama
create table if not exists control.avisos (
  id bigint generated always as identity primary key, clave text not null, gravedad text not null check (gravedad in ('rojo','ambar')),
  dueno text not null, titulo text not null, detalle text,
  abierto_en timestamptz not null default now(), cerrado_en timestamptz, visto_en timestamptz, visto_por text);
create unique index if not exists avisos_abierto on control.avisos (clave) where cerrado_en is null;

alter table control.usuarios enable row level security;
alter table control.duenos enable row level security;
alter table control.ajustes enable row level security;
alter table control.declarados enable row level security;
alter table control.horarios_vistos enable row level security;
alter table control.avisos enable row level security;

-- ---------- ayudas ----------
create or replace function control._autorizado() returns text language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
declare e text := lower(coalesce(auth.jwt()->>'email', ''));
begin
  if not exists (select 1 from control.usuarios u where u.email = e and u.activo) then raise exception 'Tu usuario no está autorizado en Control'; end if;
  return e;
end $fn$;

create or replace function control._ajuste(p text) returns text language sql stable set search_path to 'pg_catalog' as $fn$
  select valor from control.ajustes where clave = p $fn$;

-- dueño: primero el prefijo del nombre; si no, el primer esquema conocido que nombra el comando
create or replace function control._dueno(p_nombre text, p_comando text default '') returns text language sql stable set search_path to 'pg_catalog' as $fn$
  select coalesce(
    (select d.dueno from control.duenos d where d.clave = lower(split_part(translate(p_nombre, '-.', '__'), '_', 1))),
    (select d.dueno from regexp_matches(coalesce(p_comando, ''), '\m([a-z_]+)\.', 'g') with ordinality m(x, n) join control.duenos d on d.clave = m.x[1] order by m.n limit 1),
    'sin dueño') $fn$;

create or replace function control._campo(p text, lo integer, hi integer) returns integer[] language plpgsql immutable set search_path to 'pg_catalog' as $fn$
declare parte text; m text[]; a integer; b integer; r integer[] := '{}';
begin
  foreach parte in array string_to_array(p, ',') loop
    m := regexp_match(parte, '^(\*|\d+)(?:-(\d+))?(?:/([1-9]\d*))?$');
    if m is null then return null; end if;
    a := case when m[1] = '*' then lo else m[1]::integer end;
    b := case when m[2] is not null then m[2]::integer when m[1] = '*' or m[3] is not null then hi else a end;
    if a < lo or b > hi then return null; end if;
    r := r || array(select generate_series(a, b, coalesce(m[3], '1')::integer));
  end loop;
  return r;
end $fn$;

-- última vez que le tocaba a un horario cron, hasta p_hasta. Vacío = no se puede leer, o no le tocó en 35 días
create or replace function control._cita(p_horario text, p_hasta timestamptz, p_zona text) returns timestamptz language plpgsql stable set search_path to 'pg_catalog' as $fn$
declare f text[] := regexp_split_to_array(btrim(p_horario), '\s+'); mi integer[]; ho integer[]; dm integer[]; me integer[]; ds integer[];
        d date; ok boolean; r timestamptz;
begin
  if coalesce(array_length(f, 1), 0) <> 5 then return null; end if;
  mi := control._campo(f[1], 0, 59); ho := control._campo(f[2], 0, 23); dm := control._campo(f[3], 1, 31); me := control._campo(f[4], 1, 12); ds := control._campo(f[5], 0, 7);
  if mi is null or ho is null or dm is null or me is null or ds is null then return null; end if;
  if 7 = any (ds) then ds := ds || 0; end if;
  for i in 0..35 loop
    d := (p_hasta at time zone p_zona)::date - i;
    ok := case when left(f[3], 1) = '*' or left(f[5], 1) = '*' then extract(day from d)::integer = any (dm) and extract(dow from d)::integer = any (ds)
               else extract(day from d)::integer = any (dm) or extract(dow from d)::integer = any (ds) end;
    if ok and extract(month from d)::integer = any (me) then
      select max(t) into r from (select (d + make_time(h, m, 0)) at time zone p_zona t from unnest(ho) h, unnest(mi) m) x where t <= p_hasta;
      if r is not null then return r; end if;
    end if;
  end loop;
  return null;
end $fn$;

-- huellas fijas: dónde se ve, en la base, que algo de afuera corrió
create or replace function control._huella(p text) returns timestamptz language plpgsql stable set search_path to 'pg_catalog' as $fn$
begin
  return case p
    when 'lector'   then (select max(ultimo_latido) from comex.comex_laudus_agente)
    when 'escritor' then (select max(ultimo_latido) from laudus.escritor_latido)
    when 'barrido'  then (select max(procesado_en) from comex.comex_correo_barrido where thread_id like 'resumen:%') end;
exception when others then return null;
end $fn$;

create or replace function control._relojes() returns table (jobid bigint, nombre text, horario text, activo boolean, comando text, dueno text, borde text,
    ultima timestamptz, estado text, fallas7 bigint, racha bigint, racha_desde timestamptz, http integer, tocaba timestamptz, atrasado boolean)
language sql stable set search_path to 'pg_catalog' as $fn$
  with r as materialized (select d.jobid, d.runid, d.status, d.start_time from cron.job_run_details d where d.runid >= coalesce(control._ajuste('runid_piso')::bigint, 0)),
  a as (select r.jobid, max(r.runid) ult, max(r.runid) filter (where r.status = 'succeeded') ok,
               count(*) filter (where r.status = 'failed' and r.start_time > now() - interval '7 days') f7 from r group by 1),
  s as (select r.jobid, count(*) n, min(r.start_time) desde from r join a on a.jobid = r.jobid where r.status = 'failed' and r.runid > coalesce(a.ok, 0) group by 1)
  select j.jobid, coalesce(j.jobname, 'reloj ' || j.jobid), j.schedule, j.active, j.command, control._dueno(coalesce(j.jobname, ''), j.command),
         (regexp_match(j.command, 'functions/v1/([A-Za-z0-9_-]+)'))[1], u.start_time, u.status, coalesce(a.f7, 0), coalesce(s.n, 0), s.desde,
         case when h.respuesta_en >= u.start_time then h.respuesta_http end, c.tocaba,
         coalesce(j.active and h.activo and h.horario = j.schedule and h.visto_desde <= c.tocaba and coalesce(u.start_time, '-infinity') < c.tocaba - interval '1 minute', false)
    from cron.job j left join a on a.jobid = j.jobid left join r u on u.runid = a.ult left join s on s.jobid = j.jobid
    left join control.horarios_vistos h on h.jobid = j.jobid
    left join lateral (select control._cita(j.schedule, now() - make_interval(mins => control._ajuste('atraso_min')::integer), current_setting('cron.timezone')) tocaba) c on true $fn$;

-- ---------- pestaña «Qué corre» ----------
create or replace function control._que_corre() returns table (tipo text, dueno text, nombre text, gatillo text, horario text, zona text, ultima timestamptz,
    resultado text, tono text, fallas7 bigint, para_que text, vence date)
language plpgsql stable set search_path to 'pg_catalog' as $fn$
begin
  return query select 'reloj'::text, r.dueno, r.nombre, 'Reloj de la base'::text, r.horario, 'UTC'::text, r.ultima,
      case when not r.activo then 'apagado' when r.atrasado then 'no corrió cuando le tocaba' when r.ultima is null then 'todavía no le toca'
           when r.estado = 'failed' then 'falló' when r.estado in ('starting', 'running', 'connecting', 'sending') then 'corriendo'
           when r.borde is not null and r.http >= 400 then 'respuesta con error' when r.borde is not null and r.http is null then 'llamada enviada' else 'ok' end,
      case when not r.activo or r.ultima is null then 'gris' when r.atrasado or r.estado = 'failed' or (r.borde is not null and r.http >= 400) then 'rojo'
           when r.borde is not null and r.http is null then 'gris' else 'verde' end,
      r.fallas7, null::text, null::date from control._relojes() r;

  return query select 'disparador'::text, control._dueno(pn.nspname), n.nspname || '.' || c.relname || ' · ' || t.tgname,
      'Al ' || concat_ws(' o ', case when t.tgtype & 4 > 0 then 'agregar' end, case when t.tgtype & 16 > 0 then 'cambiar' end,
                                case when t.tgtype & 8 > 0 then 'borrar' end, case when t.tgtype & 32 > 0 then 'vaciar' end) || ' en ' || n.nspname || '.' || c.relname,
      null::text, null::text, null::timestamptz, case when t.tgenabled = 'D' then 'apagado' else 'sin registro' end, 'gris'::text, null::bigint, null::text, null::date
    from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace join pg_proc p on p.oid = t.tgfoid join pg_namespace pn on pn.oid = p.pronamespace
   where not t.tgisinternal and n.nspname not in ('auth', 'storage', 'realtime', 'cron', 'vault', 'net', 'extensions', 'graphql', 'graphql_public', 'supabase_migrations', 'supabase_functions', 'pgbouncer');

  -- funciones de borde: las que algún reloj o función de la base llama
  return query with ll as (
      select (regexp_match(j.command, 'functions/v1/([A-Za-z0-9_-]+)'))[1] f, 'el reloj ' || j.jobname quien, true reloj, j.jobid from cron.job j where j.command ~ 'functions/v1/'
      union all select (regexp_match(p.prosrc, 'functions/v1/([A-Za-z0-9_-]+)'))[1], n.nspname || '.' || p.proname, false, null from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where p.prosrc ~ 'https://[a-z0-9]+\.supabase\.co/functions/v1/' and n.nspname <> 'control'),
    g as (select ll.f, string_agg(ll.quien, ', ' order by ll.reloj desc, ll.quien) quien, max(ll.jobid) jobid from ll where ll.f is not null group by 1)
    select 'borde'::text, control._dueno(g.f), g.f, 'La llama ' || g.quien, null::text, null::text, r.ultima,
           case when r.ultima is null then 'sin registro' when r.http >= 400 then 'respuesta con error' when r.http is null then 'llamada enviada' else 'ok' end,
           case when r.http >= 400 then 'rojo' when r.http < 400 then 'verde' else 'gris' end, null::bigint, null::text, null::date
      from g left join control._relojes() r on r.jobid = g.jobid;

  return query select case d.donde when 'Función de borde' then 'borde' else 'declarado' end, d.dueno, d.nombre, d.donde || ' · ' || d.gatillo, d.horario, 'Chile'::text, h.t,
      case when d.vence < (now() at time zone 'America/Santiago')::date then 'declaración vencida' when d.huella is null then 'no se puede saber'
           when h.t is null then 'sin huella' when d.horario is null then case when h.t > now() - interval '10 minutes' then 'encendido' else 'sin latido' end
           when h.t < control._cita(d.horario, now() - make_interval(mins => d.margen_min), 'America/Santiago') then 'no corrió cuando le tocaba' else 'ok' end,
      case when d.vence < (now() at time zone 'America/Santiago')::date then 'rojo' when d.huella is null then 'gris' when h.t is null then 'rojo'
           when d.horario is null then case when h.t > now() - interval '10 minutes' then 'verde' else 'ambar' end
           when h.t < control._cita(d.horario, now() - make_interval(mins => d.margen_min), 'America/Santiago') then 'rojo' else 'verde' end,
      null::bigint, d.para_que, d.vence
    from control.declarados d cross join lateral (select control._huella(d.huella) t) h;
end $fn$;

-- funciones que todavía usan el nombre viejo de la cola de Laudus. El nombre va partido para que esta función no se cuente a sí misma; los comentarios no cuentan.
create or replace function control._nombre_viejo() returns table (n bigint, detalle text) language sql stable set search_path to 'pg_catalog' as $fn$
  with f as (select control._dueno(s.nspname) dueno, s.nspname || '.' || p.proname nombre from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where p.prokind in ('f', 'p') and s.nspname not in ('pg_catalog', 'information_schema')
                and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ ('\mcomex_' || 'laudus_(cola|agente)\M')),
  g as (select f.dueno, count(*) c, string_agg(f.nombre, ', ' order by f.nombre) lista from f group by 1)
  select coalesce(sum(g.c), 0)::bigint, string_agg(g.dueno || ' (' || g.c || '): ' || g.lista, ' · ' order by g.dueno) from g $fn$;

-- ---------- pestaña «Avisos»: cada bloque es una condición fija ----------
-- Si un esquema ajeno cambia y un bloque no se puede leer, sale un aviso en vez de caerse la página.
create or replace function control._condiciones() returns table (clave text, gravedad text, dueno text, titulo text, detalle text, desde timestamptz, se_puede_ver boolean)
language plpgsql stable set search_path to 'pg_catalog' as $fn$
declare ahora timestamp := now() at time zone 'America/Santiago'; laboral boolean; lat interval := make_interval(mins => control._ajuste('latido_min')::integer);
        pegado interval := make_interval(mins => control._ajuste('pegado_min')::integer);
begin
  laboral := extract(isodow from ahora) <= 5 and ahora::time between control._ajuste('trabajo_desde')::time and control._ajuste('trabajo_hasta')::time;

  begin return query select 'latido:lector'::text, 'rojo'::text, 'LAUDUSLOCO'::text, 'El lector de Laudus no da señal'::text, 'Mientras siga así, nadie recibe datos nuevos de Laudus.'::text, x.t, false
      from (select max(ultimo_latido) t from comex.comex_laudus_agente) x where laboral and coalesce(x.t, '-infinity') < now() - lat;
  exception when others then return query select * from control._ilegible('lector', sqlerrm); end;

  begin return query select 'latido:escritor'::text, 'rojo'::text, 'LAUDUSLOCO'::text, 'El escritor de Laudus no da señal'::text, 'Lo aprobado no se escribe en Laudus hasta que vuelva.'::text, x.t, false
      from (select max(ultimo_latido) t from laudus.escritor_latido) x where laboral and coalesce(x.t, '-infinity') < now() - lat;
  exception when others then return query select * from control._ilegible('escritor', sqlerrm); end;

  begin return query select 'token:laudus'::text, case when x.v <= now() then 'rojo' else 'ambar' end, 'LAUDUSLOCO'::text,
      case when x.v <= now() then 'El token de Laudus está vencido' else 'El token de Laudus vence en menos de 24 horas' end,
      'Vence el ' || to_char(x.v at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.', least(x.v - interval '24 hours', now()), false
      from (select a.token_vence v from comex.comex_laudus_agente a order by a.ultimo_latido desc limit 1) x where x.v < now() + interval '24 hours';
  exception when others then return query select * from control._ilegible('token', sqlerrm); end;

  begin return query select 'banco:carga'::text, 'rojo'::text, 'PAGOS'::text, 'El banco no cargó hoy'::text,
      'Última carga buena: ' || coalesce(to_char((select max(b.inicio) from banco.cargas b where b.ok) at time zone 'America/Santiago', 'DD-MM HH24:MI'), 'ninguna') || '.',
      (ahora::date + control._ajuste('banco_hasta')::time) at time zone 'America/Santiago', false
      where ahora::time > control._ajuste('banco_hasta')::time and not exists (select 1 from banco.cargas b where b.ok and (b.inicio at time zone 'America/Santiago')::date = ahora::date);
  exception when others then return query select * from control._ilegible('carga del banco', sqlerrm); end;

  begin return query with l as (select p.* from pagos.lecturas p where p.usadas_en is not null and jsonb_array_length(coalesce(p.pedidos->'saldos', '[]')) > 0 and not p.resultado ? 'nota' order by p.id desc limit 1)
      select 'saldo:' || s.key, 'rojo'::text, 'PAGOS'::text, 'El saldo de ' || s.key || ' no cuadra con Laudus',
             'Diferencia: ' || coalesce('$' || replace(to_char((s.value->>'diferencia')::numeric, 'FM999,999,999,990'), ',', '.'), 'sin dato') || '.', l.usadas_en, false
        from l, jsonb_each(case when jsonb_typeof(l.resultado->'saldos') = 'object' and not l.resultado->'saldos' ? 'error' then l.resultado->'saldos' else '{}' end) s
       where (s.value->>'cuadra') is distinct from 'true'
      union all select 'saldo:error', 'rojo', 'PAGOS', 'No se pudo comparar el banco con Laudus', left(coalesce(l.resultado->>'error', l.resultado->'saldos'->>'error', 'La lectura no trae saldos.'), 200), l.usadas_en, false
        from l where l.resultado ? 'error' or l.resultado->'saldos' ? 'error' or not l.resultado ? 'saldos';
  exception when others then return query select * from control._ilegible('saldos', sqlerrm); end;

  begin return query select 'racha:' || r.nombre, 'rojo'::text, r.dueno, 'El reloj ' || r.nombre || ' falló ' || r.racha || ' veces seguidas', 'Sigue fallando.'::text, r.racha_desde, false
      from control._relojes() r where r.activo and r.racha >= 3
      union all select 'atraso:' || r.nombre, 'rojo', r.dueno, 'El reloj ' || r.nombre || ' no corrió cuando le tocaba', 'Le tocaba el ' || to_char(r.tocaba at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.', r.tocaba, false
      from control._relojes() r where r.atrasado
      union all select 'dueno:' || r.nombre, 'ambar', 'sin dueño', 'El reloj ' || r.nombre || ' no tiene dueño', 'Nadie responde por él si falla.', null, false
      from control._relojes() r where r.dueno = 'sin dueño';
  exception when others then return query select * from control._ilegible('relojes', sqlerrm); end;

  begin return query select 'declarado:' || d.nombre, 'rojo'::text, d.dueno, d.nombre || ' no corrió cuando le tocaba', 'Le tocaba el ' || to_char(c.t at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.', c.t, false
      from control.declarados d cross join lateral (select control._cita(d.horario, now() - make_interval(mins => d.margen_min), 'America/Santiago') t, control._huella(d.huella) h) c
     where d.huella is not null and d.horario is not null and d.declarado_en <= c.t and coalesce(c.h, '-infinity') < c.t;
  exception when others then return query select * from control._ilegible('declarados', sqlerrm); end;

  -- se recuperó sola si el mismo dueño logró escribir después lo mismo (misma marca, misma huella o mismo contenido)
  begin return query select 'escritura:' || e.id, 'rojo'::text, coalesce(nullif(control._dueno(e.solicitante), 'sin dueño'), e.solicitante), 'Laudus: la escritura ' || e.id || case e.estado when 'dudosa' then ' quedó en duda' else ' no se hizo' end,
      concat_ws(' — ', left(e.motivo, 160), left(e.error, 160)), coalesce(e.terminado_en, e.creado_en), true
      from laudus.escrituras e where e.estado in ('error', 'dudosa')
       and not exists (select 1 from laudus.escrituras x where x.id > e.id and x.solicitante = e.solicitante and x.estado = 'escrita'
                          and (x.marca = e.marca or x.huella = e.huella or (x.metodo = e.metodo and x.ruta = e.ruta and x.cuerpo = e.cuerpo)));
  exception when others then return query select * from control._ilegible('escrituras de Laudus', sqlerrm); end;

  begin return query select 'retorno:' || r.id, 'ambar'::text, control._dueno(r.funcion), 'No se pudo avisar el resultado de la escritura ' || coalesce(r.escritura::text, '(sin número)'),
      r.funcion || ': ' || left(r.error, 160), r.cuando, true from laudus.retornos_errores r;
  exception when others then return query select * from control._ilegible('retornos de Laudus', sqlerrm); end;

  begin return query select 'pegado:monday'::text, 'ambar'::text, 'DESPACHO'::text, count(*) || ' acciones hacia Monday pegadas', 'La más vieja espera hace más de ' || control._ajuste('pegado_min') || ' minutos.', min(a.creado), false
      from despacho.acciones a where a.estado = 'pendiente' and a.creado < now() - pegado having count(*) > 0;
  exception when others then return query select * from control._ilegible('acciones hacia Monday', sqlerrm); end;

  begin return query select 'pegado:correos'::text, 'ambar'::text, 'FACTURADOR'::text, count(*) || ' correos sin salir', 'El más viejo espera hace más de ' || control._ajuste('pegado_min') || ' minutos.', min(c.creado_en), false
      from facturador.correos c where c.enviado_en is null and c.creado_en < now() - pegado having count(*) > 0;
  exception when others then return query select * from control._ilegible('correos', sqlerrm); end;

  begin return query select 'duplicado:' || p.id, 'ambar'::text, 'COMEX'::text, 'Posible código duplicado: ' || p.sku || ' y ' || p.cand_sku, p.motivo, p.creado, false
      from comex.comex_pn_alerta_dup p where p.estado not in ('descartada', 'unificada') and p.creado >= control._ajuste('duplicados_desde')::timestamptz;
  exception when others then return query select * from control._ilegible('códigos duplicados', sqlerrm); end;

  -- solo aplica cuando exista la tabla nueva
  begin return query select 'nombre_viejo:cola'::text, 'ambar'::text, 'LAUDUSLOCO'::text,
      case when v.n = 1 then '1 función todavía usa' else v.n || ' funciones todavía usan' end || ' el nombre viejo de la cola de Laudus (comex.comex_' || 'laudus_cola o comex.comex_' || 'laudus_agente)',
      v.detalle, null::timestamptz, false from control._nombre_viejo() v where to_regclass('laudus.lecturas') is not null and v.n > 0;
  exception when others then return query select * from control._ilegible('nombre viejo de la cola', sqlerrm); end;
end $fn$;

create or replace function control._ilegible(p_que text, p_error text) returns table (clave text, gravedad text, dueno text, titulo text, detalle text, desde timestamptz, se_puede_ver boolean)
language sql stable set search_path to 'pg_catalog' as $fn$
  select 'ilegible:' || p_que, 'ambar', 'CONTROL', 'Control no pudo revisar: ' || p_que, left(p_error, 200), null::timestamptz, false $fn$;

-- ---------- el vigía: el único reloj de CONTROL ----------
create or replace function control._vigia() returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare c record;
begin
  delete from control.horarios_vistos h where not exists (select 1 from cron.job j where j.jobid = h.jobid);
  insert into control.horarios_vistos as h (jobid, horario, activo) select j.jobid, j.schedule, j.active from cron.job j
    on conflict (jobid) do update set horario = excluded.horario, activo = excluded.activo, visto_desde = now()
    where h.horario is distinct from excluded.horario or h.activo is distinct from excluded.activo;

  update control.ajustes set valor = coalesce((select min(d.runid) from cron.job_run_details d
      where d.runid >= control._ajuste('runid_piso')::bigint and d.start_time > now() - interval '36 days'), valor::bigint)::text where clave = 'runid_piso';

  -- la base borra las respuestas a las 6 horas: se guarda la de cada reloj que llama a una función de borde, solo si no hay dos en el mismo instante
  begin
    update control.horarios_vistos h set respuesta_http = x.http, respuesta_en = x.en from (
      select r.jobid, max(n.created) en, max(case when n.timed_out or n.status_code is null then 599 else n.status_code end) http
        from control._relojes() r join net._http_response n on n.created >= r.ultima and n.created < r.ultima + interval '2 seconds'
       where r.borde is not null group by r.jobid having count(*) = 1) x where x.jobid = h.jobid and h.respuesta_en is distinct from x.en;
  exception when others then raise warning 'control: respuestas no legibles: %', sqlerrm; end;

  create temp table if not exists _ctl_cond on commit drop as select * from control._condiciones() with no data;
  truncate pg_temp._ctl_cond;
  insert into pg_temp._ctl_cond select * from control._condiciones();
  update control.avisos a set cerrado_en = now() where a.cerrado_en is null and not exists (select 1 from pg_temp._ctl_cond x where x.clave = a.clave);
  insert into control.avisos as a (clave, gravedad, dueno, titulo, detalle, abierto_en) select x.clave, x.gravedad, x.dueno, x.titulo, x.detalle, coalesce(x.desde, now()) from pg_temp._ctl_cond x
    on conflict (clave) where cerrado_en is null do update set gravedad = excluded.gravedad, titulo = excluded.titulo, detalle = excluded.detalle
    where (a.gravedad, a.titulo, a.detalle) is distinct from (excluded.gravedad, excluded.titulo, excluded.detalle);

  insert into control.ajustes as a (clave, valor, nota) values ('vigia_ultima', now()::text, 'la escribe el vigía') on conflict (clave) do update set valor = excluded.valor;
end $fn$;

-- ---------- lo que llama la página ----------
create or replace function control.ctl_yo() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado();
begin return jsonb_build_object('email', e, 'vigia', control._ajuste('vigia_ultima')::timestamptz); end $fn$;

create or replace function control.ctl_que_corre() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.dueno = 'sin dueño' desc, q.dueno, q.tipo, q.nombre), '[]') from control._que_corre() q);
end $fn$;

create or replace function control.ctl_avisos() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
begin
  perform control._autorizado();
  return (select coalesce(jsonb_agg(jsonb_build_object('clave', c.clave, 'gravedad', c.gravedad, 'dueno', c.dueno, 'titulo', c.titulo, 'detalle', c.detalle,
      'desde', coalesce(c.desde, a.abierto_en), 'se_puede_ver', c.se_puede_ver, 'visto_en', a.visto_en) order by c.gravedad = 'rojo' desc, coalesce(c.desde, a.abierto_en) desc nulls first), '[]')
    from control._condiciones() c left join control.avisos a on a.clave = c.clave and a.cerrado_en is null);
end $fn$;

create or replace function control.ctl_visto(p_clave text) returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
declare e text := control._autorizado(); c record;
begin
  select * into c from control._condiciones() x where x.clave = p_clave and x.se_puede_ver;
  if not found then raise exception 'Ese aviso ya no está abierto o no se puede marcar'; end if;
  insert into control.avisos as a (clave, gravedad, dueno, titulo, detalle, abierto_en, visto_en, visto_por) values (c.clave, c.gravedad, c.dueno, c.titulo, c.detalle, coalesce(c.desde, now()), now(), e)
    on conflict (clave) where cerrado_en is null do update set visto_en = now(), visto_por = e;
end $fn$;

-- ---------- permisos: la página solo puede llamar a las cuatro ctl_* ----------
revoke all on all tables in schema control from public, anon, authenticated;
revoke all on all functions in schema control from public, anon, authenticated;
grant usage on schema control to authenticated;
grant execute on function control.ctl_yo(), control.ctl_que_corre(), control.ctl_avisos(), control.ctl_visto(text) to authenticated;
