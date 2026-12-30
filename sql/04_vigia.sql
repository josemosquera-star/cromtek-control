-- CONTROL · lo que CONTROL mira solo, y el vigía
-- última señal de una actividad de afuera: su control.senal con el mismo nombre o, mientras su condición provisoria siga encendida, la huella que deja en la base
create or replace function control._huella(p text) returns timestamptz language plpgsql stable set search_path to 'pg_catalog' as $fn$
begin
  if p = 'Lector de Laudus' and control._activa('laudus_lector') then return (select max(ultimo_latido) from laudus.lector_latido); end if;
  if p = 'Escritor de Laudus' and control._activa('laudus_escritor') then return (select max(ultimo_latido) from laudus.escritor_latido); end if;
  if p = 'COMEX · barrido diario de correo' and control._activa('comex_barrido') then return (select max(procesado_en) from comex.comex_correo_barrido where thread_id like 'resumen:%'); end if;
  return null;
exception when others then return null;
end $fn$;

create or replace function control._relojes() returns table (jobid bigint, nombre text, horario text, activo boolean, comando text, dueno text, borde text,
    ultima timestamptz, estado text, fallas7 bigint, racha bigint, racha_desde timestamptz, http integer, tocaba timestamptz, atrasado boolean)
language sql stable set search_path to 'pg_catalog' as $fn$
  with r as materialized (select d.jobid, d.runid, d.status, d.start_time from cron.job_run_details d where d.runid >= coalesce(control._ajuste('runid_piso')::bigint, 0)),
  a as (select r.jobid, max(r.runid) ult, max(r.runid) filter (where r.status = 'succeeded') ok,
               count(*) filter (where r.status = 'failed' and r.start_time > now() - interval '7 days') f7 from r group by 1),
  s as (select r.jobid, count(*) n, min(r.start_time) desde from r join a on a.jobid = r.jobid where r.status = 'failed' and r.runid > coalesce(a.ok, 0) group by 1)
  select j.jobid, coalesce(j.jobname, 'reloj ' || j.jobid), j.schedule, j.active, j.command, coalesce((select q.dueno from control.solicitudes q where q.donde = 'base' and q.estado = 'aprobada' and q.nombre = j.jobname), control._dueno(coalesce(j.jobname, ''), j.command)),
         (regexp_match(j.command, 'functions/v1/([A-Za-z0-9_-]+)'))[1], u.start_time, u.status, coalesce(a.f7, 0), coalesce(s.n, 0), s.desde,
         case when h.respuesta_en >= u.start_time then h.respuesta_http end, c.tocaba,
         coalesce(j.active and h.activo and h.horario = j.schedule and h.visto_desde <= c.tocaba and coalesce(u.start_time, '-infinity') < c.tocaba - interval '1 minute', false)
    from cron.job j left join a on a.jobid = j.jobid left join r u on u.runid = a.ult left join s on s.jobid = j.jobid
    left join control.horarios_vistos h on h.jobid = j.jobid
    left join lateral (select control._cita(j.schedule, now() - make_interval(mins => control._ajuste('atraso_min')::integer), current_setting('cron.timezone')) tocaba) c on true $fn$;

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
      r.fallas7, q.que_hace, q.vence from control._relojes() r left join control.solicitudes q on q.donde = 'base' and q.estado = 'aprobada' and q.nombre = r.nombre;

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

  return query select 'borde'::text, 'CONTROL'::text, 'usuarios'::text, 'Función de borde · la llama la pestaña Usuarios'::text, null::text, null::text, null::timestamptz,
      'sin registro'::text, 'gris'::text, null::bigint, 'Crea cuentas y pone claves'::text, null::date;

  return query with q as (
      select s.dueno d, s.nombre n, s.donde w, s.horario h, s.que_hace p, s.vence v, greatest(n.ultima_en, z.ultima_en, k.t) u,
             case when s.estado = 'vencida' then 'vencida' when s.hecha_en is null and not s.de_origen then 'aprobada, falta crearla'
                  when s.donde = 'claude' and f.recibido_en >= s.hecha_en and z.base is null then 'no existe en la cuenta' when z.encendida = false then 'apagada'
                  when n.ultima_en < now() - make_interval(mins => n.cada_min) then 'sin señal' when z.resultado = 'error' then 'falló'
                  when z.base is not null and z.ultima_en is null and n.clave is null then 'todavía no le toca' when n.clave is not null or z.base is not null then 'ok'
                  when k.t is null then 'no se puede saber' when s.horario is null then case when k.t > now() - interval '10 minutes' then 'encendido' else 'sin latido' end
                  when k.t < control._cita(s.horario, now() - interval '2 hours', 'America/Santiago') then 'no corrió cuando le tocaba' else 'ok' end r
        from control.solicitudes s left join control.senales n on n.dueno = s.dueno and n.clave = s.nombre cross join lateral (select control._huella(s.nombre) t) k left join control.censo f on true
        left join lateral (select t.* from control._censo() t where s.donde = 'claude' and t.base = control._sin_parentesis(s.nombre) order by t.encendida desc, t.ultima_en desc nulls last limit 1) z on true
       where s.donde <> 'base' and s.estado in ('aprobada', 'vencida'))
    select 'declarado'::text, q.d, q.n, case q.w when 'claude' then 'Claude' else 'Windows' end || case when q.h is null then '' else ' · por hora' end, q.h, 'Chile'::text, q.u, q.r,
           case when q.r in ('ok', 'encendido') then 'verde' when q.r in ('no se puede saber', 'todavía no le toca', 'aprobada, falta crearla') then 'gris' when q.r in ('sin latido', 'apagada', 'no existe en la cuenta') then 'ambar' else 'rojo' end,
           null::bigint, q.p, q.v from q;

  -- lo que el censo vio y nadie pidió: se muestra igual
  return query select 'declarado'::text, control._dueno(regexp_replace(t.nombre, '[^[:alnum:]].*$', '')), t.nombre, 'Claude'::text, t.horario, coalesce(t.zona, 'otra'), t.ultima_en,
      case when not t.encendida then 'apagada' when d.si then 'no corresponde' when t.solicitud is not null then 'repetida' else 'sin solicitud' end, case when not t.encendida or d.si then 'gris' else 'rojo' end,
      null::bigint, null::text, null::date
    from control._censo() t cross join lateral (select exists (select 1 from control.avisos a where a.descartada_en is not null and a.clave like 'censo:sin_solicitud:%' and (t.nombre = any (a.casos) or t.nombre || ' [repetida]' = any (a.casos))) si) d
   where t.repetida or (t.solicitud is null);
