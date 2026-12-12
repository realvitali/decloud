// Anonymous install counter. Stores aggregate counts only.
// Does not read request headers, the client IP, the URL, or hostnames.

const MAX_BODY = 256;
const OS = new Set(["linux", "macos", "wsl", "windows"]);
const ARCH = new Set([
  "x86_64",
  "aarch64",
  "arm64",
  "armv7l",
  "armv6l",
  "i686",
  "i386",
  "riscv64",
  "ppc64le",
  "s390x",
]);
const STATUS = new Set(["success", "fail"]);
const VERSION = /^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$/;
const FIELDS = ["os", "arch", "version", "status"];

export function normalizeArch(arch) {
  return arch === "arm64" ? "aarch64" : arch;
}

export function validateInstallPayload(body) {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return null;
  }
  const keys = Object.keys(body);
  if (keys.length !== FIELDS.length) return null;
  for (const field of FIELDS) {
    if (!Object.hasOwn(body, field)) return null;
    if (typeof body[field] !== "string") return null;
  }
  if (!OS.has(body.os)) return null;
  if (!ARCH.has(body.arch)) return null;
  if (!VERSION.test(body.version)) return null;
  if (!STATUS.has(body.status)) return null;
  return {
    os: body.os,
    arch: normalizeArch(body.arch),
    version: body.version,
    status: body.status,
  };
}

export function counterKeys(payload) {
  const { os, arch, version, status } = payload;
  return [
    `status:${status}`,
    `os:${os}:${status}`,
    `arch:${arch}:${status}`,
    `version:${version}:${status}`,
  ];
}

async function readLimited(request) {
  if (!request.body) return { error: 400 };
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > MAX_BODY) {
        try {
          await reader.cancel();
        } catch {
          // The response is still a rejection. The body is not stored.
        }
        return { error: 413 };
      }
      chunks.push(value);
    }
  } catch {
    return { error: 400 };
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return { text: new TextDecoder("utf-8", { fatal: true }).decode(bytes) };
  } catch {
    return { error: 400 };
  }
}

async function bumpCount(kv, key) {
  const raw = await kv.get(key);
  let n = 0;
  if (typeof raw === "string" && /^[0-9]{1,15}$/.test(raw)) {
    n = Number(raw);
  }
  if (!Number.isSafeInteger(n) || n < 0) n = 0;
  await kv.put(key, String(n + 1));
}

export async function handleInstallCount(request, env) {
  if (!request || request.method !== "POST") {
    return new Response("method not allowed", { status: 405 });
  }
  const read = await readLimited(request);
  if (read.error) {
    const message = read.error === 413 ? "payload too large" : "invalid payload";
    return new Response(message, { status: read.error });
  }
  let parsed;
  try {
    parsed = JSON.parse(read.text);
  } catch {
    return new Response("invalid payload", { status: 400 });
  }
  const payload = validateInstallPayload(parsed);
  if (!payload) {
    return new Response("invalid payload", { status: 400 });
  }
  const kv = env && env.INSTALL_COUNTS;
  if (!kv) {
    return new Response("counter unavailable", { status: 500 });
  }
  try {
    for (const key of counterKeys(payload)) {
      await bumpCount(kv, key);
    }
  } catch {
    return new Response("counter unavailable", { status: 500 });
  }
  return new Response(null, { status: 204 });
}

export default {
  async fetch(request, env) {
    try {
      return await handleInstallCount(request, env);
    } catch {
      return new Response("counter unavailable", { status: 500 });
    }
  },
};
