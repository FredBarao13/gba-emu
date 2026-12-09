// Testes de conformidade do relé. Rodam contra o servidor Node (padrão) ou contra qualquer relé já no ar:
//   RELAY_URL=ws://127.0.0.1:8787 npm test            (por exemplo `wrangler dev`)
import test, { after, before } from "node:test";
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import WebSocket from "ws";
import { generateCode, formatCode, CLOSE } from "../src/protocol.js";

let base;
let local = null;
before(async () => {
  if (process.env.RELAY_URL) {
    base = process.env.RELAY_URL.replace(/\/$/, "");
  } else {
    const { startServer } = await import("../node/server.mjs");
    local = await startServer({ port: 0 });
    base = `ws://127.0.0.1:${local.port}`;
  }
});
after(async () => {
  if (local) await local.close();
});

const newCode = () => generateCode((n) => randomBytes(n));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** Cliente de teste: guarda tudo o que chega e deixa esperar por coisas. */
class Client {
  constructor(code, role, query = "") {
    this.messages = []; // { text } | { bin: Buffer }
    this.closeInfo = null;
    this.httpStatus = null;
    this.waiters = [];
    this.ws = new WebSocket(`${base}/v1/room/${encodeURIComponent(code)}?role=${role}${query}`);
    this.ws.on("message", (data, isBinary) => {
      this.messages.push(isBinary ? { bin: Buffer.from(data) } : { text: data.toString() });
      this.#wake();
    });
    this.ws.on("close", (code, reason) => {
      this.closeInfo ??= { code, reason: reason.toString() };
      this.#wake();
    });
    // Os apps (OkHttp onClosing, URLSession didCloseWith) já agem quando o quadro de fechamento CHEGA, sem esperar o TCP cair.
    // O `ws` só avisa depois do TCP, então o teste observa o quadro pelo receptor interno.
    this.ws.on("open", () => {
      this.ws._receiver?.on("conclude", (code, reason) => {
        this.closeInfo ??= { code, reason: reason.toString() };
        this.#wake();
      });
    });
    this.ws.on("unexpected-response", (_req, res) => {
      this.httpStatus = res.statusCode;
      res.resume();
      this.#wake();
    });
    this.ws.on("error", () => this.#wake());
  }
  #wake() {
    for (const w of this.waiters.splice(0)) w();
  }
  async until(pred, what, ms = 3000) {
    const end = Date.now() + ms;
    while (!pred()) {
      const left = end - Date.now();
      if (left <= 0) assert.fail(`tempo esgotado esperando ${what}`);
      await new Promise((r) => {
        this.waiters.push(r);
        setTimeout(r, Math.min(left, 50));
      });
    }
  }
  texts() {
    return this.messages.filter((m) => m.text !== undefined).map((m) => m.text);
  }
  bins() {
    return this.messages.filter((m) => m.bin).map((m) => m.bin);
  }
  json() {
    return this.texts().filter((t) => t.startsWith("{")).map((t) => JSON.parse(t));
  }
  async nextJson(index = 0) {
    await this.until(() => this.json().length > index, `mensagem de controle #${index}`);
    return this.json()[index];
  }
  async waitBins(n, ms) {
    await this.until(() => this.bins().length >= n, `${n} quadros binários (chegaram ${this.bins().length})`, ms);
  }
  async waitClose() {
    await this.until(() => this.closeInfo !== null, "fechamento");
    return this.closeInfo;
  }
  send(data) {
    this.ws.send(data);
  }
  close() {
    this.ws.close();
  }
}

async function pair() {
  const code = newCode();
  const host = new Client(code, "host");
  const welcomeH = await host.nextJson(0);
  assert.deepEqual(welcomeH, { t: "welcome", v: 1, role: 0, peer: false });
  const guest = new Client(code, "guest");
  const welcomeG = await guest.nextJson(0);
  assert.deepEqual(welcomeG, { t: "welcome", v: 1, role: 1, peer: true });
  assert.deepEqual(await host.nextJson(1), { t: "peer", present: true });
  return { code, host, guest };
}

const frame = (n) => {
  const b = Buffer.alloc(8);
  b.writeUInt32LE(n >>> 0, 0);
  b.writeUInt32LE((n * 2654435761) >>> 0, 4);
  return b;
};

test("host cria a sala e recebe welcome com papel 0", async () => {
  const host = new Client(newCode(), "host");
  assert.deepEqual(await host.nextJson(0), { t: "welcome", v: 1, role: 0, peer: false });
  host.close();
});

test("guest entra: welcome com papel 1 e o host é avisado", async () => {
  const { host, guest } = await pair();
  host.close();
  guest.close();
});

