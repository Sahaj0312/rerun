const uuidV4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export default {
  async fetch(request, env) {
    if (new URL(request.url).pathname !== "/v1/users") {
      return new Response(null, { status: 404 });
    }
    if (request.method !== "POST") {
      return new Response(null, { status: 405, headers: { Allow: "POST" } });
    }

    // This ID deduplicates a guest installation. It grants no access to user data.
    const id = request.headers.get("Idempotency-Key");
    if (!id || !uuidV4.test(id)) return new Response(null, { status: 400 });

    const key = request.headers.get("CF-Connecting-IP") ?? "local";
    const { success } = await env.REGISTRATIONS.limit({ key });
    if (!success) {
      return new Response(null, { status: 429, headers: { "Retry-After": "60" } });
    }

    try {
      await env.DB.prepare("INSERT INTO users (id) VALUES (?) ON CONFLICT(id) DO NOTHING")
        .bind(id.toLowerCase())
        .run();
      return new Response(null, { status: 204 });
    } catch {
      console.error({ event: "registration_write_failed" });
      return new Response(null, { status: 503 });
    }
  },
};
