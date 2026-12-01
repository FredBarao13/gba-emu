# GBA Emu — emulador de Game Boy Advance nativo para iPhone

App iOS nativo (Swift + SwiftUI/UIKit) sobre o núcleo **mGBA** (compilado como biblioteca estática, com uma ponte em C).
Feito para jogar Pokémon FireRed, Emerald e qualquer outro jogo de GBA, com botões na tela, cheats,
avanço rápido, 10 save states, soft reset e link por cabo virtual (entre jogos, entre saves e entre aparelhos).

> **Use apenas ROMs de jogos que você possui.** O app não inclui nenhuma ROM nem BIOS da Nintendo.

---

## Estado do projeto (leia antes de compilar)

Este código foi escrito num ambiente **Linux, sem Mac nem Xcode**. Por isso:

| Parte | O que foi verificado |
|---|---|
| Núcleo mGBA + ponte C (`Bridge/`) | **Compilado e testado no Linux** (`scripts/test_linux.sh`), inclusive com ASAN/UBSAN: execução, teclas, vídeo, pausa, velocidade, 10 save states, cheats, link local entre dois núcleos, troca de jogador 1/2 sob estresse, link por rede, soft reset, persistência dos saves e retomada. |
| Swift sem tela (`App/Model`, `App/Engine`, `App/Session`) | **Typecheck com o compilador Swift 5.9 no Linux**, contra versões simplificadas (shims em `Tests/swift-shims/`) dos frameworks da Apple. Passa com 0 erros. Não foi compilado contra o SDK real do iOS. |
| Telas (`App/UI`, SwiftUI/UIKit) | **Não puderam ser compiladas** (sem SDK da Apple). Foram revisadas linha a linha, e cada chamada para o resto do código foi conferida contra as assinaturas reais. |
| `scripts/build_ios_core.sh`, `project.yml` | **Nunca executados** (exigem macOS/Xcode). |

Ou seja: a lógica do emulador está validada, mas **o primeiro build (no seu Mac ou no Mac da nuvem do GitHub) pode mostrar algum erro de compilação
nas telas, no script de build ou no workflow**. Se aparecer, são ajustes pequenos (nome de API, rótulo de argumento). Me mande a mensagem do erro que eu corrijo.

---

## Sem Mac (Windows + iPhone)

Leia **[COMO-INSTALAR-NO-IPHONE.md](COMO-INSTALAR-NO-IPHONE.md)**. Um Mac na nuvem do GitHub (`.github/workflows/build-ios.yml`)
compila o app e gera o `GBAEmu.ipa`, que você instala no iPhone com o SideStore (renova sozinho a cada 7 dias; sem cabo no iOS 27 ou mais novo,
com cabo uma única vez nas versões anteriores) ou com o Sideloadly. Não precisa de Mac nem de Xcode.

## Como compilar e instalar (se você tiver um Mac)

**Precisa de:** Mac com Xcode 15 ou mais novo, iPhone com iOS 16 ou mais novo.
Um Apple ID gratuito basta (o app instalado assim expira em 7 dias e precisa ser reinstalado pelo Xcode).

```bash
brew install cmake xcodegen

# 1) Compila o mGBA + a ponte C para iOS (aparelho + simulador) e gera Frameworks/GBABridge.xcframework.
#    Baixa o mGBA na versão fixada em scripts/mgba_version.sh. Precisa de internet. O caminho do projeto não pode ter espaços.
scripts/build_ios_core.sh

# 2) Gera o projeto do Xcode
xcodegen generate

# 3) Abre o projeto
open GBAEmu.xcodeproj
```

No Xcode: alvo **GBAEmu** → *Signing & Capabilities* → escolha o seu **Team** e troque o **Bundle Identifier**
(`com.example.gbaemu`) por um identificador único seu. Conecte o iPhone, escolha-o como destino e aperte **Run**.
No iPhone, em *Ajustes > Geral > VPN e Gerenciamento de Dispositivo*, confie no seu certificado de desenvolvedor.

---

## Como usar

**Importar jogos.** Na tela inicial toque em **+** e escolha arquivos `.gba` do app Arquivos. Também dá para
copiar ROMs para *Arquivos > No meu iPhone > GBA Emu > ROMs* (aparecem sozinhas) ou usar *Compartilhar > GBA Emu*.
Os jogos **ficam na tela inicial** até você removê-los. A lista é reconstruída a partir da pasta ROMs, então não some.
Segure o dedo sobre um jogo para: jogar, jogar com outro save, jogar a partir do último save do jogo, saves e backups, renomear, remover.

**Controles.** Layout do GBA: direcional, A, B, L, R, Start e Select. Cada dedo é rastreado separadamente (multitoque:
A+B, direcional + A etc.). Funciona em **retrato e paisagem**. O tamanho e a opacidade dos botões, a vibração ao tocar e a
suavização da imagem ficam em *Ajustes*. Controles Bluetooth (MFi / DualSense / Xbox) também funcionam:
botão da direita = A, de baixo = B (dá para trocar), Menu = Start, Opções = Select, Y ou gatilho direito = avanço rápido.

**Avanço rápido.** Botão no topo da tela do jogo. Em *Ajustes* você escolhe o modo (alternar ou segurar), a velocidade
(de 1,1x a 32x, com ajuste fino) ou *sem limite*, e se o som é silenciado durante o avanço.

**Save states (10 slots).** Menu > *Save states*. Cada slot tem miniatura e data. Carregar um estado restaura **também o save
do jogo daquele momento**. Antes de carregar, o save atual é copiado para um backup automaticamente.

