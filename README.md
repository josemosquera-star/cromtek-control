# cromtek-control (LEEME)

Página donde se ve todo lo que corre solo en operaciones y qué falló. Este repositorio es la única fuente: la página (`index.html`) y el código de la base (`sql/`).

- **Solo lee** los esquemas de los demás. Solo escribe en el esquema `control`.
- **Público:** aquí no van claves, correos ni datos. La clave de `index.html` es la publicable de Supabase. Quién entra está en la tabla `control.usuarios`.
- La página solo puede llamar a `ctl_yo`, `ctl_que_corre`, `ctl_avisos` y `ctl_visto`.

## La base

| Archivo | Qué trae |
|---|---|
| `sql/01_control.sql` | tablas, funciones y permisos |
| `sql/02_datos.sql` | dueños, plazos y lo declarado |
| `sql/03_vigia.sql` | el único reloj propio, `control-vigia`, cada 10 minutos |
| `sql/04_exponer.sql` | agrega `control` a los esquemas que la API expone |

## Cómo se cambia

- **Declarar algo de afuera** (tarea de Claude o de Windows): una fila en `control.declarados`, con dueño, para qué sirve y vencimiento.
- **Un prefijo nuevo:** una fila en `control.duenos`. Lo que no calza sale como «sin dueño».
- **Un plazo** (horario de trabajo, minutos de espera): `control.ajustes`.
- **Un aviso nuevo:** un bloque más en `control._condiciones`. Siempre una condición fija.

## Qué no se puede saber

- Cuándo corrió un disparador: la base no lo guarda.
- Una función de borde que nada en la base llama: hay que declararla.
- Si corrió algo declarado sin huella en la base: dice «no se puede saber» y no avisa.
- Un horario nuevo se juzga desde que el vigía lo ve por primera vez.
