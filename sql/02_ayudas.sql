-- CONTROL · ayudas internas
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

create or replace function control._activa(p text) returns boolean language sql stable set search_path to 'pg_catalog' as $fn$
  select coalesce((select activa from control.condiciones where condicion = p), false) $fn$;

create or replace function control._autorizado() returns text language plpgsql stable security definer set search_path to 'pg_catalog' as $fn$
declare e text := lower(coalesce(auth.jwt()->>'email', ''));
begin
  if not control.puede(e, 'control:entrar') then raise exception 'Tu usuario no está autorizado en Control'; end if;
  return e;
end $fn$;
