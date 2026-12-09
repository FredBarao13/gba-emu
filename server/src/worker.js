// Relé do link no Cloudflare Workers + Durable Objects (um objeto por sala, API de hibernação de WebSocket).
// As regras ficam em protocol.js; aqui só há a cola com a plataforma.
import { DurableObject } from "cloudflare:workers";
import { CLOSE, TokenBucket, decideJoin, isValidFrame, parseRoute, peerMessage, welcomeMessage } from "./protocol.js";

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === "/" || pathname === "/health") {
      return new Response("gbaemu-relay ok\n", { headers: { "content-type": "text/plain" } });
    }
    const route = parseRoute(request.url);
    if (!route.ok) return new Response(route.message, { status: route.status });
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("expected a WebSocket upgrade", { status: 426 });
    }
    return env.ROOM.get(env.ROOM.idFromName(route.code)).fetch(request);
  },
};

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.limits = new WeakMap(); // por conexão: limite de ritmo e "já fechei por erro" (zera se a sala hibernar: tudo bem)
    // "ping" -> "pong" sem acordar a sala e sem custo.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  async fetch(request) {
    const route = parseRoute(request.url);
    if (!route.ok) return new Response(route.message, { status: route.status });
    const { role } = route;
    const other = role === "host" ? "guest" : "host";

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    const peers = this.ctx.getWebSockets(other);
    const same = this.ctx.getWebSockets(role);
    const d = decideJoin(role, role === "host" ? same.length > 0 : peers.length > 0, role === "guest" ? same.length > 0 : peers.length > 0);
    if (!d.ok) {
      server.accept();
      server.close(d.code, d.reason);
      return new Response(null, { status: 101, webSocket: client });
    }

    this.ctx.acceptWebSocket(server, [role]);
    server.serializeAttachment({ role });
    server.send(welcomeMessage(role, d.peerPresent));
    for (const p of peers) p.send(peerMessage(true));
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, message) {
    let st = this.limits.get(ws);
    if (!st) {
      st = { bucket: new TokenBucket(), closing: false };
      this.limits.set(ws, st);
    }
    if (st.closing) return; // fechada por erro: o que ainda estava na fila não é repassado
    if (typeof message === "string") return; // "ping" nem chega aqui; outros textos são ignorados
    if (!isValidFrame(message)) {
      st.closing = true;
      ws.close(CLOSE.BAD_FRAME, "frames are 8 bytes");
      return;
    }
    if (!st.bucket.take()) {
      st.closing = true;
      ws.close(CLOSE.RATE_LIMIT, "too many messages");
      return;
    }
    const role = ws.deserializeAttachment()?.role;
    for (const peer of this.ctx.getWebSockets(role === "host" ? "guest" : "host")) peer.send(message);
  }

  async webSocketClose(ws, code) {
    try {
      // Códigos reservados (1005, 1006, 1015) não podem ser reenviados.
      ws.close(code >= 1000 && code <= 4999 && ![1005, 1006, 1015].includes(code) ? code : 1000, "bye");
    } catch {
      /* já fechado */
    }
    this.#left(ws);
  }

  async webSocketError(ws) {
    this.#left(ws);
  }

  #left(ws) {
    const role = ws.deserializeAttachment()?.role;
    if (role === "host") {
      for (const g of this.ctx.getWebSockets("guest")) {
        try {
          g.send(peerMessage(false));
          g.close(CLOSE.ROOM_CLOSED, "host left");
        } catch {
          /* já fechado */
        }
      }
    } else if (role === "guest") {
      for (const h of this.ctx.getWebSockets("host")) {
        if (h === ws) continue;
        try {
          h.send(peerMessage(false));
        } catch {
          /* já fechado */
        }
      }
    }
  }
}