end $fn$;

-- funciones que todavía usan el nombre viejo de la cola de Laudus. No cuenta los comentarios ni a CONTROL: lo suyo se apaga con control.relevar
create or replace function control._nombre_viejo() returns table (n bigint, detalle text) language sql stable set search_path to 'pg_catalog' as $fn$
  with f as (select control._dueno(s.nspname) dueno, s.nspname || '.' || p.proname nombre from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where p.prokind in ('f', 'p') and s.nspname not in ('pg_catalog', 'information_schema', 'control')
                and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ ('\mcomex_' || 'laudus_(cola|agente)\M')),
  g as (select f.dueno, count(*) c, string_agg(f.nombre, ', ' order by f.nombre) lista from f group by 1)
  select coalesce(sum(g.c), 0)::bigint, string_agg(g.dueno || ' (' || g.c || '): ' || g.lista, ' · ' order by g.dueno) from g $fn$;

create or replace function control._ilegible(p_que text, p_error text) returns table (clave text, gravedad text, dueno text, titulo text, detalle text, desde timestamptz, se_puede_ver boolean)
language sql stable set search_path to 'pg_catalog' as $fn$
  select 'ilegible:' || p_que, 'ambar', 'CONTROL', 'Control no pudo revisar: ' || p_que, left(p_error, 200) || ' · Si su dueño ya publica esta alerta, que la apague con control.relevar.', null::timestamptz, false $fn$;

-- Si un esquema ajeno cambia y un bloque no se puede leer, sale un aviso en vez de caerse la página.
create or replace function control._condiciones() returns table (clave text, gravedad text, dueno text, titulo text, detalle text, desde timestamptz, se_puede_ver boolean)
language plpgsql stable set search_path to 'pg_catalog' as $fn$
declare ahora timestamp := now() at time zone 'America/Santiago'; laboral boolean; lat interval := make_interval(mins => control._ajuste('latido_min')::integer);
        pegado interval := make_interval(mins => control._ajuste('pegado_min')::integer);
