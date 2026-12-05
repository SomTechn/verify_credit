import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// CORS: solo las páginas de VerifyCredit en Vercel (producción, beta, el segundo proyecto y las vistas previas del equipo)
const ORIGENES = new Set(["https://verifycredit.vercel.app", "https://verifycredit-beta.vercel.app", "https://verifycredit-82pt.vercel.app"]);
const ORIGEN_PREVIA = /^https:\/\/verif[iy]credit-[a-z0-9-]+-somtecs-projects\.vercel\.app$/;
const corsDe = (req: Request) => {
  const o = req.headers.get("Origin") ?? "";
  return {
    "Access-Control-Allow-Origin": ORIGENES.has(o) || ORIGEN_PREVIA.test(o) ? o : "https://verifycredit.vercel.app",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
};
// Errores pensados para mostrarse tal cual al usuario; cualquier otro se registra en el log y se responde con un mensaje genérico
class Aviso extends Error {}
const ROLES = ["asesor", "analista", "verificador", "admin"];

Deno.serve(async (req) => {
  const cors = corsDe(req);
  const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    const body = await req.json().catch(() => ({}));
    const accion = body.accion;
    const { count } = await admin.from("perfiles").select("id", { count: "exact", head: true });
    const vacio = (count ?? 0) === 0;

    if (accion === "estado") return json({ necesita_bootstrap: vacio });

    // temporal = true: la contraseña la puso el administrador y el usuario debe cambiarla al entrar.
    // La marca va en app_metadata: solo el servidor la puede escribir y cada usuario solo ve la suya.
    const crear = async (email: string, password: string, nombre: string, rol: string, temporal = false) => {
      if (!email || !password || password.length < 6 || !nombre) throw new Aviso("Email, nombre y contraseña (mín. 6) son requeridos");
      if (!ROLES.includes(rol)) throw new Aviso("Rol inválido");
      const { data, error } = await admin.auth.admin.createUser({ email: email.trim().toLowerCase(), password, email_confirm: true, user_metadata: { nombre }, app_metadata: { debe_cambiar_password: temporal } });
      if (error) {
        if (/already|registered|exists/i.test(error.message)) throw new Aviso("Ya existe un usuario con ese correo");
        if (/email/i.test(error.message) && /invalid/i.test(error.message)) throw new Aviso("El correo no es válido");
        throw new Error("createUser: " + error.message);
      }
      const { error: e2 } = await admin.from("perfiles").insert({ id: data.user.id, nombre: nombre.trim(), email: email.trim().toLowerCase(), rol });
      if (e2) { await admin.auth.admin.deleteUser(data.user.id); throw new Error("perfiles: " + e2.message); }
      return data.user.id;
    };

    if (accion === "bootstrap") {
      if (!vacio) return json({ error: "El sistema ya tiene usuarios" }, 403);
      const id = await crear(body.email, body.password, body.nombre, "admin");
      return json({ ok: true, id });
    }

    // Resto de acciones: requieren sesión de un usuario activo (y casi todas, ser admin)
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(token);
    if (!u?.user) return json({ error: "No autenticado" }, 401);
    const { data: p } = await admin.from("perfiles").select("rol, activo").eq("id", u.user.id).single();
    if (!p || !p.activo) return json({ error: "Usuario inactivo" }, 403);

    // Cualquier usuario activo: cambiar su propia contraseña. Exige la contraseña actual (se comprueba aquí, en el servidor).
    if (accion === "cambiar_mia") {
      const actual = String(body.actual ?? ""), nueva = String(body.nueva ?? "");
      if (!actual) return json({ error: "Escriba su contraseña actual" }, 400);
      if (nueva.length < 8) return json({ error: "La nueva contraseña debe tener al menos 8 caracteres" }, 400);
      if (nueva.length > 72) return json({ error: "La nueva contraseña es demasiado larga (máx. 72)" }, 400);
      if (nueva === actual) return json({ error: "La nueva contraseña debe ser distinta de la actual" }, 400);
      const email = u.user.email || "";
      const pub = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });
      const { data: chk, error: eChk } = await pub.auth.signInWithPassword({ email, password: actual });
      if (eChk || chk.user?.id !== u.user.id) return json({ error: "La contraseña actual no es correcta" }, 400);
      // La sesión abierta solo para comprobar la contraseña no se usa: se cierra en el acto
      if (chk.session) { try { await admin.auth.admin.signOut(chk.session.access_token, "local"); } catch (_) { /* expira sola */ } }
      const { error } = await admin.auth.admin.updateUserById(u.user.id, { password: nueva, app_metadata: { debe_cambiar_password: false } });
      if (error) { console.error("cambiar_mia", error.message); return json({ error: "No se pudo cambiar la contraseña. Intente de nuevo." }, 400); }
      return json({ ok: true });
    }

    if (p.rol !== "admin") return json({ error: "Solo el administrador" }, 403);

    if (accion === "crear") {
      const id = await crear(body.email, body.password, body.nombre, body.rol, true);
      return json({ ok: true, id });
    }
    // El administrador restablece la contraseña (el usuario la olvidó): queda como temporal hasta que el usuario la cambie
    if (accion === "password") {
      if (!body.user_id || !body.password || body.password.length < 6) return json({ error: "Contraseña mín. 6" }, 400);
      const { error } = await admin.auth.admin.updateUserById(body.user_id, { password: body.password, app_metadata: { debe_cambiar_password: true } });
      if (error) { console.error("password", error.message); return json({ error: "No se pudo restablecer la contraseña. Intente de nuevo." }, 400); }
      return json({ ok: true });
    }
    return json({ error: "Acción desconocida" }, 400);
  } catch (e) {
    if (e instanceof Aviso) return json({ error: e.message }, 400);
    console.error("usuarios", (e as Error).message);
    return json({ error: "No se pudo completar la operación. Intente de nuevo." }, 400);
  }
});
