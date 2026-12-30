-- CONTROL · datos de partida. Personas y permisos NO van aquí: el repositorio es público.
insert into control.duenos (clave, dueno) values
  ('banco','PAGOS'), ('pagos','PAGOS'), ('cobros','COBROS'), ('comex','COMEX'), ('despacho','DESPACHO'), ('fac','FACTURADOR'), ('facturador','FACTURADOR'),
  ('laudus','LAUDUSLOCO'), ('wms','WMS'), ('servicio','SERVICIO'), ('comisiones','COMISIONES'), ('control','CONTROL'), ('comexloco','COMEX'), ('laudusloco','LAUDUSLOCO')
on conflict (clave) do update set dueno = excluded.dueno;

insert into control.ajustes (clave, valor, nota) values
  ('trabajo_desde','05:30','hora de Chile, lunes a viernes'), ('trabajo_hasta','19:00','hora de Chile, lunes a viernes'),
  ('latido_min','10','minutos sin latido antes de avisar'), ('banco_hasta','06:45','a esta hora el banco ya debe haber cargado'),
  ('pegado_min','30','minutos antes de avisar que algo está pegado'), ('atraso_min','15','minutos de gracia para un reloj'),
  ('duplicados_desde','2026-12-30 00:00:00-03','códigos duplicados: solo los creados desde aquí'), ('runid_piso','0','lo mueve el vigía')
on conflict (clave) do nothing;

insert into control.condiciones (condicion, dueno, que_mira) values
  ('laudus_lector','LAUDUSLOCO','latido del lector de Laudus'), ('laudus_escritor','LAUDUSLOCO','latido del escritor de Laudus'), ('laudus_token','LAUDUSLOCO','vencimiento del token'),
  ('laudus_escrituras','LAUDUSLOCO','escrituras en error o dudosas'), ('laudus_retornos','LAUDUSLOCO','avisos de resultado que fallaron'), ('nombre_viejo','LAUDUSLOCO','funciones con el nombre viejo de la cola'),
  ('banco_carga','PAGOS','el banco cargó hoy'), ('banco_saldos','PAGOS','el saldo cuadra con Laudus'), ('monday_pegado','DESPACHO','acciones hacia Monday sin salir'),
  ('correos_pegados','FACTURADOR','correos sin salir'), ('comex_duplicados','COMEX','códigos duplicados nuevos'), ('comex_barrido','COMEX','el barrido diario de correo corrió')
on conflict (condicion) do nothing;

insert into control.permisos_lista (permiso, dueno, titulo, fijo) values
  ('wms:admin','WMS','Administrador',false), ('wms:bodega','WMS','Bodega',false), ('despacho:admin','DESPACHO','Administrador',false), ('despacho:bodega','DESPACHO','Bodega',false),
  ('pagos:aprobador','PAGOS','Aprobador',false), ('pagos:reglas','PAGOS','Edita reglas',false), ('cobros:admin','COBROS','Administrador',false), ('cobros:cobranza','COBROS','Cobranza',false),
  ('cobros:desbloquea','COBROS','Desbloquea',false), ('cobros:reglas','COBROS','Edita reglas',false), ('laudus:aprobar','LAUDUSLOCO','Aprueba escrituras',false), ('laudus:agente','LAUDUSLOCO','Programa del PC',true),
  ('banco:leer','PAGOS','Lee el banco',false), ('control:entrar','CONTROL','Entra',true)
on conflict (permiso) do nothing;
