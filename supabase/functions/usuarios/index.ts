import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const ROLES = ["asesor", "analista", "verificador", "admin"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    const body = await req.json().catch(() => ({}));
    const accion = body.accion;
    const { count } = await admin.from("perfiles").select("id", { count: "exact", head: true });
    const vacio = (count ?? 0) === 0;

    if (accion === "estado") return json({ necesita_bootstrap: vacio });

    const crear = async (email: string, password: string, nombre: string, rol: string) => {
      if (!email || !password || password.length < 6 || !nombre) throw new Error("Email, nombre y contraseña (mín. 6) son requeridos");
      if (!ROLES.includes(rol)) throw new Error("Rol inválido");
      const { data, error } = await admin.auth.admin.createUser({ email: email.trim().toLowerCase(), password, email_confirm: true, user_metadata: { nombre } });
      if (error) throw new Error(error.message);
      const { error: e2 } = await admin.from("perfiles").insert({ id: data.user.id, nombre: nombre.trim(), email: email.trim().toLowerCase(), rol });
      if (e2) { await admin.auth.admin.deleteUser(data.user.id); throw new Error(e2.message); }
      return data.user.id;
    };

    if (accion === "bootstrap") {
      if (!vacio) return json({ error: "El sistema ya tiene usuarios" }, 403);
      const id = await crear(body.email, body.password, body.nombre, "admin");
      return json({ ok: true, id });
    }

    // Resto de acciones: solo admin
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await admin.auth.getUser(token);
    if (!u?.user) return json({ error: "No autenticado" }, 401);
    const { data: p } = await admin.from("perfiles").select("rol, activo").eq("id", u.user.id).single();
    if (!p || p.rol !== "admin" || !p.activo) return json({ error: "Solo el administrador" }, 403);

    if (accion === "crear") {
      const id = await crear(body.email, body.password, body.nombre, body.rol);
      return json({ ok: true, id });
    }
    if (accion === "password") {
      if (!body.user_id || !body.password || body.password.length < 6) return json({ error: "Contraseña mín. 6" }, 400);
      const { error } = await admin.auth.admin.updateUserById(body.user_id, { password: body.password });
      if (error) return json({ error: error.message }, 400);
      return json({ ok: true });
    }
    return json({ error: "Acción desconocida" }, 400);
  } catch (e) {
    return json({ error: (e as Error).message }, 400);
  }
});
