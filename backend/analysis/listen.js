// Each actor turn gets a single-use Scribe connection. Keep the provider key
// and the session cap server-side. Audio flows directly from the app to Scribe.
const endpoint = "https://api.elevenlabs.io/v1/single-use-token/realtime_scribe?max_session_duration_seconds=600";
const status = code => new Response(null, { status: code });

export async function listen(body, env) {
  if (!body || typeof body !== "object" || Array.isArray(body) || Object.keys(body).length) return status(400);
  try {
    const response = await fetch(endpoint, {
      method: "POST",
      headers: { "xi-api-key": env.ELEVENLABS_API_KEY, Accept: "application/json", "Content-Type": "application/json" },
      body: "{}",
      redirect: "manual",
      signal: AbortSignal.timeout(8000)
    });
    if (!response.ok) return status([402, 429].includes(response.status) ? response.status : 502);
    const { token } = await response.json();
    if (typeof token !== "string" || !token || /\s/.test(token) ||
        token === env.ELEVENLABS_API_KEY || token === env.IMPORT_TOKEN) return status(502);
    return Response.json({ token }, { headers: { "Cache-Control": "no-store" } });
  } catch {
    return status(502);
  }
}
