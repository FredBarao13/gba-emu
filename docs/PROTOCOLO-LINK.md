# Protocolo do link (cabo link pela rede)

Este documento é o contrato entre as três pontas do link: o núcleo C (`core/Bridge/gbab_netlink.c`), os apps (iOS e Android) e o servidor-relé (`server/`).
Quem implementar um app novo ou outro servidor precisa só disto.

## 1. Camadas

```
 jogo (GBA)  ⇄  mGBA  ⇄  gbab_netlink  ⇄  transporte  ⇄  gbab_netlink  ⇄  mGBA  ⇄  jogo (GBA)
                        (mensagens de 8 bytes)   │
                                                 ├─ Wi-Fi local: TCP direto (sem servidor)
                                                 ├─ Internet: WebSocket via relé (por código de sala)
                                                 └─ iOS ↔ iOS: MultipeerConnectivity (já existe)
```

O núcleo não sabe qual é o transporte: ele entrega mensagens de 8 bytes para um callback `send` e recebe as do outro lado em
`gbab_link_net_receive`. O transporte só precisa entregar **todas** as mensagens, **inteiras** e **em ordem** (TCP e WebSocket já garantem isso).

## 2. Mensagens do link (8 bytes, little endian)

| Byte | Campo | Conteúdo |
|------|-------|----------|
| 0 | `type` | 1 HELLO, 2 MODE, 3 REQ, 4 RESP, 5 BYE |
| 1 | `aux` | depende do tipo (abaixo) |
| 2–3 | `data` | u16 |
| 4–7 | `seq` | u32 |

| Tipo | Sentido | `aux` | `data` | `seq` |
|------|---------|-------|--------|-------|
| HELLO | os dois | papel de quem envia (0 = master, 1 = slave) | versão do protocolo (**1**) | 0 |
| MODE | os dois | modo do SIO de quem envia (0xFF = desconhecido) | 0 | 0 |
| REQ | master → slave | 0 | palavra que o master está enviando (SIOMLT_SEND) | nº da transferência (1, 2, 3…) |
| RESP | slave → master | 0 = ok, 1 = slave fora do modo multi-play | palavra do slave | repete o `seq` do REQ respondido |
| BYE | os dois | 0 | 0 | 0 |

* O dono da sala (host) é sempre o **master** (jogador 1) e quem entra (guest) é o **slave** (jogador 2).
* `seq = 0` significa "desconhecido" (pares mais antigos): tudo funciona igual, só sem a medição de latência e sem a detecção de requisições descartadas.
* A versão no HELLO só muda quando o formato acima mudar. Versões diferentes ou dois papéis iguais derrubam o link na hora (status `LOST`).

### Comportamento (o que o núcleo garante)

* O master **nunca trava a emulação**: cada transferência espera pela resposta do slave até `waitMs` (padrão 8 ms, 0–100). Se ela não chegar, a transferência
  termina com 0xFFFF ("slave em silêncio") e a resposta, quando chegar, é entregue na transferência seguinte.
* Cada palavra do outro lado é entregue **uma vez só e em ordem**. A rede pode atrasar, nunca duplica nem troca a ordem.
* Se o ping medido for maior que `waitMs`, o master nem espera (a resposta não chegaria a tempo mesmo): não bloqueia o jogo à toa.
* As duas filas (requisições no slave, respostas no master) guardam **64** entradas (~1 s de transferências a 60 por segundo). Passou disso, a mais antiga é
  descartada **e contada** (`dropped` em `gbab_link_net_stats`). Nesse ponto o protocolo do próprio jogo já se perdeu.
* Sem nenhuma resposta por 1,5 s o link é marcado como perdido (o jogo continua rodando normalmente).
* `gbab_link_net_stats` devolve, para a interface: transferências, respostas, perdas, silêncios, ping (RTT) suavizado e atraso atual em transferências.

### Modos de sincronia (escolha do app)