test("quadros binários vão e voltam sem alteração, na ordem", async () => {
  const { host, guest } = await pair();
  const N = 300; // abaixo da rajada permitida (400)
  for (let i = 0; i < N; i++) host.send(frame(i));
  await guest.waitBins(N);
  for (let i = 0; i < N; i++) assert.ok(guest.bins()[i].equals(frame(i)), `quadro ${i} do host`);
  for (let i = 0; i < 300; i++) guest.send(frame(1000 + i));
  await host.waitBins(300);
  for (let i = 0; i < 300; i++) assert.ok(host.bins()[i].equals(frame(1000 + i)), `quadro ${i} do guest`);
  assert.equal(host.bins().length, 300);
  assert.equal(guest.bins().length, N);
  host.close();
  guest.close();
});

test("quadros enviados sem ninguém do outro lado são descartados (não ficam guardados)", async () => {
  const code = newCode();
  const host = new Client(code, "host");
  await host.nextJson(0);
  for (let i = 0; i < 5; i++) host.send(frame(i));
  await sleep(100);
  const guest = new Client(code, "guest");
  await guest.nextJson(0);
  await sleep(150);
  assert.equal(guest.bins().length, 0, "o guest não pode receber o que foi mandado antes de entrar");
  host.close();
  guest.close();
});

test("ping de texto vira pong", async () => {
  const host = new Client(newCode(), "host");
  await host.nextJson(0);
  host.send("ping");
  await host.until(() => host.texts().includes("pong"), "pong");
  host.close();
});

test("outros textos do cliente são ignorados", async () => {
  const { host, guest } = await pair();
  host.send("oi");
  host.send('{"t":"peer","present":false}');
  await sleep(100);
  assert.equal(guest.texts().length, 1, "o guest só tem o próprio welcome");
  assert.equal(host.closeInfo, null);
  host.close();
  guest.close();
});

test("quadro com tamanho errado fecha com 4413", async () => {
  for (const len of [0, 1, 7, 9, 16]) {
    const { host, guest } = await pair();
    host.send(Buffer.alloc(len, 1));
    assert.equal((await host.waitClose()).code, CLOSE.BAD_FRAME, `tamanho ${len}`);
    guest.close();
  }
});

test("guest numa sala que não existe: 4404", async () => {
  const guest = new Client(newCode(), "guest");
  assert.equal((await guest.waitClose()).code, CLOSE.NOT_FOUND);
});

test("segundo host com o mesmo código: 4409, e o primeiro continua", async () => {
  const { code, host, guest } = await pair();
  const intruder = new Client(code, "host");
  assert.equal((await intruder.waitClose()).code, CLOSE.TAKEN);
  host.send(frame(7));
  await guest.waitBins(1);
  host.close();
  guest.close();
});

test("terceiro a entrar na sala cheia: 4409, os dois primeiros continuam", async () => {
  const { code, host, guest } = await pair();
  const third = new Client(code, "guest");
  assert.equal((await third.waitClose()).code, CLOSE.TAKEN);
  guest.send(frame(9));
  await host.waitBins(1);
  host.close();
  guest.close();
});

test("guest sai: o host é avisado, a sala continua e outro guest pode entrar", async () => {
  const { code, host, guest } = await pair();
  guest.close();
  assert.deepEqual(await host.nextJson(2), { t: "peer", present: false });
  const guest2 = new Client(code, "guest");
  assert.deepEqual(await guest2.nextJson(0), { t: "welcome", v: 1, role: 1, peer: true });
  assert.deepEqual(await host.nextJson(3), { t: "peer", present: true });
  host.send(frame(1));
  await guest2.waitBins(1);
  host.close();
  guest2.close();
});

test("host sai: o guest é desconectado com 4410 e o código pode ser reaproveitado", async () => {
  const { code, host, guest } = await pair();
  host.close();
  assert.equal((await guest.waitClose()).code, CLOSE.ROOM_CLOSED);
  assert.deepEqual(guest.json().at(-1), { t: "peer", present: false }, "o guest é avisado antes de ser desconectado");
  await sleep(100);
  const host2 = new Client(code, "host");
  assert.deepEqual(await host2.nextJson(0), { t: "welcome", v: 1, role: 0, peer: false });
  host2.close();
});

test("códigos em maiúsculas/minúsculas/com hífen levam à mesma sala", async () => {
  const code = newCode();
  const host = new Client(formatCode(code).toLowerCase(), "host");
  await host.nextJson(0);
  const guest = new Client(code, "guest");
  assert.equal((await guest.nextJson(0)).peer, true);
  host.close();
  guest.close();
});

