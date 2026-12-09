# Relé do link (servidor)

Pequeno servidor que liga dois aparelhos pela internet para o **link online** do GBA Emu (iOS ⇄ Android, iOS ⇄ iOS, Android ⇄ Android).
Cada partida usa uma **sala com código** (`ABCD-EFGH`): quem cria a sala é o jogador 1, quem digita o código entra como jogador 2.
O servidor **só repassa bytes**: não tem conta, não guarda nada em disco e não entende o jogo.

> Só o link **pela internet** precisa deste servidor. No **mesmo Wi-Fi** os aparelhos se ligam direto, sem servidor nenhum (lote H5).

O formato das mensagens, os códigos de erro e as medições com latência simulada estão em [`../docs/PROTOCOLO-LINK.md`](../docs/PROTOCOLO-LINK.md).

## O que tem aqui

| Arquivo | Para quê |
|---------|----------|
| `src/protocol.js` | as regras (código da sala, quem pode entrar, limite de ritmo, mensagens); iguais nas duas versões do servidor |
| `src/worker.js` | versão **Cloudflare Workers + Durable Objects** (a que vai ao ar; plano gratuito) |
| `node/server.mjs` | versão **Node** (para hospedar por conta própria e para os testes) |
| `test/protocol.test.mjs` | testes das regras |
| `test/conformance.test.mjs` | testes de comportamento: rodam contra qualquer um dos dois servidores, local ou publicado |
| `wrangler.toml` | configuração da Cloudflare |

## Testar no seu computador

Precisa de Node 22 ou mais novo.

```bash
cd server
npm ci
npm test                      # regras + servidor Node (29 testes)

# O mesmo teste de comportamento contra o Worker, rodando localmente no workerd (19 testes):
npx wrangler dev --local --port 8787 &
RELAY_URL=ws://127.0.0.1:8787 node --test --test-reporter=spec test/conformance.test.mjs
```

O GitHub também roda tudo isso sozinho a cada mudança em `server/` (workflow **Testar relé do link**).

## Hospedar por conta própria (Node)

```bash
cd server
npm ci --omit=dev
PORT=8787 npm start           # escuta em 0.0.0.0:8787
```

Coloque na frente um proxy com HTTPS (Caddy, nginx, Cloudflare Tunnel…): os apps usam `wss://`.

## Publicar na Cloudflare (plano gratuito, sem cartão)

Faça uma vez; depois qualquer mudança no servidor se publica com um clique. Os nomes dos menus da Cloudflare mudam de vez em quando; se algo não bater, a ideia é a mesma.

1. **Conta**: crie uma conta grátis em <https://dash.cloudflare.com/sign-up>.
2. **Subdomínio**: no painel, abra **Workers & Pages**. Na primeira vez ele pede para escolher um subdomínio (`seunome.workers.dev`); é o endereço público do relé.
3. **Token de API**: no painel, **Account API tokens** > **Create Token** > em *Permission policies* escolha **Edit Cloudflare Workers** e limite o token à sua conta. Copie o token (ele só aparece uma vez).
4. **Account ID**: aparece no painel (barra lateral de **Workers & Pages**, ou em *Find account and zone IDs* na documentação da Cloudflare).
5. **GitHub**: no repositório, **Settings > Secrets and variables > Actions > New repository secret** e crie dois segredos:
   `CLOUDFLARE_API_TOKEN` (o token) e `CLOUDFLARE_ACCOUNT_ID` (o ID).
   *Nunca cole o token em chat, issue ou arquivo do repositório.*
6. **Publicar**: aba **Actions > Publicar relé do link > Run workflow**. O workflow roda os testes, publica, **testa o endereço no ar** e mostra no resumo o endereço
   para os apps, no formato `wss://gbaemu-relay.seunome.workers.dev`.
7. Os apps usam esse endereço (campo nas configurações do link, lote H5).

### Limites do plano gratuito

Conferidos na documentação da Cloudflare (dez/2026): 100.000 requisições e 13.000 GB-s de duração por dia; só Durable Objects com armazenamento SQLite (é o que o `wrangler.toml` usa).
Cada 20 mensagens recebidas contam como 1 requisição; os `ping` não contam. O link usa ~120 mensagens por segundo, então o limite equivale a **~4,5 horas por dia de link ligado,
somando todas as salas**. Passou disso, o relé falha até 00:00 UTC (21:00 em Brasília) e volta sozinho. Para uso de amigos, sobra; se um dia faltar, o plano pago
(a partir de US$ 5/mês) aumenta muito esse teto, ou o servidor Node roda em qualquer lugar.

## Segurança e privacidade

* O código da sala (40 bits, gerado no aparelho de quem cria) é o único segredo; a sala aceita só 2 pessoas e some quando o criador sai.
* Cada conexão tem limite de ritmo (200 mensagens/s, rajada de 400; o jogo usa ~60/s) e só aceita mensagens de exatamente 8 bytes.
* O servidor vê o IP de cada aparelho (como qualquer servidor) e o código da sala; o conteúdo repassado são palavras de 16 bits do cabo link e não é registrado.
* Tráfego protegido por TLS (`wss://`); não há criptografia ponta a ponta além disso.