begin
  laboral := extract(isodow from ahora) <= 5 and ahora::time between control._ajuste('trabajo_desde')::time and control._ajuste('trabajo_hasta')::time;

  -- ---------- lo propio de CONTROL ----------
  return query select 'senal:' || n.clave, 'rojo'::text, n.dueno, n.titulo || ': no da señal', 'Tenía que avisar cada ' || n.cada_min || ' minutos. Última señal: ' || to_char(n.ultima_en at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.',
      n.ultima_en + make_interval(mins => n.cada_min), false from control.senales n where n.ultima_en < now() - make_interval(mins => n.cada_min);

  begin return query with r as materialized (select * from control._relojes()), q as materialized (select * from control.solicitudes s where s.donde = 'base' and s.estado = 'aprobada')
      select 'racha:' || r.nombre, 'rojo'::text, r.dueno, 'El reloj ' || r.nombre || ' falló ' || r.racha || ' veces seguidas', 'Sigue fallando.'::text, r.racha_desde, false from r where r.activo and r.racha >= 3
      union all select 'atraso:' || r.nombre, 'rojo', r.dueno, 'El reloj ' || r.nombre || ' no corrió cuando le tocaba', 'Le tocaba el ' || to_char(r.tocaba at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.', r.tocaba, false from r where r.atrasado
      union all select 'sin_permiso:' || r.nombre, 'rojo', r.dueno, 'El reloj ' || r.nombre || ' corre sin tu aprobación', 'Nadie lo pidió por Solicitudes. Que su dueño lo pida con control.solicitar: si lo rechazas, CONTROL lo quita.', null, false
        from r where not exists (select 1 from q where q.nombre = r.nombre)
      union all select 'cambiado:' || r.nombre, 'rojo', r.dueno, 'El reloj ' || r.nombre || ' no es el que aprobaste', 'Alguien le cambió ' || concat_ws(' y ', case when q.horario <> r.horario then 'el horario' end, case when q.comando <> r.comando then 'lo que hace' end, case when not r.activo then 'el encendido' end) || ' por fuera.', null, false
        from r join q on q.nombre = r.nombre where q.horario <> r.horario or q.comando <> r.comando or not r.activo
      union all select 'falta:' || q.nombre, 'rojo', q.dueno, 'El reloj ' || q.nombre || ' desapareció', 'Está aprobado, pero alguien lo quitó por fuera. Si ya no sirve, mátalo en Solicitudes.', null, false from q where not exists (select 1 from r where r.nombre = q.nombre);
  exception when others then return query select * from control._ilegible('relojes', sqlerrm); end;

  begin return query select c.clave, c.gravedad, 'CONTROL'::text, c.titulo, c.detalle, c.desde, true from control._censo_casos() c;
  exception when others then return query select * from control._ilegible('censo de Claude', sqlerrm); end;

  return query select 'vence:' || s.vence, 'ambar'::text, 'CONTROL'::text, count(*) || case when count(*) = 1 then ' actividad vence' else ' actividades vencen' end || ' el ' || to_char(s.vence, 'DD-MM-YYYY'),
      'Renueva o mata cada una en Solicitudes. Nada se apaga solo.'::text, null::timestamptz, false
      from control.solicitudes s where s.estado = 'aprobada' and s.vence between control._hoy() and control._hoy() + 14 group by s.vence;
  return query select 'vencio:' || s.id || ':' || s.vence, 'rojo'::text, s.dueno, s.nombre || ' venció: renovar o matar', 'Venció el ' || to_char(s.vence, 'DD-MM-YYYY') || '. Sigue corriendo hasta que decidas en Solicitudes.',
      (s.vence + 1)::timestamp at time zone 'America/Santiago', false from control.solicitudes s where s.estado = 'aprobada' and s.vence < control._hoy();

  -- ---------- provisorias: cada dueño apaga la suya con control.relevar ----------
  if control._activa('laudus_lector') then
  begin return query select 'latido:lector'::text, 'rojo'::text, 'LAUDUSLOCO'::text, 'El lector de Laudus no da señal'::text, 'Mientras siga así, nadie recibe datos nuevos de Laudus.'::text, x.t, false
      from (select max(ultimo_latido) t from laudus.lector_latido) x where laboral and coalesce(x.t, '-infinity') < now() - lat;
  exception when others then return query select * from control._ilegible('lector', sqlerrm); end;
  end if;
  if control._activa('laudus_escritor') then
  begin return query select 'latido:escritor'::text, 'rojo'::text, 'LAUDUSLOCO'::text, 'El escritor de Laudus no da señal'::text, 'Lo aprobado no se escribe en Laudus hasta que vuelva.'::text, x.t, false
      from (select max(ultimo_latido) t from laudus.escritor_latido) x where laboral and coalesce(x.t, '-infinity') < now() - lat;
  exception when others then return query select * from control._ilegible('escritor', sqlerrm); end;
  end if;
  if control._activa('laudus_token') then
  begin return query select 'token:laudus'::text, case when x.v <= now() then 'rojo' else 'ambar' end, 'LAUDUSLOCO'::text,
      case when x.v <= now() then 'El token de Laudus está vencido' else 'El token de Laudus vence en menos de 24 horas' end,
      'Vence el ' || to_char(x.v at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.', least(x.v - interval '24 hours', now()), false
      from (select a.token_vence v from laudus.lector_latido a order by a.ultimo_latido desc limit 1) x where x.v < now() + interval '24 hours';
  exception when others then return query select * from control._ilegible('token', sqlerrm); end;
  end if;
  if control._activa('banco_carga') then
  begin return query select 'banco:carga'::text, 'rojo'::text, 'PAGOS'::text, 'El banco no cargó hoy'::text,
      'Última carga buena: ' || coalesce(to_char((select max(b.inicio) from banco.cargas b where b.ok) at time zone 'America/Santiago', 'DD-MM HH24:MI'), 'ninguna') || '.',
      (ahora::date + control._ajuste('banco_hasta')::time) at time zone 'America/Santiago', false
      where ahora::time > control._ajuste('banco_hasta')::time and not exists (select 1 from banco.cargas b where b.ok and (b.inicio at time zone 'America/Santiago')::date = ahora::date);
  exception when others then return query select * from control._ilegible('carga del banco', sqlerrm); end;
  end if;
  if control._activa('banco_saldos') then
  begin return query with l as (select p.* from pagos.lecturas p where p.usadas_en is not null and jsonb_array_length(coalesce(p.pedidos->'saldos', '[]')) > 0 and not p.resultado ? 'nota' order by p.id desc limit 1)
      select 'saldo:' || s.key, 'rojo'::text, 'PAGOS'::text, 'El saldo de ' || s.key || ' no cuadra con Laudus',
             'Diferencia: ' || coalesce('$' || replace(to_char((s.value->>'diferencia')::numeric, 'FM999,999,999,990'), ',', '.'), 'sin dato') || '.', l.usadas_en, false
        from l, jsonb_each(case when jsonb_typeof(l.resultado->'saldos') = 'object' and not l.resultado->'saldos' ? 'error' then l.resultado->'saldos' else '{}' end) s
       where (s.value->>'cuadra') is distinct from 'true'
      union all select 'saldo:error', 'rojo', 'PAGOS', 'No se pudo comparar el banco con Laudus', left(coalesce(l.resultado->>'error', l.resultado->'saldos'->>'error', 'La lectura no trae saldos.'), 200), l.usadas_en, false
        from l where l.resultado ? 'error' or l.resultado->'saldos' ? 'error' or not l.resultado ? 'saldos';
  exception when others then return query select * from control._ilegible('saldos', sqlerrm); end;
  end if;
  if control._activa('laudus_escrituras') then
  begin return query select 'escritura:' || e.id, 'rojo'::text, coalesce(nullif(control._dueno(e.solicitante), 'sin dueño'), e.solicitante), 'Laudus: la escritura ' || e.id || case e.estado when 'dudosa' then ' quedó en duda' else ' no se hizo' end,
      concat_ws(' — ', left(e.motivo, 160), left(e.error, 160)), coalesce(e.terminado_en, e.creado_en), true
      from laudus.escrituras e where e.estado in ('error', 'dudosa')
       and not exists (select 1 from laudus.escrituras x where x.id > e.id and x.solicitante = e.solicitante and x.estado = 'escrita'
                          and (x.marca = e.marca or x.huella = e.huella or (x.metodo = e.metodo and x.ruta = e.ruta and x.cuerpo = e.cuerpo)));
  exception when others then return query select * from control._ilegible('escrituras de Laudus', sqlerrm); end;
  end if;
  if control._activa('laudus_retornos') then
  begin return query select 'retorno:' || r.id, 'ambar'::text, control._dueno(r.funcion), 'No se pudo avisar el resultado de la escritura ' || coalesce(r.escritura::text, '(sin número)'),
      r.funcion || ': ' || left(r.error, 160), r.cuando, true from laudus.retornos_errores r;
  exception when others then return query select * from control._ilegible('retornos de Laudus', sqlerrm); end;
  end if;
  if control._activa('monday_pegado') then
  begin return query select 'pegado:monday'::text, 'ambar'::text, 'DESPACHO'::text, count(*) || ' acciones hacia Monday pegadas', 'La más vieja espera hace más de ' || control._ajuste('pegado_min') || ' minutos.', min(a.creado), false
      from despacho.acciones a where a.estado = 'pendiente' and a.creado < now() - pegado having count(*) > 0;
  exception when others then return query select * from control._ilegible('acciones hacia Monday', sqlerrm); end;
  end if;
  if control._activa('correos_pegados') then
  begin return query select 'pegado:correos'::text, 'ambar'::text, 'FACTURADOR'::text, count(*) || ' correos sin salir', 'El más viejo espera hace más de ' || control._ajuste('pegado_min') || ' minutos.', min(c.creado_en), false
      from facturador.correos c where c.enviado_en is null and c.creado_en < now() - pegado having count(*) > 0;
  exception when others then return query select * from control._ilegible('correos', sqlerrm); end;
  end if;
  if control._activa('comex_duplicados') then
  begin return query select 'duplicado:' || p.id, 'ambar'::text, 'COMEX'::text, 'Posible código duplicado: ' || p.sku || ' y ' || p.cand_sku, p.motivo, p.creado, false
      from comex.comex_pn_alerta_dup p where p.estado not in ('descartada', 'unificada') and p.creado >= control._ajuste('duplicados_desde')::timestamptz;
  exception when others then return query select * from control._ilegible('códigos duplicados', sqlerrm); end;
  end if;
  if control._activa('nombre_viejo') then
  begin return query select 'nombre_viejo:cola'::text, 'ambar'::text, 'LAUDUSLOCO'::text,
      case when v.n = 1 then '1 función todavía usa' else v.n || ' funciones todavía usan' end || ' el nombre viejo de la cola de Laudus (comex.comex_' || 'laudus_cola o comex.comex_' || 'laudus_agente)',
      v.detalle, null::timestamptz, false from control._nombre_viejo() v where to_regclass('laudus.lecturas') is not null and v.n > 0;
  exception when others then return query select * from control._ilegible('nombre viejo de la cola', sqlerrm); end;
  end if;

  if control._activa('comex_barrido') then
  begin return query select 'barrido:comex'::text, 'rojo'::text, 'COMEX'::text, 'El barrido diario de correo no corrió'::text, 'Le tocaba el ' || to_char(c.t at time zone 'America/Santiago', 'DD-MM HH24:MI') || '.', c.t, false
      from (select control._cita('30 2 * * *', now() - interval '2 hours', 'America/Santiago') t, (select max(b.procesado_en) from comex.comex_correo_barrido b where b.thread_id like 'resumen:%') h) c where coalesce(c.h, '-infinity') < c.t;
  exception when others then return query select * from control._ilegible('barrido de correo', sqlerrm); end;
  end if;
end $fn$;

create or replace function control._vigia() returns void language plpgsql security definer set search_path to 'pg_catalog' as $fn$
begin
  -- el vigía nunca quita relojes: eso solo se decide en la página (rechazar o matar)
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
  update control.avisos a set cerrado_en = now() where a.origen = 'control' and a.cerrado_en is null and not exists (select 1 from pg_temp._ctl_cond x where x.clave = a.clave and x.dueno = a.dueno);
  insert into control.avisos as a (origen, dueno, clave, gravedad, titulo, detalle, abierto_en) select 'control', x.dueno, x.clave, x.gravedad, x.titulo, x.detalle, coalesce(x.desde, now()) from pg_temp._ctl_cond x
    on conflict (origen, dueno, clave) do update set gravedad = excluded.gravedad, titulo = excluded.titulo, detalle = excluded.detalle, ultima_en = now(),
      abierto_en = case when a.cerrado_en is null then a.abierto_en else excluded.abierto_en end, visto_en = case when a.cerrado_en is null then a.visto_en end, cerrado_en = null;

  insert into control.ajustes as a (clave, valor, nota) values ('vigia_ultima', now()::text, 'la escribe el vigía') on conflict (clave) do update set valor = excluded.valor;
end $fn$;
