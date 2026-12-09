// Relé do link em Node (para hospedar por conta própria e para os testes).
// Uso: node node/server.mjs [porta]      (ou PORT=8787)
import http from "node:http";
import { pathToFileURL } from "node:url";
import { WebSocketServer } from "ws";
import {
  CLOSE,
  TokenBucket,
  decideJoin,
  isValidFrame,
  parseRoute,
  peerMessage,
  welcomeMessage,
} from "../src/protocol.js";

export function startServer({ port = 0, host = "127.0.0.1" } = {}) {
  /** código -> { host, guest } */
  const rooms = new Map();
  const wss = new WebSocketServer({ noServer: true, maxPayload: 64 });

  const server = http.createServer((req, res) => {
    if (req.url === "/" || req.url === "/health") {
      res.writeHead(200, { "content-type": "text/plain" });
      res.end("gbaemu-relay ok\n");
      return;
    }
    const route = parseRoute(req.url);
    res.writeHead(route.ok ? 426 : route.status, { "content-type": "text/plain" });
    res.end(route.ok ? "expected a WebSocket upgrade\n" : `${route.message}\n`);
  });

  server.on("upgrade", (req, socket, head) => {
    const route = parseRoute(req.url);
    if (!route.ok) {
      socket.write(`HTTP/1.1 ${route.status} ${route.message}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
      socket.destroy();
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => join(ws, route));
  });

  function join(ws, { code, role }) {
    const room = rooms.get(code) ?? { host: null, guest: null };
    const d = decideJoin(role, !!room.host, !!room.guest);
    if (!d.ok) {
      ws.close(d.code, d.reason);
      return;
    }
    room[role] = ws;
    rooms.set(code, room);
    const other = role === "host" ? "guest" : "host";
    const bucket = new TokenBucket();
    let closing = false; // depois de fechar por erro, o que ainda estava na fila não é repassado
    ws.send(welcomeMessage(role, d.peerPresent));
    if (room[other]) room[other].send(peerMessage(true));

    ws.on("message", (data, isBinary) => {
      if (closing) return;
      if (!isBinary) {
        if (data.toString() === "ping") ws.send("pong");
        return; // qualquer outro texto é ignorado
      }
      if (!isValidFrame(data)) {
        closing = true;
        ws.close(CLOSE.BAD_FRAME, "frames are 8 bytes");
        return;
      }
      if (!bucket.take()) {
        closing = true;
        ws.close(CLOSE.RATE_LIMIT, "too many messages");
        return;
      }
      const peer = room[other];
      if (peer && peer.readyState === peer.OPEN) peer.send(data, { binary: true });
    });

    const leave = () => {
      if (room[role] !== ws) return;
      room[role] = null;
      if (role === "host") {
        if (room.guest) {
          room.guest.send(peerMessage(false));
          room.guest.close(CLOSE.ROOM_CLOSED, "host left");
        }
        rooms.delete(code);
      } else if (room.host) {
        room.host.send(peerMessage(false));
      }
    };
    ws.on("close", leave);
    ws.on("error", leave);
  }

  return new Promise((resolve) => {
    server.listen(port, host, () => {
      resolve({
        port: server.address().port,
        roomCount: () => rooms.size,
        close: () =>
          new Promise((done) => {
            for (const c of wss.clients) c.terminate();
            server.close(() => done());
          }),
      });
    });
  });
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const port = Number(process.argv[2] ?? process.env.PORT ?? 8787);
  const s = await startServer({ port, host: process.env.HOST ?? "0.0.0.0" });
  console.log(`gbaemu-relay ouvindo na porta ${s.port}`);
}
