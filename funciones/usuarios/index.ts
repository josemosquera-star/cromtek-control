// Función de borde «usuarios», de CONTROL. La usa la pestaña Usuarios.
// Una sola acción, control_clave: crea la cuenta o le cambia la clave.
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
    const db = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });

    const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
    const { data: quien, error: eq } = await db.auth.getUser(token);
    if (eq || !quien?.user?.email) return resp({ error: 'Vuelve a entrar a la app' }, 401);

    const p = await req.json();
    if (p.accion !== 'control_clave') return resp({ error: 'Acción desconocida' }, 400);
    const clave = String(p.clave ?? '');
    if (clave.length < 8) return resp({ error: 'La clave debe tener 8 caracteres o más' }, 400);

    // Decide la base, con la sesión de quien llama: solo quien entra a CONTROL, y solo personas de la lista
    const como = createClient(url, req.headers.get('apikey') ?? Deno.env.get('SUPABASE_ANON_KEY')!, {
      auth: { persistSession: false }, global: { headers: { Authorization: `Bearer ${token}` } }, db: { schema: 'control' },
    });
    const { data: email, error } = await como.rpc('ctl_clave_permitida', { p_email: String(p.email ?? '') });
    if (error || !email) return resp({ error: error?.message ?? 'No permitido' }, 403);

    const { data: cuentas, error: ec } = await db.auth.admin.listUsers({ page: 1, perPage: 1000 });
    if (ec) throw ec;
    const c = cuentas.users.find((u) => u.email?.toLowerCase() === email);
    const { error: eg } = c
      ? await db.auth.admin.updateUserById(c.id, { password: clave, email_confirm: true })
      : await db.auth.admin.createUser({ email, password: clave, email_confirm: true });
    if (eg) return resp({ error: 'No se pudo guardar la clave: ' + eg.message }, 400);
    return resp({ ok: true, nueva: !c });
  } catch (e) {
    console.error(e);
    return resp({ error: 'Error interno. Intenta de nuevo.' }, 500);
  }
});
