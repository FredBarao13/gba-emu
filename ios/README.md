# GBA Emu para iPhone (app iOS)

App iOS nativo (Swift + SwiftUI/UIKit) sobre o núcleo **mGBA**, compilado como biblioteca estática com uma ponte em C.
Feito para jogar Pokémon FireRed, Emerald e qualquer outro jogo de GBA no iPhone, com botões na tela, cheats, avanço rápido,
10 save states, soft reset e link por cabo virtual.

> **Use apenas ROMs de jogos que você possui.** O app não inclui nenhuma ROM nem BIOS da Nintendo.

## Quer instalar no seu iPhone?
Leia **[COMO-INSTALAR-NO-IPHONE.md](../docs/COMO-INSTALAR-NO-IPHONE.md)**: é um passo a passo para quem nunca fez isso. Você baixa o `GBAEmu.ipa` na página **Releases**
deste repositório e o instala com o **SideStore**, usando um computador **Windows, Mac ou Linux** com cabo **uma única vez**.
Não precisa de Mac nem de conta de desenvolvedor paga. O app expira a cada 7 dias (regra da Apple) e o SideStore o renova sozinho.

---

## Funcionalidades

**Jogo**
- Roda ROMs `.gba` (testado com Pokémon FireRed e com ROMs de teste). BIOS interna do mGBA, ou a sua `gba_bios.bin`, se você copiar.
- Som com sincronização pelo áudio. Imagem com suavização opcional.
- Funciona em **retrato e paisagem**. Em *Ajustes* você escolhe a **orientação do jogo**: automática, sempre retrato ou sempre paisagem
  (a trava vale só dentro do jogo; a tela inicial continua girando normalmente).
- **Tela cheia em paisagem**: a imagem ocupa toda a altura da tela e os botões ficam por cima dela. Um controle de **"Esticar a imagem"**
  (0% a 100%) vai da proporção original 3:2 (0%) até preencher a largura inteira (100%, com distorção).

**Controles**
- Botões na tela no **layout do GBA** (direcional, A, B, L, R, Start e Select), fáceis de tocar.
- **Multitoque**: cada dedo é rastreado separadamente (A+B, direcional + A etc.).
- Tamanho e opacidade dos botões, vibração ao tocar e suavização da imagem em *Ajustes*.
- **Editor de botões** (Menu > *Editar botões na tela*, ou *Ajustes > Botões na tela*): arraste cada botão para onde quiser, dê a cada um o **seu próprio tamanho**
  (além do tamanho geral dos Ajustes), **remova** os que não usa e **adicione** botões extras: avanço rápido, salvar rápido, carregar rápido, soft reset, Menu,
  J1/J2 (para o link comigo mesmo) e **Turbo A / Turbo B** (aperta o botão várias vezes por segundo enquanto você segura).
  Um botão nunca fica fora da tela nem em cima de outro, e o botão **Resetar** (volta ao layout original) está sempre à mão.
- **Layouts com nome**: cada layout guarda retrato e paisagem juntos. Escolha um **layout para todos os jogos** e, se quiser, **um layout só para um jogo**.
  Os layouts ficam em arquivos (`Arquivos > No meu iPhone > GBA Emu > Layouts`), então dá para fazer backup. O layout *Original* não pode ser apagado nem alterado.
- A **barra do topo** (Menu e avanço rápido) pode ser escondida, mas só se o layout tiver o seu próprio botão Menu, para você nunca ficar sem acesso ao menu.
- **Salvar e carregar rápido**: salvar num slot fixo ou **rotativo** (usa os primeiros slots, sempre o mais antigo), carregar o slot escolhido ou o **estado mais recente**,
  com **pergunta de confirmação** ao carregar (dá para desligar). O botão de soft reset da tela também pergunta antes, por padrão.
