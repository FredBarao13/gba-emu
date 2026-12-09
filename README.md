# GBA Emu: emulador de Game Boy Advance para iPhone e Android

Emulador de GBA nativo, feito para jogar Pokémon FireRed, Emerald e qualquer outro jogo de GBA, com botões na tela, cheats, avanço rápido,
save states, soft reset, link por cabo virtual e conquistas do RetroAchievements. O núcleo é o **mGBA**.

> **Use apenas ROMs de jogos que você possui.** Os apps não incluem nenhuma ROM nem BIOS da Nintendo.

## Baixar e instalar

| Plataforma | Estado | Arquivo (na página **Releases**) | Como instalar |
|---|---|---|---|
| **iPhone / iPad** | Pronto | `GBAEmu.ipa` | [docs/COMO-INSTALAR-NO-IPHONE.md](docs/COMO-INSTALAR-NO-IPHONE.md) |
| **Android** | Em desenvolvimento | `GBAEmu.apk` (em breve) | Tutorial será publicado junto com a primeira versão |

Detalhes e funcionalidades de cada app: [app iOS](ios/README.md) · [app Android](android/README.md).

**Link entre aparelhos (em desenvolvimento):** hoje o link funciona entre dois iPhones (Bluetooth / Wi-Fi local) e no mesmo aparelho.
O plano é permitir também **iPhone ↔ Android**, na mesma rede Wi-Fi (conexão direta) e pela internet (por um servidor-relé simples).
O protocolo e o servidor-relé já estão prontos e testados; falta ligá-los aos apps (veja [docs/PROTOCOLO-LINK.md](docs/PROTOCOLO-LINK.md)).

## Como o repositório está organizado

```
core/      Código C compartilhado pelos dois apps: ponte sobre o mGBA (gbab), link por rede (gbab_netlink) e
           RetroAchievements (gbab_ra), mais os scripts de build/teste e os testes em C. Roda e é testado no Linux.
ios/       App iOS (Swift/SwiftUI): código, projeto Xcode (XcodeGen), scripts e testes do iOS.
android/   App Android (Kotlin + NDK): em desenvolvimento.
server/    Servidor-relé do link pela internet (Cloudflare Workers ou Node): pronto e testado, ainda não ligado aos apps.
docs/      Tutoriais de instalação e documentos de projeto.
.github/   Workflows que compilam os apps na nuvem do GitHub (sem precisar de Mac nem de Android Studio).
```

## Estado do projeto
- **iOS**: funcionando no iPhone do autor, com todas as funcionalidades listadas em [ios/README.md](ios/README.md), inclusive conquistas (RetroAchievements, modo softcore).
- **Núcleo C compartilhado** (`core/`): 667 testes do núcleo e 129 do RetroAchievements no Linux, inclusive com AddressSanitizer/UBSan. Incluem um simulador
  de internet (latência, variação e travadas) para o link: sem perda de palavras até ~300 ms de ping, e o que passa do limite é contado e reportado.
- **Relé do link** (`server/`): 29 testes (regras + comportamento) no servidor Node e 19 no Cloudflare Worker rodando localmente; ainda não foi publicado.
- **Android** e **link iPhone ↔ Android**: em planejamento e desenvolvimento, em lotes (veja o histórico de commits e as releases).

## Licenças e avisos
- O núcleo de emulação é o **mGBA** (https://mgba.io, código em https://github.com/mgba-emu/mgba), licenciado sob a **Mozilla Public License 2.0**.
  O projeto baixa o mGBA **sem modificá-lo**, na versão exata fixada em `core/scripts/mgba_version.sh`. Se você distribuir um app compilado, inclua o aviso de
  licença do mGBA e o link para o código-fonte dele.
- Para as conquistas o app usa a biblioteca oficial **rcheevos** (https://github.com/RetroAchievements/rcheevos), licenciada sob a **MIT**, baixada
  **sem modificação** na versão fixada em `core/scripts/rcheevos_version.sh`. "RetroAchievements" é um serviço de terceiros (https://retroachievements.org);
  este projeto não é afiliado a ele. Siga as regras do site ao usar a sua conta.
- O código deste projeto (`core/`, `ios/`, `android/`, `server/`, `docs/`) está sob a **licença MIT** (veja o arquivo [LICENSE](LICENSE)), copyright de FredBarao13.
  Ela **não** cobre o mGBA, que segue a MPL-2.0 descrita acima.
- "Game Boy Advance", "Nintendo" e "Pokémon" são marcas de seus donos; este projeto não é afiliado a eles. Os apps não contêm ROMs, BIOS nem
  arte da Nintendo.