| Modo | `waitMs` | Efeito |
|------|----------|--------|
| Rápido (padrão) | 8 | O jogo nunca desacelera. Com ping alto o jogo vê a palavra do outro lado com atraso de ~1 ping. |
| Preciso | até 100 | O master espera a resposta (se o ping for menor que o tempo escolhido), como um cabo de verdade. Em troca, cada transferência custa ~1 ping: o master roda mais devagar enquanto o jogo estiver no link. |

## 3. Link no mesmo Wi-Fi (TCP direto, sem servidor) — formato definido, implementação no lote H5

* O host abre uma porta TCP (porta sugerida 47890, ou a que o sistema escolher e anunciar) e se anuncia por mDNS/Bonjour como `_gbaemu-link._tcp`
  (nome do serviço = nome do aparelho; registro TXT `v=1`). O guest escolhe o host na lista (ou digita IP:porta).
* Logo depois de conectar, cada lado envia os 4 bytes `47 42 4C 31` ("GBL1"); conexão cujo começo for diferente é fechada.
  Depois disso o fluxo TCP é só a sequência de mensagens de 8 bytes da seção 2 (sem cabeçalho extra). `TCP_NODELAY` ligado.
* Papéis: quem abriu a porta é o master. Os dois mandam HELLO ao terminar o "GBL1".
* Só entra **um** guest; novas conexões enquanto há um guest são recusadas. O app host mostra o nome do aparelho que pediu para entrar antes de aceitar.

## 4. Link pela internet: relé v1

O relé é um servidor pequeno que liga dois aparelhos que não se enxergam diretamente (redes diferentes, 4G/5G com CGNAT etc.).
**Ele só repassa bytes**: não entende o jogo, não tem conta, não guarda nada em disco.

### 4.1 Conexão

```
wss://<servidor>/v1/room/<CODIGO>?role=host      (quem cria a sala = master)
wss://<servidor>/v1/room/<CODIGO>?role=guest     (quem entra = slave)
```

* **Código da sala**: 8 caracteres do alfabeto Crockford base32 `0123456789ABCDEFGHJKMNPQRSTVWXYZ` (40 bits), gerado pelo **host** com gerador aleatório
  seguro. Mostrado como `ABCD-EFGH`. O servidor aceita minúsculas, ignora `-` e espaços e lê `O`→`0`, `I`/`L`→`1`.
* O código é o único segredo: quem o souber entra na sala (enquanto ela não tiver um guest).
* Respostas HTTP (o pedido não vira WebSocket): caminho desconhecido 404; código ou papel inválido 400; pedido válido mas sem `Upgrade: websocket` 426. `GET /health` responde 200.

### 4.2 Mensagens

* **Binárias** (cliente ⇄ servidor): exatamente **8 bytes** = uma mensagem do link (seção 2), repassada sem mexer ao outro lado. Se o outro lado não está na sala, é descartada.
  Tamanho diferente de 8 → o servidor fecha com 4413.
* **Texto, servidor → cliente** (JSON):
  * `{"t":"welcome","v":1,"role":0,"peer":false}` — logo depois de entrar. `role` 0 = host/master, 1 = guest/slave. `peer` diz se o outro lado já está na sala.
  * `{"t":"peer","present":true}` / `{"t":"peer","present":false}` — o outro lado entrou/saiu.
* **Texto, cliente → servidor**: `ping` (a cada ~20 s, para manter a conexão viva em redes móveis). O servidor responde `pong` sem acordar a sala.

### 4.3 Ordem de uma sessão

1. Host: gera o código, conecta com `role=host`, recebe `welcome` (role 0, peer false) e mostra o código. Não manda nada ainda.
2. Guest: digita o código, conecta com `role=guest`, recebe `welcome` (role 1, peer true). O host recebe `peer present:true`.
3. **Os dois** chamam `gbab_link_net_attach` (role 0 / 1) e `gbab_link_net_hello` (host ao receber `peer present:true`; guest ao receber `welcome`).
   A partir daí é só repassar: mensagem do relé → `gbab_link_net_receive`, callback `send` → quadro binário.
4. Quem sai (ou perde a conexão): o outro recebe `peer present:false` e o app faz `gbab_link_net_detach`. Se o **host** sai, a sala é fechada: o guest recebe `peer present:false` e é desconectado (4410).
   Se o guest sai, o host continua esperando um novo guest com o mesmo código.

