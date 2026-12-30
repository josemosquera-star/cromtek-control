-- CONTROL · censo de las tareas programadas de Claude. Solo la última foto: una fila que se reemplaza.
create table if not exists control.censo (unica boolean primary key default true check (unica), recibido_en timestamptz not null default now(), tareas jsonb not null);
alter table control.censo enable row level security;
alter table control.avisos add column if not exists casos text[];      -- qué tareas traía la alerta del censo cuando se marcó «No corresponde»

-- el paréntesis final del nombre de una tarea es un comentario: no cuenta para compararla con su solicitud
create or replace function control._sin_parentesis(p text) returns text language sql immutable set search_path to 'pg_catalog' as $fn$
  select lower(btrim(regexp_replace(p, '\s*\([^()]*\)\s*$', ''))) $fn$;

create or replace function control.censo_recibir(p_tareas jsonb) returns text language plpgsql set search_path to 'pg_catalog' as $fn$
declare t jsonb; r jsonb := '[]'; e text; h text; z text; casos text;
begin
  if p_tareas is null or jsonb_typeof(p_tareas) <> 'array' or jsonb_array_length(p_tareas) = 0 then raise exception 'El censo es una lista con al menos una tarea. Si no se pudo listar, no se deposita nada'; end if;
  for t in select * from jsonb_array_elements(p_tareas) loop
    if btrim(coalesce(t->>'nombre', '')) = '' or jsonb_typeof(t->'encendida') is distinct from 'boolean' then raise exception 'Cada tarea lleva nombre y encendida (true o false): %', left(t::text, 200); end if;
    e := upper(coalesce(t->>'resultado', '')); h := btrim(coalesce(t->>'horario', ''));
    z := case when h !~ '^(CRON_)?TZ=' then 'UTC' when h ~ '^(CRON_)?TZ=America/Santiago\s' then 'Chile' end;
    r := r || jsonb_build_object('nombre', left(btrim(t->>'nombre'), 200), 'horario', nullif(left(case when z = 'Chile' then regexp_replace(h, '^\S+\s+', '') else h end, 100), ''), 'zona', z, 'encendida', t->'encendida',
      'ultima', nullif(t->>'ultima', '')::timestamptz,
      'resultado', case when e = '' then null when e ~ 'SUCCE|^OK$' then 'ok' when e ~ 'FAIL|ERROR|TIMEOUT|TIMED' then 'error' else 'otro' end);
  end loop;
  insert into control.censo (unica, recibido_en, tareas) values (true, now(), r) on conflict (unica) do update set recibido_en = now(), tareas = excluded.tareas;
  perform control.senal('CONTROL', 'CONTROL · censo de tareas de Claude', 1560, 'El censo diario de tareas de Claude');
  return jsonb_array_length(r) || ' tareas recibidas';
end $fn$;

create or replace function control._censo() returns table (nombre text, base text, horario text, zona text, encendida boolean, ultima_en timestamptz, resultado text, recibido_en timestamptz, repetida boolean, solicitud bigint)
language sql stable set search_path to 'pg_catalog' as $fn$
  select x.nombre, x.base, x.horario, x.zona, x.encendida, x.ultima, x.resultado, x.recibido_en, x.encendida and x.v > 1,
         (select s.id from control.solicitudes s where s.donde = 'claude' and s.estado = 'aprobada' and control._sin_parentesis(s.nombre) = x.base limit 1)
    from (select t->>'nombre' nombre, control._sin_parentesis(t->>'nombre') base, t->>'horario' horario, t->>'zona' zona, (t->>'encendida')::boolean encendida, (t->>'ultima')::timestamptz ultima, t->>'resultado' resultado, c.recibido_en,
                 row_number() over (partition by control._sin_parentesis(t->>'nombre'), (t->>'encendida')::boolean order by n) v
            from control.censo c, jsonb_array_elements(c.tareas) with ordinality j(t, n)) x $fn$;

-- los tres casos, ya sin lo que se marcó «No corresponde». Si la lista cambia, cambia la clave: una tarea nueva vuelve a avisar aunque las otras estén descartadas
create or replace function control._censo_casos() returns table (clave text, gravedad text, titulo text, detalle text, desde timestamptz, nombres text[])
language sql stable set search_path to 'pg_catalog' as $fn$
  with t as materialized (select * from control._censo()), foto as (select c.recibido_en from control.censo c),
  c as (
    select 'sin_solicitud' caso, t.nombre || case when t.repetida and t.solicitud is not null then ' [repetida]' else '' end nombre from t where t.encendida and (t.solicitud is null or t.repetida)
    union select 'no_existe', s.nombre from control.solicitudes s, foto where s.donde = 'claude' and s.estado = 'aprobada' and s.hecha_en <= foto.recibido_en
      and not exists (select 1 from t where t.encendida and t.base = control._sin_parentesis(s.nombre))
    union select 'error', t.nombre from t where t.encendida and t.resultado = 'error'),
  v as (select c.caso, array_agg(c.nombre order by c.nombre) nombres, count(*) n from c
         where not exists (select 1 from control.avisos a where a.origen = 'control' and a.dueno = 'CONTROL' and a.descartada_en is not null and a.clave like 'censo:' || c.caso || ':%' and c.nombre = any (a.casos)) group by 1)
  select 'censo:' || v.caso || ':' || left(md5(array_to_string(v.nombres, '|')), 8), case v.caso when 'sin_solicitud' then 'rojo' else 'ambar' end,
         case v.caso when 'sin_solicitud' then v.n || case when v.n = 1 then ' tarea de Claude corre' else ' tareas de Claude corren' end || ' sin solicitud aprobada'
                     when 'no_existe' then v.n || case when v.n = 1 then ' tarea aprobada de Claude ya no existe o está apagada' else ' tareas aprobadas de Claude ya no existen o están apagadas' end
                     else v.n || case when v.n = 1 then ' tarea de Claude terminó' else ' tareas de Claude terminaron' end || ' con error la última vez' end,
         array_to_string(v.nombres, ' · '), foto.recibido_en, v.nombres from v, foto $fn$;

revoke all on table control.censo from public, anon, authenticated, service_role;
revoke all on function control._sin_parentesis(text), control.censo_recibir(jsonb), control._censo(), control._censo_casos() from public, anon, authenticated, service_role;
