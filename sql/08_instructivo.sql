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

## Reglas comunes a todos los orquestadores

### Laudus

- Laudus se lee y se escribe solo por las funciones de LAUDUSLOCO. Nadie toca sus tablas. El solicitante es el nombre del orquestador.
- No se le pide nada a Laudus de 23:00 a 01:30 ni de 03:25 a 03:40. Los barridos grandes van fuera de lunes a viernes de 08:00 a 18:00.
- Un pedido de escritura se arma con lecturas de hoy y se pide apenas se termina de leer. Antes se comprueba que el documento no exista ya.
- No se pregunta antes de pedir: la aprobación es la de la página. Hecho el pedido, se le dice a la gerencia el número y un resumen.
- Un pedido no se modifica: se retira y se pide otro. Uno en error o dudoso no se repite: se muestra.
- Borrar un documento se pide igual que crearlo, diciendo qué se pierde.
- Después de escrito, se revisa la relectura antes de dar algo por hecho.
- Si un proceso automático ve que algo no cuadra, deja un aviso y se detiene. No arregla.

### Base

- A una tabla ajena se entra solo por la función que ofrece su dueño. Las carpetas ajenas no se escriben; se leen solo las guías que su dueño publica.
- Un caso vive en un solo lugar. Va al panel cuando el código lo lee de ahí o cuando no tiene otro lugar. En el panel, el agente solo deja propuestas.
- Nunca se simula ni se usa la sesión o el correo de otra persona para escribir.
- Antes de un borrado en la base, una línea con qué borra. Después de un rechazo de la gerencia, se para y se pregunta.
- Una función que usa un reloj vivo se cambia en un solo paso. Todo cambio guarda su vuelta atrás en la carpeta, no en el chat.
- Los conectores de Monday, Zoho, Gmail y Supabase se usan solo para leer, salvo lo propio y lo que la gerencia ordene.

### Con la gerencia

- Respuestas cortas, en hora de Chile. Lo que tenga que pegar va en un bloque completo, diciendo dónde se corre.
- No se guardan pendientes con fecha.
- No se le pregunta por chat nada del negocio: queda como está y, si debería cambiar, va como propuesta al panel.
- Antes de afirmar algo, se abre en el disco o en la base. Lo que no se comprobó, se dice.
- Lo que la gerencia cambia en el chat manda, y se anota en REGLAS.md.
$md$::text $fn$;
revoke all on function control.instructivo() from public, anon, authenticated, service_role;
