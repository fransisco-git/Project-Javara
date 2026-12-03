// Supabase Edge Function: virtual-try-on
// Proxy aman antara aplikasi Flutter JAVARA dan Genlook Virtual Try-On API
// (https://api.genlook.app/tryon/v1).
//
// Aturan Keamanan:
// - GENLOOK_API_KEY hanya dibaca dari Supabase Secrets (Deno.env), TIDAK PERNAH dikirim ke klien.
// - Kontrak Request Terkunci (Flutter -> Supabase):
//   {
//     "person_image_base64": "<compressed JPEG base64, max 1024px>",
//     "garment_image_url": "<public URL of selected Central Javanese attire>",
//     "category": "auto | tops | bottoms | one-pieces",
//     "garment_name": "<e.g., Kebaya Beludru Solo Putri>"
//   }
// - Kontrak Response Terkunci (Supabase -> Flutter):
//   {
//     "success": true,
//     "result_image_url": "<URL or data:image/jpeg;base64,...>",
//     "error": null
//   }

// Deklarasi tipe minimal agar editor TypeScript lokal tanpa ekstensi Deno tidak menampilkan error.
declare const Deno: {
  env: { get(key: string): string | undefined };
  serve(handler: (req: Request) => Response | Promise<Response>): void;
};

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

const VALID_CATEGORIES = new Set(["auto", "tops", "bottoms", "one-pieces"]);
const MAX_BASE64_LENGTH = 5_000_000; // ~3.7 MB decoded cap
const DEFAULT_GENLOOK_BASE_URL = "https://api.genlook.app/tryon/v1";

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

function decodeBase64ToBytes(b64: string): Uint8Array | null {
  try {
    const cleaned = b64.replace(/\s+/g, "");
    const binaryString = atob(cleaned);
    const bytes = new Uint8Array(binaryString.length);
    for (let i = 0; i < binaryString.length; i++) {
      bytes[i] = binaryString.charCodeAt(i);
    }
    return bytes.length > 0 ? bytes : null;
  } catch {
    return null;
  }
}

function detectImageType(bytes: Uint8Array): {
  mimeType: string;
  extension: string;
} {
  if (
    bytes.length >= 4 &&
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47
  ) {
    return { mimeType: "image/png", extension: "png" };
  }
  if (
    bytes.length >= 12 &&
    bytes[0] === 0x52 &&
    bytes[1] === 0x49 &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x46 &&
    bytes[8] === 0x57 &&
    bytes[9] === 0x45 &&
    bytes[10] === 0x42 &&
    bytes[11] === 0x50
  ) {
    return { mimeType: "image/webp", extension: "webp" };
  }
  return { mimeType: "image/jpeg", extension: "jpg" };
}

function slugifyGarmentId(name: string): string {
  const slug = name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 48);
  return slug.length > 0 ? `javara-${slug}` : "javara-busana";
}

function extractResultImageUrl(data: Record<string, unknown>): string | null {
  const directCandidates = [
    data.resultImageUrl,
    data.result_image_url,
    data.imageUrl,
    data.image_url,
    data.outputUrl,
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
    data.resultImageBase64 ??
    data.result_image_base64 ??
    data.imageBase64 ??
    data.image_base64;
  if (
    typeof base64Candidate === "string" &&
    base64Candidate.trim().length > 0
  ) {
    const clean = base64Candidate.trim();
    return clean.startsWith("data:image/")
      ? clean
      : `data:image/jpeg;base64,${clean}`;
  }

  return null;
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
        error: "Konfigurasi GENLOOK_API_KEY di Supabase Secrets belum diatur.",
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
    typeof body.category === "string"
      ? body.category.trim().toLowerCase()
      : "auto";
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

  const personBytes = decodeBase64ToBytes(rawPersonBase64);
  if (!personBytes) {
    return jsonResponse(
      {
        success: false,
        result_image_url: null,
        error: "Data foto diri rusak. Silakan pilih foto lain.",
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

  const genlookBaseUrl = (
    Deno.env.get("GENLOOK_API_BASE_URL")?.trim() || DEFAULT_GENLOOK_BASE_URL
  ).replace(/\/+$/, "");

  try {
    // Langkah 1: Upload foto pengguna ke Genlook (/images/upload) untuk mendapatkan imageId
    const { mimeType, extension } = detectImageType(personBytes);
    const arrayBuffer = personBytes.buffer.slice(
      personBytes.byteOffset,
      personBytes.byteOffset + personBytes.byteLength,
    ) as ArrayBuffer;
    const formData = new FormData();
    formData.append(
      "file",
      new Blob([arrayBuffer], { type: mimeType }),
      `person.${extension}`,
    );

    const uploadResponse = await fetch(`${genlookBaseUrl}/images/upload`, {
      method: "POST",
      headers: {
        "x-api-key": apiKey,
      },
      body: formData,
      signal: AbortSignal.timeout(20_000),
    });

    if (!uploadResponse.ok) {
      const status = uploadResponse.status === 429 ? 429 : 502;
      return jsonResponse(
        {
          success: false,
          result_image_url: null,
          error:
            status === 429
              ? "Permintaan sedang padat. Tunggu sebentar lalu coba lagi."
              : "Gagal mengunggah foto diri ke layanan Try-On.",
        },
        status,
      );
    }

    const uploadData = (await uploadResponse.json()) as Record<string, unknown>;
    const imageId =
      typeof uploadData.imageId === "string"
        ? uploadData.imageId.trim()
        : typeof uploadData.id === "string"
        ? uploadData.id.trim()
        : "";

    if (!imageId) {
      return jsonResponse(
        {
          success: false,
          result_image_url: null,
          error: "Layanan Try-On tidak mengembalikan ID foto.",
        },
        502,
      );
    }

    // Langkah 2: Jalankan Virtual Try-On sinkron (/try-on/sync)
    const tryOnPayload = {
      products: [
        {
          externalId: slugifyGarmentId(garmentName),
          title: garmentName,
          description: `Traditional Central Javanese attire (${category}): ${garmentName}`,
          images: [
            {
              source: {
                url: garmentImageUrl,
              },
            },
          ],
        },
      ],
      person: {
        image: {
          source: {
            id: imageId,
          },
        },
      },
    };

    const tryOnResponse = await fetch(`${genlookBaseUrl}/try-on/sync`, {
      method: "POST",
      headers: {
        "x-api-key": apiKey,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify(tryOnPayload),
      signal: AbortSignal.timeout(50_000),
    });

    if (!tryOnResponse.ok) {
      const status = tryOnResponse.status === 429 ? 429 : 502;
      return jsonResponse(
        {
          success: false,
          result_image_url: null,
          error:
            status === 429
              ? "Permintaan sedang padat. Tunggu sebentar lalu coba lagi."
              : "Gagal memproses coba busana. Pastikan pose foto tampak depan dan jelas.",
        },
        status,
      );
    }

    const tryOnData = (await tryOnResponse.json()) as Record<string, unknown>;
    const resultUrl = extractResultImageUrl(tryOnData);
    if (!resultUrl) {
      return jsonResponse(
        {
          success: false,
          result_image_url: null,
          error: "Server tidak mengembalikan gambar hasil. Silakan coba lagi.",
        },
        502,
      );
    }

    return jsonResponse({
      success: true,
      result_image_url: resultUrl,
      error: null,
    });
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
