import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const memberColumns =
  "id,project_id,user_id,username,full_name,synthetic_email,role,work_area,is_active,created_at,updated_at";

class HttpError extends Error {
  constructor(message: string, readonly status: number) {
    super(message);
  }
}

function respond(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function requireText(value: unknown, name: string): string {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw new HttpError(`${name} wajib diisi.`, 400);
  }
  return value.trim();
}

function requirePassword(value: unknown, name: string): string {
  if (typeof value !== "string" || value.length === 0) {
    throw new HttpError(`${name} wajib diisi.`, 400);
  }
  return value;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return respond({ error: "Metode permintaan tidak didukung." }, 405);
  }

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anonKey || !serviceRoleKey) {
      return respond(
        { error: "Konfigurasi server Supabase belum lengkap." },
        500,
      );
    }

    const authorization = request.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return respond({ error: "Sesi login tidak valid." }, 401);
    }

    const token = authorization.slice("Bearer ".length);
    const authClient = createClient(url, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } =
      await authClient.auth.getUser(token);
    if (authError || !authData.user) {
      return respond({ error: "Sesi login tidak valid atau sudah berakhir." }, 401);
    }

    const adminClient = createClient(url, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const body = await request.json();
    const action = requireText(body.action, "Aksi");
    const projectId = requireText(body.project_id, "Proyek");
    const userId = authData.user.id;

    const { data: project, error: projectError } = await adminClient
      .from("projects")
      .select("id,owner_id,name")
      .eq("id", projectId)
      .maybeSingle();
    if (projectError) throw projectError;
    if (!project) {
      return respond({ error: "Proyek tidak ditemukan di server." }, 404);
    }

    if (action === "member_context") {
      const { data: member, error: memberError } = await adminClient
        .from("project_members")
        .select(memberColumns)
        .eq("project_id", projectId)
        .eq("user_id", userId)
        .eq("is_active", true)
        .maybeSingle();
      if (memberError) throw memberError;
      if (!member) {
        return respond({ error: "Akun tidak aktif atau bukan anggota proyek ini." }, 403);
      }
      const [folders, layers] = await Promise.all([
        adminClient.from("folders").select("*").eq("project_id", projectId),
        adminClient.from("layers").select("*").eq("project_id", projectId),
      ]);
      if (folders.error) throw folders.error;
      if (layers.error) throw layers.error;
      return respond({
        member,
        project,
        folders: folders.data ?? [],
        layers: layers.data ?? [],
      });
    }

    const isOwner = project.owner_id === userId;
    let isAdmin = isOwner;
    if (!isAdmin) {
      const { data: membership, error: membershipError } = await adminClient
        .from("project_members")
        .select("id")
        .eq("project_id", projectId)
        .eq("user_id", userId)
        .eq("role", "admin")
        .eq("is_active", true)
        .maybeSingle();
      if (membershipError) throw membershipError;
      isAdmin = membership != null;
    }
    if (!isAdmin) {
      return respond({ error: "Hanya admin proyek yang dapat mengelola anggota." }, 403);
    }

    if (action === "list") {
      const { data, error } = await adminClient
        .from("project_members")
        .select(memberColumns)
        .eq("project_id", projectId)
        .order("username", { ascending: true });
      if (error) throw error;
      return respond(data ?? []);
    }

    if (action === "create") {
      const username = requireText(body.username, "Username").toLowerCase();
      const fullName = requireText(body.full_name, "Nama lengkap");
      const password = requirePassword(body.password, "Kata sandi awal");
      const workArea = typeof body.work_area === "string"
        ? body.work_area.trim()
        : "";
      if (!/^[a-z0-9._-]{3,32}$/.test(username)) {
        return respond(
          { error: "Username harus 3–32 karakter: huruf, angka, titik, garis bawah, atau tanda hubung." },
          400,
        );
      }
      if (password.length < 8) {
        return respond({ error: "Kata sandi awal minimal 8 karakter." }, 400);
      }
      const emailDomain =
        Deno.env.get("SYNTHETIC_EMAIL_DOMAIN") ?? "proyek.geomap.local";
      const projectSuffix = projectId.toLowerCase().replace(/[^a-z0-9]/g, "")
        .slice(0, 10);
      const syntheticEmail = `${username}.${projectSuffix}@${emailDomain}`;
      const { data: created, error: createError } =
        await adminClient.auth.admin.createUser({
          email: syntheticEmail,
          password,
          email_confirm: true,
          user_metadata: {
            username,
            full_name: fullName,
            project_id: projectId,
            work_area: workArea,
            role: "member",
          },
        });
      if (createError) throw createError;
      if (!created.user) throw new Error("Akun tidak berhasil dibuat.");

      const now = new Date().toISOString();
      const newMember = {
        id: crypto.randomUUID(),
        project_id: projectId,
        user_id: created.user.id,
        username,
        full_name: fullName,
        synthetic_email: syntheticEmail,
        role: "member",
        work_area: workArea,
        is_active: true,
        created_at: now,
        updated_at: now,
      };
      const { data, error } = await adminClient
        .from("project_members")
        .insert(newMember)
        .select(memberColumns)
        .single();
      if (error) {
        const { error: cleanupError } = await adminClient.auth.admin
          .deleteUser(created.user.id);
        if (cleanupError) {
          throw new Error(
            `Data anggota gagal disimpan dan akun Auth tidak terhapus: ${cleanupError.message}`,
          );
        }
        throw error;
      }
      return respond(data, 201);
    }

    const targetUserId = requireText(body.user_id, "ID anggota");
    const { data: target, error: targetError } = await adminClient
      .from("project_members")
      .select(memberColumns)
      .eq("project_id", projectId)
      .eq("user_id", targetUserId)
      .maybeSingle();
    if (targetError) throw targetError;
    if (!target) return respond({ error: "Anggota tidak ditemukan." }, 404);

    if (action === "reset_password") {
      const password = requirePassword(body.password, "Kata sandi baru");
      if (password.length < 8) {
        return respond({ error: "Kata sandi baru minimal 8 karakter." }, 400);
      }
      const { error } = await adminClient.auth.admin.updateUserById(
        target.user_id,
        { password },
      );
      if (error) throw error;
      return respond({ success: true });
    }

    if (action === "set_active") {
      if (typeof body.is_active !== "boolean") {
        return respond({ error: "Status aktif tidak valid." }, 400);
      }
      const { data, error } = await adminClient
        .from("project_members")
        .update({ is_active: body.is_active, updated_at: new Date().toISOString() })
        .eq("id", target.id)
        .select(memberColumns)
        .single();
      if (error) throw error;
      return respond(data);
    }

    if (action === "remove_access") {
      const { error } = await adminClient
        .from("project_members")
        .delete()
        .eq("id", target.id);
      if (error) throw error;
      return respond({ success: true });
    }

    return respond({ error: "Aksi pengelolaan anggota tidak dikenal." }, 400);
  } catch (error) {
    console.error("manage-project-member failed:", error);
    const message = error instanceof Error ? error.message : "Kesalahan server.";
    return respond(
      { error: message },
      error instanceof HttpError ? error.status : 500,
    );
  }
});
