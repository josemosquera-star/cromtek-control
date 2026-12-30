-- CONTROL · agrega «control» a los esquemas que la API expone, sin quitar ninguno. Ajuste compartido con las otras apps.
do $$
declare antes text;
begin
  select substr(c, length('pgrst.db_schemas=') + 1) into antes from pg_roles, unnest(rolconfig) c where rolname = 'authenticator' and c like 'pgrst.db_schemas=%';
  if antes is null then raise exception 'No pude leer la lista: no se toca nada'; end if;
  if 'control' = any (regexp_split_to_array(antes, '\s*,\s*')) then return; end if;
  execute format('alter role authenticator set pgrst.db_schemas = %L', antes || ', control');
  notify pgrst, 'reload config';
  notify pgrst, 'reload schema';
end $$;

-- El único reloj propio de CONTROL, cada 10 minutos.
select cron.schedule('control-vigia', '*/10 * * * *', 'select control._vigia()');
