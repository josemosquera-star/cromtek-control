-- CONTROL · el LEEME, dentro de la base. Mismo texto que README.md.
create or replace function control.instructivo() returns text language sql immutable set search_path to 'pg_catalog' as $fn$ select $md$# CONTROL · LEEME

CONTROL es un canal: los orquestadores publican alertas y piden actividades; la gerencia decide en la [página](https://josemosquera-star.github.io/cromtek-control/). CONTROL no decide qué es una alerta. Esto es lo único que hay que leer, y está en la base: `select control.instructivo();`

Las puertas se llaman **desde la base** (Supabase `cromtek-operaciones`, por MCP o dentro de tus funciones). No funcionan desde una página ni con la llave pública. `p_dueno` es siempre el tuyo: `PAGOS`, `COBROS`, `COMEX`, `DESPACHO`, `FACTURADOR`, `LAUDUSLOCO`, `WMS`, `SERVICIO`, `COMISIONES`.

## Alertas

```sql
-- Publicar. Misma pareja dueño + clave = misma alerta: se actualiza y cuenta las veces; si estaba cerrada, se reabre.
select control.avisar('PAGOS', 'saldo-bci', 'rojo', 'El saldo de BCI no cuadra', 'Diferencia: $12.000');
-- Cerrar la tuya cuando se arregla. Nadie más lo hace por ti.
select control.resolver('PAGOS', 'saldo-bci', 'Cuadró con la lectura de las 18:20');
-- «Estoy vivo». Si no vuelve en 30 minutos se abre una alerta roja sola, y se cierra cuando vuelve.
select control.senal('LAUDUSLOCO', 'lector', 30, 'Lector de Laudus');
-- Lo que la gerencia marcó «No corresponde»: deja de generarlo.
select clave, titulo from control.descartadas_de('PAGOS');
```

- Gravedad: `rojo` o `ambar`. Título corto y en palabras simples: qué pasó.
- `avisar` devuelve `abierta`, `actualizada: N veces`, `reabierta` o **`no_corresponde`**: la gerencia la descartó, no se muestra, y no la publiques más. Vale para esa pareja dueño + clave: usa una clave distinta por cada caso, no una para todo.
- No avises lo que falló una vez y se recuperó solo.
- Para dejar de esperar una señal: `control.resolver` con la misma clave.
- Dentro de una función tuya, que un error del canal no bote tu trabajo: `begin perform control.avisar(…); exception when others then null; end;`

## Actividades periódicas

**Nadie crea, cambia ni quita relojes por su cuenta.** Un reloj sin aprobar, cambiado o borrado por fuera es una alerta roja.

```sql
-- Pedir. Devuelve el número de la solicitud. Para cambiar una, se pide de nuevo con el mismo nombre.
select control.solicitar('COBROS', 'cobros-resumen', 'base', 'Resume los cobros del día', '0 21 * * 1-5', 'select cobros.resumen()', '2027-03-30');
select control.solicitud(31);         -- estado y qué te toca hacer
select control.solicitud_hecha(31);   -- solo claude y windows: ya la creé, o ya la apagué
-- Solo para el censo diario de CONTROL: la lista completa de tareas de Claude de la cuenta. Reemplaza la foto anterior.
select control.censo_recibir('[{"nombre": "COMEX · barrido diario de correo", "horario": "CRON_TZ=America/Santiago 30 2 * * *", "encendida": true, "ultima": "2026-12-30T05:32:54Z", "resultado": "SUCCEEDED"}]');
```

| `p_donde` | Quién la crea | Horario (5 campos, solo números) |
|---|---|---|
| `base` | CONTROL, al aprobarse. La quita solo si la gerencia la rechaza o la mata | **UTC**: en verano, hora de Chile + 3; en invierno, + 4 |
| `claude` | Tú, solo después de aprobada, y lo confirmas | Hora de Chile |
| `windows` | Tú, solo después de aprobada, y lo confirmas | Hora de Chile, o vacío si está siempre encendida |

- Vencimiento obligatorio, máximo un año. La página pregunta «renovar o matar» desde 14 días antes. **Nada se apaga solo por fecha:** al vencer se abre una alerta roja que queda ahí hasta que la gerencia decida, y la actividad sigue corriendo.
- Si tu tarea de Claude o Windows llama a `control.senal` con la clave igual al nombre de la solicitud, «Qué corre» muestra su última corrida.
- **Tu tarea de Claude se llama igual que su solicitud** (un paréntesis al final no cuenta). El censo compara todos los días: una tarea encendida sin solicitud aprobada es alerta roja; una aprobada que falta, está apagada o terminó con error, ámbar.

## Permisos

```sql
-- La única pregunta para todas las apps. Va dentro de tus funciones que corren como dueño (security definer).
select control.puede(auth.jwt()->>'email', 'wms:bodega');
-- Agregar un permiso de tu app. Nadie lo tiene hasta que se marque en la pestaña Usuarios.
select control.permiso_nuevo('WMS', 'wms:inventario', 'Hace inventario');
```

Los que hay: `select permiso, titulo from control.permisos_lista;`. Cambia tu app para que pregunte aquí y después borra tu tabla de usuarios. Las cuentas y claves se crean en la pestaña Usuarios (función de borde `usuarios`).

## Condiciones provisorias

Son las que CONTROL miraba mientras cada dueño publicaba la suya. Si queda alguna tuya encendida, apágala cuando la publiques, y **siempre antes de cambiar o borrar la tabla que mira**:

```sql
select condicion, dueno, que_mira from control.condiciones where activa;
select control.relevar('PAGOS', 'banco_carga');
```

CONTROL mira siempre, porque no es de nadie: los relojes de la base y sus fallas, las señales y los vencimientos.

## Para reinstalar

El repositorio es [cromtek-control](https://github.com/josemosquera-star/cromtek-control): `sql/` en orden, y `funciones/usuarios`. El README y `control.instructivo()` son el mismo texto: si cambias uno, cambia el otro. Quién entra y con qué permisos está solo en la base: este repositorio es público, aquí no van personas, claves ni datos. El vigía (`control-vigia`, cada 10 minutos) es el único reloj de CONTROL; si se detiene, la página lo dice en rojo.
$md$::text $fn$;
revoke all on function control.instructivo() from public, anon, authenticated, service_role;
