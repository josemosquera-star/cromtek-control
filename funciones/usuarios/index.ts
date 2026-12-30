// Función de borde «usuarios», de CONTROL.
// - control_clave: la usa la pestaña Usuarios de CONTROL. Crea la cuenta o le cambia la clave.
// - listar y guardar: las usa todavía la app de despachos, con su propia lista. Se van cuando esa app lea control.puede.
import { createClient } from 'npm:@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': 'https://josemosquera-star.github.io',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const resp = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return resp({ error: 'No permitido' }, 405);
  try {
    const url = Deno.env.get('SUPABASE_URL')!;
    const db = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false }, db: { schema: 'despacho' } });

    const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
    const { data: quien, error: eq } = await db.auth.getUser(token);
    const correo = quien?.user?.email?.toLowerCase();
    if (eq || !correo) return resp({ error: 'Vuelve a entrar a la app' }, 401);

    const p = await req.json();
    const cuentas = async () => {
      const { data, error } = await db.auth.admin.listUsers({ page: 1, perPage: 1000 });
      if (error) throw error;
      return (e: string) => data.users.find((u) => u.email?.toLowerCase() === e);
    };
    const ponerClave = async (email: string, clave: string) => {
      const c = (await cuentas())(email);
      const { error } = c
        ? await db.auth.admin.updateUserById(c.id, { password: clave, email_confirm: true })
        : await db.auth.admin.createUser({ email, password: clave, email_confirm: true });
      return { nueva: !c, error };
    };

    // ---------- CONTROL ----------
    if (p.accion === 'control_clave') {
      const clave = String(p.clave ?? '');
      if (clave.length < 8) return resp({ error: 'La clave debe tener 8 caracteres o más' }, 400);
      // Decide la base, con la sesión de quien llama: solo quien entra a CONTROL, y solo personas de la lista
      const como = createClient(url, req.headers.get('apikey') ?? Deno.env.get('SUPABASE_ANON_KEY')!, {
        auth: { persistSession: false }, global: { headers: { Authorization: `Bearer ${token}` } }, db: { schema: 'control' },
      });
      const { data: email, error } = await como.rpc('ctl_clave_permitida', { p_email: String(p.email ?? '') });
      if (error || !email) return resp({ error: error?.message ?? 'No permitido' }, 403);
      const r = await ponerClave(email, clave);
      if (r.error) return resp({ error: 'No se pudo guardar la clave: ' + r.error.message }, 400);
      return resp({ ok: true, nueva: r.nueva });
    }

    // ---------- app de despachos ----------
    const { data: yo } = await db.from('usuarios').select('rol, activo').eq('email', correo).maybeSingle();
    if (!yo || yo.rol !== 'admin' || !yo.activo) return resp({ error: 'Solo el administrador puede ver los usuarios' }, 403);

    if (p.accion === 'listar') {
      const { data, error } = await db.from('usuarios').select('email, nombre, rol, activo').order('nombre');
      if (error) throw error;
      const cuenta = await cuentas();
      return resp(data.map((u) => ({ ...u, con_clave: !!cuenta(u.email) })));
    }

    if (p.accion === 'guardar') {
      const email = String(p.email ?? '').trim().toLowerCase();
      if (!/^[a-z0-9._-]+@cromtek\.cl$/.test(email)) return resp({ error: 'El correo debe ser @cromtek.cl' }, 400);
      const { data: fila, error: ef } = await db.from('usuarios').select('email, rol').eq('email', email).maybeSingle();
      if (ef) throw ef;
      if (fila?.rol === 'admin') return resp({ error: 'La cuenta del administrador no se cambia desde aqui' }, 400);
      if (p.nuevo && fila) return resp({ error: 'Ese correo ya esta en la lista' }, 400);
      if (!p.nuevo && !fila) return resp({ error: 'Ese usuario no existe' }, 400);

      const nombre = String(p.nombre ?? '').trim().slice(0, 80);
      if (p.nuevo && !nombre) return resp({ error: 'Escribe el nombre' }, 400);
      const clave = p.clave == null ? null : String(p.clave);
      if (p.nuevo && clave === null) return resp({ error: 'Escribe una clave' }, 400);
      if (clave !== null) {
        if (clave.length < 8) return resp({ error: 'La clave debe tener 8 caracteres o mas' }, 400);
        const { error } = await ponerClave(email, clave);
        if (error) return resp({ error: 'No se pudo guardar la clave: ' + error.message }, 400);
      }
      if (p.nuevo) {
        const { error } = await db.from('usuarios').insert({ email, nombre, rol: 'bodega', activo: true });
        if (error) throw error;
      } else if (typeof p.activo === 'boolean') {
        const { error } = await db.from('usuarios').update({ activo: p.activo }).eq('email', email);
        if (error) throw error;
      }
      return resp({ ok: true });
    }
    return resp({ error: 'Accion desconocida' }, 400);
  } catch (e) {
    console.error(e);
    return resp({ error: 'Error interno. Intenta de nuevo.' }, 500);
  }
});
