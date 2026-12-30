-- CONTROL · el único reloj propio: cada 10 minutos.
select control._vigia();
select cron.schedule('control-vigia', '*/10 * * * *', 'select control._vigia()');
