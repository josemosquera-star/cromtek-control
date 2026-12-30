-- CONTROL · tablas. Solo se escribe en control.* (y en los relojes de la base, con la aprobación de la página).
create schema if not exists control;
revoke all on schema control from public, anon, authenticated;
comment on schema control is 'CONTROL: canal de alertas, solicitudes y permisos. Cómo se usa: README de cromtek-control.';

create table if not exists control.duenos (clave text primary key, dueno text not null);          -- esquema, prefijo o apodo → dueño
create table if not exists control.ajustes (clave text primary key, valor text not null, nota text);
create table if not exists control.horarios_vistos (
  jobid bigint primary key, horario text not null, activo boolean not null, visto_desde timestamptz not null default now(), respuesta_http integer, respuesta_en timestamptz);

-- alertas: origen 'canal' = la publicó un orquestador; 'control' = la vio CONTROL solo
create table if not exists control.avisos (
  id bigint generated always as identity primary key, clave text not null, gravedad text not null check (gravedad in ('rojo','ambar')),
  dueno text not null, titulo text not null, detalle text, abierto_en timestamptz not null default now(), cerrado_en timestamptz, visto_en timestamptz, visto_por text);
alter table control.avisos add column if not exists origen text not null default 'control' check (origen in ('canal','control'));
alter table control.avisos add column if not exists veces integer not null default 1;
alter table control.avisos add column if not exists ultima_en timestamptz not null default now();
alter table control.avisos add column if not exists nota_cierre text;
alter table control.avisos add column if not exists descartada_en timestamptz;      -- «No corresponde»: no se muestra ni se vuelve a abrir
alter table control.avisos add column if not exists descartada_por text;
drop index if exists control.avisos_abierto;
create unique index if not exists avisos_llave on control.avisos (origen, dueno, clave);

create table if not exists control.senales (
  dueno text not null, clave text not null, cada_min integer not null, titulo text not null, ultima_en timestamptz not null default now(), primary key (dueno, clave));

-- interruptores de las condiciones provisorias que leen tablas de otros
create table if not exists control.condiciones (condicion text primary key, dueno text not null, que_mira text not null, activa boolean not null default true, relevada_en timestamptz);

create table if not exists control.solicitudes (
  id bigint generated always as identity primary key, dueno text not null, nombre text not null, donde text not null check (donde in ('base','claude','windows')),
  que_hace text not null, horario text, comando text not null, vence date not null,
  estado text not null default 'pendiente' check (estado in ('pendiente','aprobada','rechazada','vencida','muerta','reemplazada')),
  de_origen boolean not null default false, pedida_en timestamptz not null default now(), decidida_en timestamptz, decidida_por text, nota text,
  hecha_en timestamptz, apagada_en timestamptz);
create unique index if not exists solicitudes_vigente on control.solicitudes (donde, nombre) where estado in ('aprobada','vencida');
create unique index if not exists solicitudes_pendiente on control.solicitudes (donde, nombre) where estado = 'pendiente';

create table if not exists control.personas (email text primary key check (email = lower(email)), nombre text not null, programa boolean not null default false);
create table if not exists control.permisos_lista (permiso text primary key check (permiso ~ '^[a-z]+:[a-z_]+$'), dueno text not null, titulo text not null, fijo boolean not null default false);
create table if not exists control.permisos (
  email text not null references control.personas, permiso text not null references control.permisos_lista, desde timestamptz not null default now(), por text, primary key (email, permiso));

do $do$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'control' loop execute format('alter table control.%I enable row level security', t); end loop;
end $do$;