- **Ajustes em categorias**: Tela e orientação, Controles, Avanço rápido, Soft reset, Saves e estados, Som e sistema.
- **Controles Bluetooth** (MFi, Xbox, DualShock/DualSense, Switch Pro e controles que o iOS vê como "Pro Controller", como o GameSir Nova Lite): em Ajustes > Controle Bluetooth você vê se o iPhone reconhece o controle (com os botões apertados ao vivo), escolhe o que cada botão faz (**Aprender botão**: toque em "…" ao lado da ação e aperte o botão no controle), restaura o padrão e escolhe se os botões da tela somem quando há controle (ligado por padrão; o Menu e o avanço rápido do topo continuam na tela). Padrão: direita = A, baixo = B, ombros = L/R, + = Start, − ou esquerda = Select, cima ou R2 = avanço rápido, Home = menu do jogo. Ações extras mapeáveis: turbo A/B, salvar/carregar rápido, soft reset.
  - **Analógico**: o analógico esquerdo vira direcional. **4 direções (fluido)**, o padrão, aciona uma direção só: na diagonal vale o lado para onde ele está mais inclinado, e só troca quando
    ele se inclina claramente para o outro lado (sem "tranco" ao virar, como no Pokémon FireRed do Switch). **8 direções** dá diagonais de verdade, para jogos em que se anda em todas as direções.
    Escolha o modo geral e a zona morta em Ajustes > Controles > Controle Bluetooth, um modo diferente por jogo na mesma tela, ou dentro do jogo em Menu > "Analógico neste jogo".
  - GameSir Nova Lite: desligado, segure **Y + Home** até a luz piscar rápido em azul e conecte em "Pro Controller" (o modo Android, A + Home, pareia mas o iOS não entrega os botões a jogos).

**Biblioteca**
- Os jogos importados **ficam na tela inicial** até você removê-los (a lista é reconstruída a partir da pasta de ROMs).
- Importar pelo botão **+**, copiando para *Arquivos > No meu iPhone > GBA Emu > ROMs*, ou por *Compartilhar*.
- Menu ao segurar o dedo num jogo: jogar, favoritar, jogar com outro save, saves e backups, renomear, escolher a capa, remover.
- **Pesquisa** pelo nome (ignora maiúsculas e acentos; também acha pelo nome oficial do jogo e pelo código do cartucho). Puxe a lista para baixo para ver a barra.
- **Favoritos**: estrela no menu do jogo; os favoritos ganham uma estrela na capa. O botão de estrela no topo mostra só os favoritos.
  O favorito vale para a ROM, então continua se você remover e importar o mesmo jogo de novo.
- **Ordenar** (botão de seta no topo): **Último jogado**, **Nome**, **Adicionado** e **Tamanho**, cada um com uma **seta que inverte a ordem**
  (toque de novo no item escolhido, ou em "Inverter a ordem"): Nome A–Z ↔ Z–A, mais recente ↔ mais antigo, maior ↔ menor. Também há "Favoritos primeiro". O app lembra a escolha.
- **Capa da galeria**: "Escolher capa da galeria…" abre as suas fotos; você arrasta e dá zoom para enquadrar (moldura 3:2) e a capa é salva em 720×480. "Usar a capa automática" volta à última imagem do jogo.

**Saves que não se perdem**
- O save do jogo é gravado em arquivo e sobrevive ao app ser fechado à força ou ao iPhone ser interrompido
  (gravação a cada 20 s, ao ir para segundo plano e ao sair).
- Ao reabrir, o jogo **continua exatamente de onde você parou** (ponto de retomada automático, que nunca desfaz um save feito dentro do jogo).
- **Saves extras** (perfis) para o mesmo jogo, **exportar e importar `.sav`** e **backups automáticos** (até 10).
- **Substituir um save por outro** (Tela inicial > Saves > "Substituir com outro save…"): qualquer save pode receber o progresso de qualquer outro, inclusive o principal.
  O conteúdo antigo vai antes para os backups automáticos e os save states do save substituído ficam como estavam.
- **Copiar o progresso de agora para outro save** (dentro do jogo: Menu > "Copiar progresso para outro save").
- **Tornar um save extra o principal** ("Tornar este o save principal"): o principal atual vira um save extra com o nome que você escolher
  (vazio = "Save anterior"). Nada é copiado nem apagado: os save states e os backups acompanham cada save. Se algo falhar no meio, tudo volta ao lugar.
