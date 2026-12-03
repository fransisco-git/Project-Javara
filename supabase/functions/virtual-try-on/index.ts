// Supabase Edge Function: virtual-try-on
// Proxy aman antara aplikasi Flutter JAVARA dan Genlook Try-On API.
//
// Aturan Keamanan:
// - GENLOOK_API_KEY hanya dibaca dari Supabase Secrets (Deno.env), TIDAK PERNAH dikirim ke klien.
// - Kontrak Request Terkunci:
//   {
//     "person_image_base64": "<compressed JPEG base64, max 1024px>",
//     "garment_image_url": "<public URL of selected Central Javanese attire>",
//     "category": "auto | tops | bottoms | one-pieces",
//     "garment_name": "<e.g., Kebaya Beludru Solo Putri>"
//   }
// - Kontrak Response Terkunci:
//   {
//     "success": true,
//     "result_image_url": "<URL or data:image/jpeg;base64,...>",
//     "error": null
//   }

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

const VALID_CATEGORIES = new Set(["auto", "tops", "bottoms", "one-pieces"]);
const MAX_BASE64_LENGTH = 5_000_000; // ~3.7 MB decoded cap
const DEFAULT_GENLOOK_API_URL = "https://api.genlook.app/v1/try-on";

interface TryOnRequestPayload {
  person_image_base64?: unknown;
  garment_image_url?: unknown;
  category?: unknown;
  garment_name?: unknown;
}

function jsonResponse(
  body: {
    success: boolean;
    result_image_url: string | null;
    error: string | null;
  },
  status = 200,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: CORS_HEADERS,
  });
}

function isSafePublicHttpsUrl(rawUrl: string): boolean {
  try {
    const parsed = new URL(rawUrl);
    if (parsed.protocol !== "https:") return false;
    const host = parsed.hostname.toLowerCase();
    if (
      host === "localhost" ||
      host === "127.0.0.1" ||
      host === "0.0.0.0" ||
      host.startsWith("10.") ||
      host.startsWith("192.168.") ||
      host.startsWith("172.16.") ||
      host.endsWith(".local")
    ) {
      return false;
    }
    return host.includes(".");
  } catch {
    return false;
  }
}

function stripDataUriPrefix(raw: string): string {
  const trimmed = raw.trim();
  const commaIdx = trimmed.indexOf(",");
  if (trimmed.startsWith("data:") && commaIdx !== -1) {
    return trimmed.slice(commaIdx + 1).trim();
  }
  return trimmed;
}

function extractResultImageUrl(data: Record<string, unknown>): string | null {
  const directCandidates = [
    data.result_image_url,
    data.image_url,
    data.output_url,
    data.url,
  ];
  for (const candidate of directCandidates) {
    if (typeof candidate === "string" && candidate.trim().length > 0) {
      return candidate.trim();
    }
  }

  if (Array.isArray(data.output) && typeof data.output[0] === "string") {
    return data.output[0].trim();
  }
  if (typeof data.output === "string" && data.output.trim().length > 0) {
    return data.output.trim();
  }

  const base64Candidate =
    data.result_image_base64 ?? data.image_base64 ?? data.image;
  if (typeof base64Candidate === "string" && base64Candidate.trim().length > 0) {
    const clean = base64Candidate.trim();
    return clean.startsWith("data:image/")
      ? clean
      : `data:image/jpeg;base64,${clean}`;
  }

  return null;
}