test("salas diferentes não se enxergam", async () => {
  const a = await pair();
  const b = await pair();
  a.host.send(frame(1));
  await a.guest.waitBins(1);
  await sleep(100);
  assert.equal(b.guest.bins().length, 0);
  assert.equal(b.host.bins().length, 0);
  for (const c of [a.host, a.guest, b.host, b.guest]) c.close();
});

test("pedidos inválidos não viram WebSocket (HTTP 400/404)", async () => {
  const bad = [
    ["ABC", "host", 400],
    [newCode(), "admin", 400],
  ];
  for (const [code, role, status] of bad) {
    const c = new Client(code, role);
    await c.until(() => c.httpStatus !== null, "resposta HTTP");
    assert.equal(c.httpStatus, status, `${code}/${role}`);
  }
  const wrongPath = new WebSocket(`${base}/v2/room/${newCode()}?role=host`);
  const status = await new Promise((resolve) => {
    wrongPath.on("unexpected-response", (_r, res) => resolve(res.statusCode));
    wrongPath.on("error", () => {});
  });
  assert.equal(status, 404);
});

test("pedidos HTTP comuns: /health responde, rota válida sem Upgrade pede WebSocket, o resto é 404/400", async () => {
  const http = base.replace(/^ws/, "http");
  const health = await fetch(`${http}/health`);
  assert.equal(health.status, 200);
  assert.match(await health.text(), /gbaemu-relay ok/);
  assert.equal((await fetch(`${http}/v1/room/${newCode()}?role=host`)).status, 426);
  assert.equal((await fetch(`${http}/nope`)).status, 404);
  assert.equal((await fetch(`${http}/v1/room/ABC?role=host`)).status, 400);
});

test("rajada acima do limite: 4429; ritmo normal do jogo passa", async () => {
  const { host, guest } = await pair();
  const t0 = Date.now();
  for (let i = 0; i < 700; i++) host.send(frame(i));
  assert.equal((await host.waitClose()).code, CLOSE.RATE_LIMIT);
  // chega no máximo a rajada (400) mais o que o ritmo (200/s) repôs enquanto o servidor processava
  const bound = 400 + Math.ceil((200 * (Date.now() - t0)) / 1000) + 2;
  await sleep(100);
  assert.ok(guest.bins().length <= bound, `chegaram ${guest.bins().length} quadros, o limite era ${bound}`);
  assert.ok(guest.bins().length < 700, "o excesso não passa");
  guest.close();

  const p = await pair();
  for (let i = 0; i < 120; i++) {
    p.host.send(frame(i));
    p.guest.send(frame(i));
    await sleep(1000 / 60);
  }
  await p.guest.waitBins(120);
  await p.host.waitBins(120);
  assert.equal(p.host.closeInfo, null);
  assert.equal(p.guest.closeInfo, null);
  p.host.close();
  p.guest.close();
});

test("atraso do relé a 60 mensagens por segundo (ida e volta)", async () => {
  const { host, guest } = await pair();
  guest.ws.on("message", (data, isBinary) => {
    if (isBinary) guest.ws.send(data); // eco
  });
  const rtts = [];
  for (let i = 0; i < 120; i++) {
    const t0 = process.hrtime.bigint();
    host.send(frame(i));
    await host.until(() => host.bins().length > i, `eco ${i}`);
    rtts.push(Number(process.hrtime.bigint() - t0) / 1e6);
    await sleep(1000 / 60);
  }
  rtts.sort((a, b) => a - b);
  const p50 = rtts[60];
  const p95 = rtts[Math.floor(rtts.length * 0.95)];
  console.log(`  ida e volta pelo relé: p50 ${p50.toFixed(2)} ms, p95 ${p95.toFixed(2)} ms, máx ${rtts.at(-1).toFixed(2)} ms`);
  const limit = Number(process.env.RELAY_MAX_RTT_MS ?? 100);
  assert.ok(p95 < limit, `p95 ${p95} ms >= ${limit} ms`);
  host.close();
  guest.close();
});

test("muitas salas ao mesmo tempo, cada uma isolada", async () => {
  const rooms = await Promise.all(Array.from({ length: 40 }, () => pair()));
  rooms.forEach((r, i) => r.host.send(frame(i)));
  for (const [i, r] of rooms.entries()) {
    await r.guest.waitBins(1);
    assert.ok(r.guest.bins()[0].equals(frame(i)), `sala ${i}`);
    assert.equal(r.guest.bins().length, 1);
  }
  for (const r of rooms) {
    r.host.close();
    r.guest.close();
  }
});