**Cheats.** Menu > *Cheats*. Aceita GameShark / Action Replay v1-v2, Action Replay MAX, CodeBreaker e `endereço:valor`
(ou detecção automática). Um código por linha. Ficam salvos por jogo e podem ser ligados e desligados.
Os códigos dependem da versão e da região da ROM.

**Soft reset.** Segure **A + B + Start + Select** por 1 segundo (combinação e tempo configuráveis em *Ajustes*),
como no console. Também há *Soft reset* no menu. O que foi salvo dentro do jogo é mantido.

**Progresso nunca se perde.**
- O save do jogo é mapeado em arquivo: sobrevive ao app ser fechado à força ou ao aparelho ser interrompido.
- É gravado em disco a cada 20 s, ao ir para segundo plano e ao sair.
- Ao abrir de novo, o jogo **continua exatamente de onde você parou** (ponto de retomada automático). Esse ponto só é usado se o
  save do jogo não mudou desde que ele foi gravado, então nunca desfaz um save feito dentro do jogo. Dá para desligar em *Ajustes*.
- *Tela inicial > segure no jogo > Saves e backups*: exportar e importar `.sav`, backups automáticos (até 10, tirados ao abrir o jogo,
  antes de carregar estado, de importar e de apagar), saves extras (perfis) e restaurar.

**BIOS (opcional).** Sem ela o app usa a BIOS interna compatível do mGBA. Para usar a real, copie `gba_bios.bin` para
*Arquivos > No meu iPhone > GBA Emu > BIOS*.

---

## Link / troca (cabo virtual)

Menu > **Link**. **Ordem certa: conecte primeiro e só depois entre na sala do Cabo Link** (Centro Pokémon, andar de cima).
Se um dos jogos já estiver dentro da sala, saia dela (volte ao mapa), conecte e entre de novo.

- **Conectar comigo mesmo.** Dois jogos rodando no mesmo aparelho. Serve para trocar entre **jogos diferentes**
  (por exemplo FireRed ↔ Emerald) ou entre **dois saves do mesmo jogo** (crie um save extra para o jogador 2).
  O botão **J1/J2** no topo alterna qual jogo você vê e controla (o som acompanha). O mesmo save não pode estar nos dois lados.
- **Outro aparelho (Bluetooth / Wi-Fi).** Um aparelho escolhe *Criar sala* (jogador 1) e o outro *Entrar em uma sala* (jogador 2).
  Os dois com o app aberto, perto um do outro, com Bluetooth e Wi-Fi ligados. Na primeira vez o iOS pede permissão de rede local: permita.

## Limitações conhecidas

- Link só como **cabo** (o app emula o cabo Link). **Não** emula o Adaptador Sem Fio (RFU) nem a Union Room de FireRed/LeafGreen.
- Durante o link entre aparelhos, o jogo não pode ser pausado nem acelerado, porque isso derrubaria o link.
- Save states ficam desativados enquanto há link ativo.
- Cheats valem só para o jogo 1.
- ROMs compactadas (`.zip`) não são aceitas. Importe o `.gba` direto.
- Sensores de cartucho (luz solar do Boktai, giroscópio do WarioWare Twisted, tilt) não são suportados.
- Um Apple ID gratuito expira o app em 7 dias (regra da Apple). O SideStore renova sozinho; sem ele, é preciso reinstalar toda semana.

---

## Testar o núcleo no Linux

```bash
scripts/test_linux.sh            # todos os grupos
scripts/test_linux.sh swap       # um grupo (basic speed states reset saves cheats local swap resume net bye)
scripts/test_linux.sh "" --asan  # todos, com AddressSanitizer + UBSan
```
Precisa de `gcc`, `cmake`, `make`, `git`, `python3`, `clang`, `ld.lld` e `llvm-objcopy` (para montar a ROM sintética de teste).
O script baixa o mGBA, compila só o núcleo, compila a ponte C com os testes e roda tudo com uma ROM de teste gerada na hora.
Nenhuma ROM comercial é usada.

Para refazer o typecheck do Swift sem tela no Linux (precisa de um compilador Swift 5.9):
compile os módulos de `Tests/swift-shims/` com `swiftc -emit-module -parse-as-library -module-name <Nome>` e rode
`swiftc -typecheck -I <pasta dos módulos> -import-objc-header Bridge/gbab.h -I Bridge Tests/swift-shims/FoundationExtras.swift App/Model/*.swift App/Engine/*.swift App/Session/*.swift`.

## Estrutura

```
Bridge/    ponte C sobre o mGBA (gbab.h/.c) + camada de link por rede (gbab_netlink)
App/       Model (biblioteca, saves, estados, cheats, ajustes), Engine (núcleo, áudio, transporte),
           Session (uma partida), UI (SwiftUI/UIKit)
scripts/   build_ios_core.sh (mGBA -> xcframework), test_linux.sh, fetch_mgba.sh, ícone e ROM de teste
Tests/     test_gbab.c (testes do núcleo e da ponte) e swift-shims/ (typecheck no Linux)
project.yml  projeto do Xcode (XcodeGen)
```

## Licenças

O núcleo de emulação é o **mGBA** (https://mgba.io, código em https://github.com/mgba-emu/mgba), licenciado sob a
**Mozilla Public License 2.0**. A versão exata usada está fixada em `scripts/mgba_version.sh`. O código deste projeto (`Bridge/`, `App/`,
`scripts/`, `Tests/`) é de uso pessoal. Se você distribuir o app compilado, inclua o aviso de licença do mGBA e o link para o código-fonte dele.
"Game Boy Advance" e "Pokémon" são marcas de seus donos; este projeto não é afiliado a eles.