- **Apagar todos os saves de um jogo** (começar do zero), com confirmação digitando APAGAR.
- **Apagados recentemente**: todo save apagado (um ou todos) fica **30 dias** na pasta `Apagados` e pode ser restaurado (volta como save extra) ou apagado de vez.

**Save states**
- **10 slots** por save, cada um com miniatura e data. Carregar um estado restaura também o save do jogo daquele momento
  (o save atual vai antes para um backup).

**Avanço rápido**
- Botão no topo da tela do jogo. Modo **alternar** ou **segurar**, velocidade **de 1,1x a 32x** (ou sem limite) com ajuste fino,
  e opção de silenciar o som durante o avanço.

**Cheats**
- GameShark / Action Replay v1-v2, Action Replay MAX, CodeBreaker e `endereço:valor`, com detecção automática do formato.
- Um código por linha, salvos **por jogo**, com liga e desliga individual.

**Soft reset**
- Segure **A + B + Start + Select** por 1 segundo (combinação e tempo configuráveis), como no console. Também no menu.
- Ou ligue **"Reiniciar na hora, sem segurar"** em *Ajustes*: basta apertar a combinação e o jogo reinicia no mesmo instante.

**Link / troca (cabo virtual)**
- **Conectar comigo mesmo**: dois jogos no mesmo aparelho, para trocar entre **jogos diferentes** (FireRed e Emerald) ou entre
  **dois saves do mesmo jogo**. O botão **J1/J2** alterna qual você vê e controla.
- Ao criar o **save do jogador 2**, dá para escolher **"Criar com o progresso do jogo 1"** (copia o save atual, só se for o mesmo jogo) ou
  **"Criar vazio"**. Útil para trocar com um save seu que está no mesmo ponto do jogo. A cópia vira um save independente; o save que já existia
  nunca é sobrescrito. Atenção: o save copiado tem o **mesmo treinador** (nome e número), então Pokémon trocados entre eles podem não ser tratados
  como "de outro treinador" pelo jogo.
- **Outro aparelho por Bluetooth / Wi-Fi local**: um cria a sala, o outro entra.

**Conquistas (RetroAchievements) — modo softcore**
- Entre com a sua conta em *Ajustes > Conquistas* (usuário e senha de retroachievements.org). A senha é usada **uma vez**, só para o login: o app
  **não a guarda**, guarda apenas o código de acesso (token) que o site devolve, no **Keychain** do iPhone.
- Ligue **"Conquistas nos jogos"** (vem desligado). Ao abrir um jogo, o app calcula o código (hash) da ROM, o RetroAchievements reconhece o jogo e as
  conquistas passam a ser avaliadas a cada quadro. Ao desbloquear uma, aparece um **aviso sobre o jogo** com a imagem, o título e os pontos; ao
  completar o jogo, um aviso especial.
- **Menu > Conquistas** mostra a lista do jogo (para desbloquear, desbloqueadas, sem suporte, não oficiais), com progresso, pontos, raridade e data.
- **Softcore**: save states, cheats, avanço rápido e carregamento rápido continuam funcionando normalmente. Os pontos valem no seu perfil, mas não
  entram no ranking hardcore (o hardcore fica para uma versão futura: o RetroAchievements só aprova emuladores com 6 meses de lançamento público).
- Sem internet, os desbloqueios ficam **pendentes** e são enviados quando a conexão volta (o app avisa nos dois momentos).
- ROMs modificadas (hacks, traduções) normalmente têm outro hash e **não são reconhecidas**: o app avisa "Jogo não reconhecido".
- Os títulos e as descrições das conquistas vêm do RetroAchievements, em geral em inglês.
- **Presença rica**: nos jogos que têm, o seu perfil no RetroAchievements mostra o que você está fazendo, e o texto também aparece no topo de *Menu > Conquistas*.
- **Placares**: só existem no modo hardcore, então ainda não estão no app.
- O app se identifica ao servidor como `GBAEmu/versão (iOS x.y) mGBA/versão rcheevos/versão`, no formato que o RetroAchievements pede.
- Vale para o **jogo 1** (o que você abriu); no link com você mesmo, o jogo 2 não tem conquistas.

---

## Estado do projeto

