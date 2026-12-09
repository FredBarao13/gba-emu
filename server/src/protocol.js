// Regras do relé do link (docs/PROTOCOLO-LINK.md, seção 4), sem depender de nenhuma plataforma:
// o mesmo código roda no Cloudflare Workers (src/worker.js) e em Node (node/server.mjs).

export const PROTOCOL_VERSION = 1;

/** Crockford base32: 32 símbolos, sem I, L, O, U. */
export const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
export const CODE_LENGTH = 8;
/** Toda mensagem do link tem exatamente 8 bytes. */
export const FRAME_LENGTH = 8;

export const CLOSE = Object.freeze({
  BAD_REQUEST: 4400,
  NOT_FOUND: 4404,
  TAKEN: 4409,
  ROOM_CLOSED: 4410,
  BAD_FRAME: 4413,
  RATE_LIMIT: 4429,
});

/** O jogo usa ~60 mensagens por segundo em cada sentido. */
export const RATE = Object.freeze({ perSecond: 200, burst: 400 });

/** "abcd-efgh" -> "ABCDEFGH"; null se não for um código válido. */
export function normalizeCode(input) {
  if (typeof input !== "string") return null;
  const s = input.toUpperCase().replace(/[-\s]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");
  if (s.length !== CODE_LENGTH) return null;
  for (const ch of s) {
    if (!ALPHABET.includes(ch)) return null;
  }
  return s;
}

export function formatCode(code) {
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

/** `randomBytes(n)` precisa devolver n bytes de um gerador seguro. 32 símbolos: `& 31` é uniforme. */
export function generateCode(randomBytes) {
  const b = randomBytes(CODE_LENGTH);
  let s = "";
  for (let i = 0; i < CODE_LENGTH; i++) s += ALPHABET[b[i] & 31];
  return s;
}

/**
 * Lê /v1/room/<codigo>?role=host|guest.
 * Devolve { ok: true, code, role } ou { ok: false, status, message } (resposta HTTP antes do WebSocket).
 */
export function parseRoute(urlString) {
  let url;
  try {
    url = new URL(urlString, "http://relay.invalid");
  } catch {
    return { ok: false, status: 400, message: "bad url" };
  }
  const m = /^\/v1\/room\/([^/]+)$/.exec(url.pathname);
  if (!m) return { ok: false, status: 404, message: "not found" };
  let raw;
  try {
    raw = decodeURIComponent(m[1]);
  } catch {
    return { ok: false, status: 400, message: "bad room code" };
  }
  const code = normalizeCode(raw);
  if (!code) return { ok: false, status: 400, message: "bad room code" };
  const role = url.searchParams.get("role");
  if (role !== "host" && role !== "guest") return { ok: false, status: 400, message: "role must be host or guest" };
  return { ok: true, code, role };
}

/**
 * Quem pode entrar. Devolve { ok: true, peerPresent } ou { ok: false, code, reason } (fechamento do WebSocket).
 */
export function decideJoin(role, hostPresent, guestPresent) {
  if (role === "host") {
    if (hostPresent) return { ok: false, code: CLOSE.TAKEN, reason: "room code already in use" };
    return { ok: true, peerPresent: guestPresent };
  }
  if (role === "guest") {
    if (!hostPresent) return { ok: false, code: CLOSE.NOT_FOUND, reason: "room not found" };
    if (guestPresent) return { ok: false, code: CLOSE.TAKEN, reason: "room is full" };
    return { ok: true, peerPresent: true };
  }
  return { ok: false, code: CLOSE.BAD_REQUEST, reason: "bad role" };
}

export function welcomeMessage(role, peerPresent) {
  return JSON.stringify({ t: "welcome", v: PROTOCOL_VERSION, role: role === "host" ? 0 : 1, peer: !!peerPresent });
}

export function peerMessage(present) {
  return JSON.stringify({ t: "peer", present: !!present });
}

/** Aceita ArrayBuffer, Buffer ou qualquer vista de bytes. */
export function isValidFrame(data) {
  return data != null && typeof data !== "string" && data.byteLength === FRAME_LENGTH;
}

/** Balde de fichas: `perSecond` fichas por segundo, até `burst` guardadas. */
export class TokenBucket {
  constructor(perSecond = RATE.perSecond, burst = RATE.burst, nowMs = Date.now()) {
    this.perSecond = perSecond;
    this.burst = burst;
    this.tokens = burst;
    this.last = nowMs;
  }
  take(nowMs = Date.now()) {
    const dt = Math.max(0, nowMs - this.last);
    this.last = nowMs;
    this.tokens = Math.min(this.burst, this.tokens + (dt * this.perSecond) / 1000);
    if (this.tokens < 1) return false;
    this.tokens -= 1;
    return true;
  }
}
