import test from "node:test";
import assert from "node:assert/strict";
import {
  ALPHABET,
  CLOSE,
  TokenBucket,
  decideJoin,
  formatCode,
  generateCode,
  isValidFrame,
  normalizeCode,
  parseRoute,
  peerMessage,
  welcomeMessage,
} from "../src/protocol.js";

test("alfabeto: 32 símbolos únicos, sem I L O U", () => {
  assert.equal(ALPHABET.length, 32);
  assert.equal(new Set(ALPHABET).size, 32);
  for (const c of "ILOU") assert.ok(!ALPHABET.includes(c));
});

test("normalizeCode: maiúsculas, hífen, espaço, O->0 e I/L->1", () => {
  assert.equal(normalizeCode("abcd-efgh"), "ABCDEFGH");
  assert.equal(normalizeCode(" ABCD EFGH "), "ABCDEFGH");
  assert.equal(normalizeCode("O1IL-0000"), "01110000");
  assert.equal(normalizeCode("ABCDEFG"), null); // curto
  assert.equal(normalizeCode("ABCDEFGHJ"), null); // longo
  assert.equal(normalizeCode("ABCDEFGU"), null); // U não existe
  assert.equal(normalizeCode("ABCDEFG!"), null);
  assert.equal(normalizeCode(null), null);
  assert.equal(normalizeCode(12345678), null);
});

test("generateCode: 8 símbolos válidos e distribuição uniforme", () => {
  let n = 0;
  const fake = (len) => Uint8Array.from({ length: len }, () => (n++ * 37) & 0xff);
  const code = generateCode(fake);
  assert.equal(code.length, 8);
  assert.equal(normalizeCode(code), code);
  const counts = new Map();
  for (let i = 0; i < 4000; i++) {
    const c = generateCode((len) => Uint8Array.from({ length: len }, () => Math.floor(Math.random() * 256)));
    for (const ch of c) counts.set(ch, (counts.get(ch) ?? 0) + 1);
  }
  assert.equal(counts.size, 32);
  const expected = (4000 * 8) / 32;
  for (const v of counts.values()) assert.ok(Math.abs(v - expected) < expected * 0.25, `contagem ${v} longe de ${expected}`);
});

test("formatCode", () => assert.equal(formatCode("ABCDEFGH"), "ABCD-EFGH"));

test("parseRoute: válidos", () => {
  assert.deepEqual(parseRoute("/v1/room/ABCDEFGH?role=host"), { ok: true, code: "ABCDEFGH", role: "host" });
  assert.deepEqual(parseRoute("/v1/room/abcd-efgh?role=guest"), { ok: true, code: "ABCDEFGH", role: "guest" });
  assert.deepEqual(parseRoute("https://x.example/v1/room/ABCD%2DEFGH?role=host&x=1"), { ok: true, code: "ABCDEFGH", role: "host" });
});

test("parseRoute: inválidos", () => {
  assert.equal(parseRoute("/").status, 404);
  assert.equal(parseRoute("/v2/room/ABCDEFGH?role=host").status, 404);
  assert.equal(parseRoute("/v1/room/ABCDEFGH/extra?role=host").status, 404);
  assert.equal(parseRoute("/v1/room/ABC?role=host").status, 400);
  assert.equal(parseRoute("/v1/room/ABCDEFGH").status, 400);
  assert.equal(parseRoute("/v1/room/ABCDEFGH?role=admin").status, 400);
  assert.equal(parseRoute("/v1/room/%E0%A4%A?role=host").status, 400);
});

test("decideJoin: matriz completa", () => {
  assert.deepEqual(decideJoin("host", false, false), { ok: true, peerPresent: false });
  assert.deepEqual(decideJoin("host", true, false), { ok: false, code: CLOSE.TAKEN, reason: "room code already in use" });
  assert.deepEqual(decideJoin("guest", true, false), { ok: true, peerPresent: true });
  assert.equal(decideJoin("guest", false, false).code, CLOSE.NOT_FOUND);
  assert.equal(decideJoin("guest", true, true).code, CLOSE.TAKEN);
  assert.equal(decideJoin("nobody", false, false).code, CLOSE.BAD_REQUEST);
});

test("mensagens de controle", () => {
  assert.deepEqual(JSON.parse(welcomeMessage("host", false)), { t: "welcome", v: 1, role: 0, peer: false });
  assert.deepEqual(JSON.parse(welcomeMessage("guest", true)), { t: "welcome", v: 1, role: 1, peer: true });
  assert.deepEqual(JSON.parse(peerMessage(true)), { t: "peer", present: true });
  assert.deepEqual(JSON.parse(peerMessage(false)), { t: "peer", present: false });
});

test("isValidFrame: só 8 bytes binários", () => {
  assert.ok(isValidFrame(new Uint8Array(8)));
  assert.ok(isValidFrame(new ArrayBuffer(8)));
  assert.ok(isValidFrame(Buffer.alloc(8)));
  assert.ok(!isValidFrame(new Uint8Array(7)));
  assert.ok(!isValidFrame(new Uint8Array(9)));
  assert.ok(!isValidFrame("12345678"));
  assert.ok(!isValidFrame(null));
});

test("TokenBucket: rajada, limite e reposição", () => {
  const b = new TokenBucket(200, 400, 0);
  for (let i = 0; i < 400; i++) assert.ok(b.take(0), `ficha ${i}`);
  assert.ok(!b.take(0), "401ª na mesma hora é recusada");
  assert.ok(!b.take(2), "2 ms repõem menos de 1 ficha");
  for (let i = 0; i < 100; i++) assert.ok(b.take(502), `reposta ${i}`); // 500 ms = 100 fichas
  assert.ok(!b.take(502));
  // o ritmo do jogo (60/s) nunca esgota o balde, nem durante muito tempo
  const g = new TokenBucket(200, 400, 0);
  for (let i = 0; i < 60 * 600; i++) assert.ok(g.take(i * (1000 / 60)), `60 Hz, mensagem ${i}`);
  // voltar no tempo (relógio) não dá fichas extras
  const r = new TokenBucket(200, 400, 1000);
  for (let i = 0; i < 400; i++) r.take(1000);
  assert.ok(!r.take(500));
});