| Parte | O que foi verificado |
|---|---|
| Núcleo mGBA + ponte C (`core/Bridge/`) | Compilado e testado no Linux (`core/scripts/test_linux.sh`, inclusive com ASAN/UBSAN): execução, teclas, vídeo, pausa, velocidade, save states, cheats, link local, troca de jogador 1/2, link por rede, soft reset, persistência dos saves. |
| Swift sem tela (`ios/App/Model`, `ios/App/Engine`, `ios/App/Session`) | Typecheck no Linux com o compilador Swift e, depois, compilado no SDK real do iOS. |
| Lógica dos botões, layouts, mapeamento do controle e operações de save (`ControlsLayout.swift`, `LayoutRepository.swift`, `QuickSlots.swift`, `ControllerMapping.swift`, `SaveOps.swift`, `LibraryQuery.swift`, `AnalogStick.swift`, `AchievementsModel.swift`) | Testada no Linux com `ios/scripts/test_layout_linux.sh` (posições, limites da tela, sem sobreposição, arquivos de layout, slots do save rápido, mapeamento, copiar/trocar/apagar/restaurar saves, pesquisa/ordem/favoritos, a conta do recorte da capa, a conversão do analógico em 4 e 8 direções e a lista, os avisos e os textos das conquistas). |
| RetroAchievements (`core/Bridge/gbab_ra.c`, biblioteca rcheevos) | Testado no Linux com `core/scripts/test_linux.sh ra` (também com ASAN/UBSAN): servidor falso, ROM sintética, mapa de memória do GBA, hash da ROM, login (senha certa, errada e token vencido), desbloqueios, envio com falha de rede e reenvio, jogo desconhecido, lista de conquistas, reset e carregamento de estado, e a garantia de que ler a memória não mexe no tipo de save (Flash). **Ainda não testado contra o servidor real do RetroAchievements.** |
| Telas (`ios/App/UI`) | Compiladas e linkadas com Xcode 16.4 / SDK iOS 18.5 no Mac da nuvem do GitHub (`.github/workflows/build-ios.yml`). |
| No iPhone | **Funcionando no iPhone do autor**, incluindo a **troca de Pokémon entre dois saves do mesmo jogo**. O **link por Bluetooth/Wi-Fi entre dois aparelhos** ainda **não foi testado em dois aparelhos reais**. |

Se algo se comportar de forma estranha no seu aparelho, abra uma *issue* descrevendo o que aconteceu.

## Como usar

**Importar jogos.** Toque em **+** na tela inicial e escolha um `.gba` do app Arquivos.

**Link / troca.** Menu > **Link**. Para trocar **entre dois saves do mesmo jogo**: abra o jogo no seu save principal, vá em Link, escolha o
**outro save** em "Save do jogador 2" (crie um com "Criar novo save para este jogo" se não existir) e toque em **Conectar os dois jogos**.
Depois entre, com os dois, no Centro Pokémon (andar de cima), fale com a atendente do Cabo Link e escolha *Troca*. O mesmo save não pode ficar
nos dois lados. Para **outro aparelho**: um escolhe *Criar sala* e o outro *Entrar em uma sala*, com o app aberto nos dois, perto um do outro, com
Bluetooth e Wi-Fi ligados (permita a rede local na primeira vez).

**BIOS (opcional).** Sem ela o app usa a BIOS interna compatível do mGBA. Para usar a real, copie `gba_bios.bin` para
*Arquivos > No meu iPhone > GBA Emu > BIOS*.

## Limitações conhecidas
- Link só como **cabo** (emula o cabo Link). **Não** emula o Adaptador Sem Fio (RFU) nem a Union Room de FireRed/LeafGreen.
- Durante o link entre aparelhos, o jogo não pode ser pausado nem acelerado. Salvar e carregar rápido também não funcionam durante o link.
- Os botões do editor não podem se sobrepor: se não houver espaço livre para adicionar um botão, diminua ou remova algum outro.
- Save states ficam desativados enquanto há link ativo. Cheats valem só para o jogo 1.
- Copiar o progresso de dentro do jogo para outro save não funciona durante o link. Copiar um save duplica o mesmo treinador (nome e número).
- ROMs compactadas (`.zip`) não são aceitas: importe o `.gba`.
- Sensores de cartucho (luz solar do Boktai, giroscópio do WarioWare Twisted, tilt) não são suportados.
- Conquistas: só o **modo softcore** por enquanto (sem hardcore nem placares, que dependem do hardcore). Só há conquistas no jogo 1. Cada vez que o app é instalado de
  novo com outra assinatura (SideStore), o Keychain pode não manter o login e será preciso entrar outra vez.