async function pollGenlookJob(
  statusUrl: string,
  apiKey: string,
): Promise<{ url: string | null; error: string | null }> {
  const maxAttempts = 20;
  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 2000));
    const res = await fetch(statusUrl, {
      method: "GET",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        Accept: "application/json",
      },
      signal: AbortSignal.timeout(10_000),
    });

    if (!res.ok) {
      return {
        url: null,
        error: "Layanan pemrosesan gambar sedang sibuk. Silakan coba lagi.",
      };
    }

    const payload = (await res.json()) as Record<string, unknown>;
    const status = String(payload.status ?? "").toLowerCase();

    const imageUrl = extractResultImageUrl(payload);
    if (
      imageUrl &&
      (status === "completed" || status === "succeeded" || status === "")
    ) {
      return { url: imageUrl, error: null };
    }

    if (status === "failed" || status === "error" || status === "canceled") {
      return {
        url: null,
        error: "Foto tidak dapat diproses. Pastikan pose tampak depan dan pencahayaan jelas.",
      };
    }
  }

  return {
    url: null,
    error: "Pemrosesan memakan waktu terlalu lama. Silakan coba kembali.",
  };
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }

  if (req.method !== "POST") {
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "Metode tidak diizinkan.",
      },
      405,
    );
  }

  const apiKey = Deno.env.get("GENLOOK_API_KEY")?.trim();
  if (!apiKey) {
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "Konfigurasi layanan Try-On di server belum lengkap.",
      },
      500,
    );
  }

  let body: TryOnRequestPayload;
  try {
    body = (await req.json()) as TryOnRequestPayload;
  } catch {
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "Format permintaan tidak valid.",
      },
      400,
    );
  }

  const rawPersonBase64 =
    typeof body.person_image_base64 === "string"
      ? stripDataUriPrefix(body.person_image_base64)
      : "";
  const garmentImageUrl =
    typeof body.garment_image_url === "string"
      ? body.garment_image_url.trim()
      : "";
  const rawCategory =
    typeof body.category === "string" ? body.category.trim().toLowerCase() : "auto";
  const category = VALID_CATEGORIES.has(rawCategory) ? rawCategory : "auto";
  const garmentName =
    typeof body.garment_name === "string"
      ? body.garment_name.trim().slice(0, 120)
      : "Busana Adat Jawa Tengah";

  if (!rawPersonBase64 || rawPersonBase64.length > MAX_BASE64_LENGTH) {
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "Foto diri tidak valid atau melebihi batas ukuran.",
      },
      400,
    );
  }

  if (!isSafePublicHttpsUrl(garmentImageUrl)) {
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "URL gambar busana harus berupa alamat HTTPS publik yang valid.",
      },
      400,
    );
  }

  const genlookEndpoint =
    Deno.env.get("GENLOOK_API_URL")?.trim() || DEFAULT_GENLOOK_API_URL;

  try {
    const upstreamResponse = await fetch(genlookEndpoint, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify({
        person_image: `data:image/jpeg;base64,${rawPersonBase64}`,
        garment_image_url: garmentImageUrl,
        category,
        garment_description: garmentName,
      }),
      signal: AbortSignal.timeout(50_000),
    });

    if (!upstreamResponse.ok) {
      const status = upstreamResponse.status === 429 ? 429 : 502;
      return jsonResponse(
        {
          success: false,
          result_image_url: null,
          error:
            status === 429
              ? "Permintaan sedang padat. Tunggu sebentar lalu coba lagi."
              : "Layanan pemrosesan busana sedang mengalami kendala. Silakan coba lagi.",
        },
        status,
      );
    }

    const upstreamData = (await upstreamResponse.json()) as Record<
      string,
      unknown
    >;

    const immediateResult = extractResultImageUrl(upstreamData);
    if (immediateResult) {
      return jsonResponse({
        success: true,
        result_image_url: immediateResult,
        error: null,
      });
    }

    // Fallback polling jika Genlook mengembalikan async job status_url / id
    const statusUrl =
      typeof upstreamData.status_url === "string"
        ? upstreamData.status_url.trim()
        : typeof upstreamData.id === "string"
        ? `${genlookEndpoint.replace(/\/+$/, "")}/${upstreamData.id}`
        : null;

    if (statusUrl && isSafePublicHttpsUrl(statusUrl)) {
      const polled = await pollGenlookJob(statusUrl, apiKey);
      if (polled.url) {
        return jsonResponse({
          success: true,
          result_image_url: polled.url,
          error: null,
        });
      }
      return jsonResponse(
        {
          success: false,
          result_image_url: null,
          error: polled.error ?? "Gagal menyelesaikan pemrosesan busana.",
        },
        502,
      );
    }

    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "Server tidak mengembalikan gambar hasil. Silakan coba lagi.",
      },
      502,
    );
  } catch (err) {
    const isTimeout =
      err instanceof DOMException && err.name === "TimeoutError";
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: isTimeout
          ? "Waktu pemrosesan habis. Coba ulangi beberapa saat lagi."
          : "Gagal terhubung ke layanan pemrosesan busana.",
      },
      isTimeout ? 504 : 502,
    );
  }
});
