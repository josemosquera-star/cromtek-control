-- CONTROL · datos de partida. Quién entra (control.usuarios) NO va aquí: el repositorio es público.
insert into control.duenos (clave, dueno) values
  ('banco','PAGOS'), ('pagos','PAGOS'), ('cobros','COBROS'), ('comex','COMEX'), ('despacho','DESPACHO'), ('fac','FACTURADOR'), ('facturador','FACTURADOR'),
  ('laudus','LAUDUSLOCO'), ('wms','WMS'), ('servicio','SERVICIO'), ('comisiones','COMISIONES'), ('control','CONTROL'),
  ('comexloco','COMEX'), ('laudusloco','LAUDUSLOCO')
on conflict (clave) do update set dueno = excluded.dueno;

insert into control.ajustes (clave, valor, nota) values
  ('trabajo_desde','05:30','hora de Chile, lunes a viernes'), ('trabajo_hasta','19:00','hora de Chile, lunes a viernes'),
  ('latido_min','10','minutos sin latido antes de avisar'), ('banco_hasta','06:45','a esta hora el banco ya debe haber cargado'),
  ('pegado_min','30','minutos antes de avisar que algo está pegado'), ('atraso_min','15','minutos de gracia para un reloj'),
  ('duplicados_desde','2026-12-30 00:00:00-03','códigos duplicados: solo los creados desde aquí'), ('runid_piso','0','lo mueve el vigía')
on conflict (clave) do nothing;

insert into control.declarados (nombre, dueno, donde, para_que, gatillo, horario, huella, vence) values
  ('Lector de Laudus','LAUDUSLOCO','Windows','Lee Laudus para todos','siempre encendido',null,'lector','2027-03-30'),
  ('Escritor de Laudus','LAUDUSLOCO','Windows','Escribe en Laudus lo aprobado','siempre encendido',null,'escritor','2027-03-30'),
  ('LAUDUS login','LAUDUSLOCO','Windows','Renueva la entrada a Laudus','por hora y al iniciar sesión','40 6,18 * * *',null,'2027-03-30'),
  ('LAUDUS foto stock','LAUDUSLOCO','Windows','Saca la foto del stock de Laudus','por hora','45 3 * * *',null,'2027-03-30'),
  ('COMEX · barrido diario de correo','COMEX','Claude','Carga las DIN y las medidas que llegan por correo','por hora','30 2 * * *','barrido','2027-03-30'),
  ('PAGOS · lector de correo','PAGOS','Claude','Deposita legajos, provisiones y rendiciones','por hora','48 7,15,18 * * 1-5',null,'2027-03-30'),
  ('PAGOS · revisar la carga del banco','PAGOS','Claude','Revisa la carga y los saldos del banco','por hora','12 7 * * *',null,'2027-03-30'),
  ('usuarios','DESPACHO','Función de borde','Administra los usuarios de las apps','cuando una app la llama',null,null,'2027-03-30')
on conflict (nombre) do nothing;
