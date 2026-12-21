import voices from "./voices.json" with { type: "json" };

// The fixed catalog contains only the account's premade voices. Never accept
// a provider URL, custom voice, model, or arbitrary performance tag.
export { voices };
const ids = new Set(voices.map(v => v.id));
const status = code => new Response(null, { status: code });

export async function speak(body, env, tags) {
  const { voiceId, text, language, tag } = body ?? {};
  if (!ids.has(voiceId) || typeof text !== "string" || !text.trim() ||
      text.length > 2000 || /[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(text) ||
      typeof language !== "string" || !/^(?:auto|[a-z]{2})$/.test(language) ||
      !tags.includes(tag)) return status(400);
  if (!env.ELEVENLABS_API_KEY) return status(503);
  // Bracketed actions have already been separated on the device. Prevent
  // residual brackets from becoming additional provider commands.
  const words = text.replace(/[\[\]]/g, " ").trim();
  if (!words) return status(400);
  try {
    // Use the REST endpoint directly. The full Node SDK exceeds the Worker's
    // startup CPU allowance. Never repeat a paid request on transport failure.
    const response = await fetch("https://api.elevenlabs.io/v1/text-to-speech/" + voiceId +
      "?output_format=mp3_44100_64", {
      method: "POST",
      headers: { "xi-api-key": env.ELEVENLABS_API_KEY, "Content-Type": "application/json", Accept: "audio/mpeg" },
      body: JSON.stringify({
        model_id: "eleven_v4", text: tag ? "[" + tag + "] " + words : words,
        ...(language === "auto" ? {} : { language_code: language })
      }),
      signal: AbortSignal.timeout(80000)
    });
    if (!response.ok) {
      if (response.status === 429) return status(429);
      if (response.status === 402) return status(402);
      if (response.status === 401 || response.status === 403) {
        const reason = await response.json().catch(() => null);
        if (reason?.detail?.status === "quota_exceeded") return status(402);
      }
      return status(response.status === 422 ? 422 : 502);
    }
    if (!response.body || !response.headers.get("content-type")?.startsWith("audio/")) return status(502);
    return new Response(response.body, { headers: { "Content-Type": "audio/mpeg", "Cache-Control": "no-store" } });
  } catch {
    return status(502);
  }
}