- Um Apple ID gratuito expira o app em **7 dias** (regra da Apple). O SideStore renova, mas depende de um servidor de login da Apple, que já falhou
  uma vez (veja o guia de instalação).

---

## Para quem quer mexer no código

```
core/Bridge/     ponte C sobre o mGBA (gbab.h/.c) + link por rede (gbab_netlink) + RetroAchievements (gbab_ra.h/.c, sobre a rcheevos) — compartilhada com o Android
core/scripts/    fetch_mgba.sh, fetch_rcheevos.sh, test_linux.sh, versões fixadas do mGBA e da rcheevos, ROM de teste
core/Tests/      test_gbab.c (núcleo e ponte), test_ra.c (RetroAchievements)
ios/App/         Model (biblioteca, saves, estados, cheats, ajustes, modelo das conquistas), Engine (núcleo, áudio, transporte, gerente das conquistas),
                 Session (uma partida), Platform (Keychain), UI (SwiftUI/UIKit)
ios/scripts/     build_ios_core.sh (mGBA + rcheevos -> xcframework), test_layout_linux.sh, ícone, split_pairing.py
ios/Tests/       LayoutTests/ (layouts dos botões e modelo das conquistas) e swift-shims/ (typecheck no Linux)
ios/project.yml  projeto do Xcode (XcodeGen)
```

Testar o núcleo no Linux (precisa de `gcc`, `cmake`, `make`, `git`, `python3`, `clang`, `ld.lld`, `llvm-objcopy`), a partir da pasta `core/`:
```bash
scripts/test_linux.sh            # todos os grupos
scripts/test_linux.sh swap       # um grupo (basic speed states cheats local swap resume net bye reset saves)
scripts/test_linux.sh "" --asan  # todos, com AddressSanitizer + UBSan
scripts/test_linux.sh ra         # só o RetroAchievements (servidor falso; baixa a rcheevos na versão de scripts/rcheevos_version.sh)
```
Testar a lógica dos layouts, do mapeamento do controle, das operações de save e do modelo das conquistas (precisa só do compilador Swift, `swiftc`), a partir da pasta `ios/`: `scripts/test_layout_linux.sh`.

O script baixa o mGBA na versão fixada em `core/scripts/mgba_version.sh`, compila o núcleo e a ponte e roda tudo com uma ROM sintética gerada na hora.
Nenhuma ROM comercial é usada.

## Licenças e avisos
- O núcleo de emulação é o **mGBA** (https://mgba.io, código em https://github.com/mgba-emu/mgba), licenciado sob a **Mozilla Public License 2.0**.
  O projeto baixa o mGBA **sem modificá-lo**, na versão exata fixada em `core/scripts/mgba_version.sh`. Se você distribuir o app compilado, inclua o aviso de
  licença do mGBA e o link para o código-fonte dele.
- Para as conquistas o app usa a biblioteca oficial **rcheevos** (https://github.com/RetroAchievements/rcheevos), licenciada sob a **MIT**, baixada
  **sem modificação** na versão fixada em `core/scripts/rcheevos_version.sh`. "RetroAchievements" é um serviço de terceiros (https://retroachievements.org);
  este projeto não é afiliado a ele. Siga as regras do site ao usar a sua conta.
- O código deste projeto (`core/`, `ios/`, `android/`, `server/`, `docs/`) está sob a **licença MIT** (veja o arquivo [LICENSE](../LICENSE)), copyright de FredBarao13.
  Ela **não** cobre o mGBA, que segue a MPL-2.0 descrita acima.
- "Game Boy Advance", "Nintendo" e "Pokémon" são marcas de seus donos; este projeto não é afiliado a eles. O app não contém ROMs, BIOS nem
  arte da Nintendo.