### 4.4 Códigos de fechamento (WebSocket)

| Código | Quando |
|--------|--------|
| 4400 | parâmetros inválidos (papel ou código) |
| 4404 | guest tentou entrar numa sala que não existe (host ainda não criou ou já saiu) |
| 4409 | host: o código já está em uso por outro host (gere outro) · guest: a sala já tem um guest |
| 4410 | o host saiu, sala encerrada |
| 4413 | quadro binário com tamanho diferente de 8 |
| 4429 | mais mensagens que o limite (200 por segundo, rajada de 400; o jogo usa ~60) |

### 4.5 Privacidade

Sem conta, sem cadastro, sem anúncios. O servidor vê o IP de cada aparelho (como qualquer servidor) e o código da sala, repassa as palavras de 16 bits do link e
não registra o conteúdo. A conexão é protegida por TLS (`wss://`). Não há criptografia ponta a ponta além disso.

### 4.6 Hospedagem e custo

A implementação de referência (`server/`) roda no **Cloudflare Workers + Durable Objects** (um objeto por sala), no plano gratuito.
Limites do plano gratuito (conferidos na documentação da Cloudflare em dez/2026): 100.000 requisições por dia, 13.000 GB-s de duração por dia, só objetos com armazenamento SQLite.
Cada 20 mensagens recebidas contam como 1 requisição; os pings (`ping`/`pong`) não contam. O link usa ~120 mensagens por segundo (60 em cada sentido), ou seja,
~6 requisições por segundo: **cerca de 4,5 horas por dia de link ligado somando todas as salas**. Isso só vale quando o jogo está no link (Clube de Cabos / troca / batalha); fora disso quase não há tráfego.
Estourou o limite do dia, o relé falha até 00:00 UTC (21:00 em Brasília). O mesmo servidor também roda em Node (`server/node`) para quem quiser hospedar por conta própria.

## 5. Medições com latência simulada

Simulador: `core/Tests/test_gbab.c`, grupo `netwan` (`core/scripts/test_linux.sh netwan`): dois jogos reais (ROM de teste) ligados por tubos com atraso, variação (jitter)
e travadas, mantendo a ordem como o TCP faz. Todos os casos mantêm a velocidade (59–60 fps nos dois lados) e detectam par morto em ~1,5 s; só o caso de sobrecarga (mais de 64 transferências acumuladas) perde palavras, e perde só as que ele mesmo contou.

| Caso (por sentido) | Ping medido | Silêncios no master | Perdas | Fila de respostas no master ao fim (máxima) |
|--------------------|-------------|---------------------|--------|---------------------------------------------|
| bom: 40 ms ±8 | 91 ms | 7 de 221 | 0 | 1 (4) |
| médio: 80 ms ±25 | 187 ms | 14 de 217 | 0 | 2 (8) |
| ruim: 150 ms ±60 + travada de 400 ms a cada 2,5 s | 343 ms | 48 de 213 | 0 | 27 (32) |
| sobrecarga: uma travada de 1,2 s | 89 ms | 78 de 221 | 2 + 9 (contadas) | 61 (64) |

Limites que isto revela (e que não dá para contornar sem mudar o jogo):

* **A rede só atrasa, não perde.** O que o jogo do slave manda chega inteiro ao master, uma vez só e em ordem, com atraso de ~1 ping.
* **Uma travada vira atraso permanente.** O master faz uma transferência por frame e consome uma resposta por transferência; as respostas que se acumularam durante a
  travada continuam na fila e o atraso fica aumentado até a sessão acabar (ou até a fila encher e perder palavras). Uma travada de 400 ms deixa ~0,4 s de atraso extra.
* **Jogos rígidos podem não aguentar.** Um jogo que espera a resposta do outro lado dentro de poucos frames pode acusar erro de link com ping alto.
  Isto **não foi testado com jogos reais** (só com a ROM de teste, que não tem esses temporizadores); o modo "Preciso" (seção 2) existe para esses casos,
  e só o teste no aparelho diz a partir de qual ping cada jogo deixa de funcionar.
