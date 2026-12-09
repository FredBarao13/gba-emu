# Como instalar o GBA Emu no iPhone (passo a passo para iniciantes)

Este guia leva você do zero até o jogo rodando no iPhone. **Não precisa de Mac, não precisa pagar nada e não precisa saber programar.**
Dá para fazer com um computador **Windows, Mac ou Linux**. Tempo: cerca de 1 hora na primeira vez.

> **Use apenas ROMs de jogos que você possui.** O app não inclui nenhuma ROM nem BIOS.

## Como isso funciona (leia, ajuda a entender os passos)
O app não está na App Store. Por isso ele é instalado por uma técnica chamada *sideload*, com um Apple ID gratuito. Isso tem uma regra da Apple:
**o app expira a cada 7 dias**. Para você não precisar de computador toda semana, usamos o **SideStore**, que **renova o app sozinho** pelo próprio iPhone.
O computador com cabo só é usado **uma vez**, para instalar o SideStore.

Ferramentas usadas: **iloader** (no computador, instala o SideStore), **SideStore** (no iPhone, instala e renova o app) e **LocalDevVPN**
(no iPhone, um túnel local que o SideStore usa). **São projetos de terceiros, não da Apple nem deste projeto**, e às vezes quebram quando a Apple muda
algo (aconteceu em novembro de 2026). Os erros que já apareceram estão na seção **"Erros e soluções"**, no fim.

## O que você precisa
- **iPhone com iOS 16 ou mais novo** (testado no iOS 27).
- **Um computador** (Windows, Mac ou Linux) e **um cabo** que ligue o iPhone ao computador. Só para a instalação.
- **Um Apple ID só para isso**: grátis, crie em https://appleid.apple.com, com verificação em duas etapas. **Não use o seu Apple ID principal**:
  você digita a senha dele dentro dessas ferramentas.
- Conexão com a internet (Wi-Fi no iPhone).
- Limites do Apple ID gratuito: no máximo **3 apps** ao mesmo tempo (o SideStore ocupa 1) e **10 instalações por semana**.

---

## Passo 1: baixar o `GBAEmu.ipa` (no próprio iPhone)

1. No **Safari do iPhone**, abra a página principal deste repositório no GitHub (a mesma onde você está lendo este guia).
2. Na coluna da direita, toque em **Releases** e escolha a versão mais recente.
3. Em **Assets**, toque em **GBAEmu.ipa**. Ele é salvo no app **Arquivos** do iPhone (pasta *Downloads*).

Não consegue abrir o arquivo tocando nele? É normal: o `.ipa` não abre sozinho. Quem vai abri-lo é o SideStore, mais adiante.

**Se a página Releases estiver vazia** (ninguém publicou o arquivo ainda), veja o **Apêndice A** no fim: dá para gerar o `.ipa` de graça, sem Mac.

## Passo 2: preparar o computador

Escolha o seu sistema:

**Windows**
1. Instale o **iTunes** pelo **site da Apple**: https://www.apple.com/itunes/download/win64 (não pela Microsoft Store). Ele instala o driver que
   faz o computador reconhecer o iPhone. Depois de instalar, você não precisa usá-lo.

**Mac**
1. Não precisa instalar nada. O macOS já reconhece o iPhone. Se o seu Mac só tem portas USB-C, use um cabo USB-C para Lightning (ou USB-C para USB-C, no iPhone 15 ou mais novo).

**Linux**
1. Instale o **usbmuxd**, que faz o computador reconhecer o iPhone. No Ubuntu ou Debian: `sudo apt install usbmuxd`. No Fedora: `sudo dnf install usbmuxd`.
   Depois reconecte o iPhone. Se der erro de permissão, reinicie o computador.

## Passo 3: instalar o SideStore com o iloader

1. Baixe o **iloader** só do endereço oficial: **https://github.com/nab138/iloader**, na aba **Releases**. Escolha o arquivo do seu sistema
   (Windows, macOS ou Linux). Instale e abra.
2. **Conecte o iPhone ao computador** com o cabo, desbloqueie e, se aparecer **"Confiar neste computador?"**, toque em **Confiar** e digite a senha do iPhone.
3. No iloader, entre com o **Apple ID de uso exclusivo**.
4. Escolha **SideStore (Nightly)** e confirme. Use a **Nightly**: com a Stable o login não funcionou nos testes do autor.
5. No iPhone, vá em **Ajustes > Privacidade e Segurança > Modo Desenvolvedor**, ligue e **reinicie** quando ele pedir.
   Se a opção **não aparecer**, tente de novo depois do passo 4: ela costuma aparecer depois da primeira instalação.
6. No iPhone, vá em **Ajustes > Geral > VPN e Gerenciamento de Dispositivo**, toque no seu Apple ID e em **Confiar**.
7. O ícone do **SideStore** deve estar na tela do iPhone. **Mantenha o cabo conectado** por enquanto: o Passo 5 ainda precisa dele.

## Passo 4: entrar no SideStore com o Apple ID

Abra o **SideStore** no iPhone e tente entrar com o Apple ID de uso exclusivo.

**Se entrar normalmente, pule para o Passo 5.**

**Se aparecer erro de login** (`HTTP error (401)`, `HTTP error (503)` ou `ADI native error (-45063)`), o problema não é a sua conta: é uma falha do
servidor de identificação que o SideStore usa (chamado *anisette*). O que resolveu para o autor, **na versão Nightly**, foi esta configuração.
No SideStore, em **Settings**:
1. **User Customizations:** desligue **On-Device Anisette** e aceite reiniciar o app.
2. **Anisette Servers:** escolha o servidor **#5 SideStore (New)** e **desligue** *Enable Auto Rotation*.
3. **User Customizations > Anisette Client Configuration:** toque em **Fetch** em *Remote Server Sync* e depois em **Save as Overrides**.
4. **User Customizations:** toque em **Reset adi.pb**.
5. Entre de novo com o Apple ID.

Se ainda não entrar, é possível que a Apple tenha mudado algo de novo. Veja os problemas abertos em https://github.com/SideStore/SideStore/issues.
**Não use** guias que peçam para falsificar cabeçalhos ou pagar doação para "consertar" o login.

## Passo 5: dar ao SideStore o "arquivo de pareamento"

O SideStore precisa de um arquivo que prova ao iPhone que ele pode falar com o próprio aparelho. É a parte mais delicada.

### 5A) Tentativa simples
1. No computador, com o iPhone conectado, abra o iloader e vá em **Manage Pairing File**.
2. Ao lado do **SideStore**, clique em **Place**.
3. No iPhone, **feche o SideStore de vez** (deslize para cima na lista de apps recentes) e abra de novo.
4. Ligue o **LocalDevVPN** (Passo 6, item 1) e abra o SideStore. Se **não** aparecer erro de pareamento, **pule para o Passo 6**.

### 5B) Se aparecer "Pairing Required: No valid pairing file has been loaded"
Faça o pareamento manual. Você vai criar um arquivo e levá-lo ao iPhone.

1. No iloader > **Manage Pairing File**, use **Export** e salve o arquivo (termina em `.plist`) numa pasta nova, por exemplo `pareamento`.
2. Separe o arquivo em dois. Isso é necessário porque as versões Nightly do SideStore recusam o arquivo "misto". Precisa do **Python**
   (Windows: https://www.python.org/downloads/, marque *Add Python to PATH* ao instalar; Mac e Linux: já vem instalado).
   Baixe o script `ios/scripts/split_pairing.py` deste repositório (abra o arquivo no GitHub e use o botão de baixar) e salve na mesma pasta.
   No terminal (Windows: *Prompt de Comando*; Mac: *Terminal*; Linux: terminal), entre na pasta e rode:
   - Windows: `python split_pairing.py arquivo.plist`
   - Mac e Linux: `python3 split_pairing.py arquivo.plist`

   (troque `arquivo.plist` pelo nome do arquivo exportado). Serão criados `RemotePairing-only.plist` e `Lockdown-only.plist`.
3. Leve o **`RemotePairing-only.plist`** para o iPhone. **Não use e-mail, WhatsApp nem nuvem**: o arquivo dá acesso ao seu iPhone.
   - **Mac:** use o **AirDrop**.
   - **Windows ou Linux:** abra um terminal **na pasta do arquivo** e rode `python -m http.server 8000` (Linux: `python3 -m http.server 8000`).
     Descubra o IP do computador (Windows: `ipconfig`, procure *Endereço IPv4*; Linux: `hostname -I`). No **Safari do iPhone**, no mesmo Wi-Fi,
     abra `http://IP-DO-COMPUTADOR:8000` e toque em `RemotePairing-only.plist` para baixar. Depois, no terminal, aperte **Ctrl+C** para parar o servidor.
   O iPhone pode mostrar o arquivo como **`.xml`**: tudo bem, o SideStore aceita. Não tente renomear.
4. No SideStore: **Settings > Pairing File Management > Reset Pairing Files**. Depois, na linha **Remote Pairing File**, importe esse arquivo.
   **Não importe o Lockdown.** Ele causa o erro `Broken pipe` (veja a seção de erros).
5. **Feche o SideStore de vez, reinicie o iPhone**, ligue o **LocalDevVPN** e só depois abra o SideStore de novo.
6. **Apague os arquivos de pareamento** do computador e do iPhone (incluindo as lixeiras e a pasta Downloads). O iloader também guarda uma cópia no
   computador: apague quando terminar. Esses arquivos nunca devem ser enviados a ninguém.

## Passo 6: LocalDevVPN e instalar o GBA Emu

1. No iPhone, instale o **LocalDevVPN** pela **App Store**, abra e toque em **Connect**. O ícone de VPN aparece na barra de status.
   É um túnel só local, que o SideStore usa para falar com o próprio iPhone. Ele precisa estar **conectado** durante a instalação.
2. Abra o **SideStore**. Toque em **+** (canto da tela), escolha o `GBAEmu.ipa` que você baixou no Passo 1 e espere terminar.
3. O ícone do **GBA Emu** aparece na tela inicial. Se o iPhone avisar que o desenvolvedor não é confiável, vá em
   **Ajustes > Geral > VPN e Gerenciamento de Dispositivo** e confie no seu Apple ID.
4. Agora você pode **desconectar o cabo**. Daqui em diante **não precisa mais de computador**.

## Passo 7: colocar as ROMs e jogar
No iPhone, copie os arquivos `.gba` dos seus jogos para o app **Arquivos** (iCloud Drive, AirDrop, e-mail etc.). Abra o **GBA Emu**, toque em **+**
e escolha a ROM. Ela fica na tela inicial até você removê-la. Veja o **[README do app iOS](../ios/README.md)** para os controles, cheats, save states, avanço rápido e link.

## Passo 8: manter o app funcionando (renovação a cada 7 dias)

O SideStore renova o app em segundo plano, mas só se o **LocalDevVPN estiver conectado**, o iPhone no **Wi-Fi**, fora do Modo de Pouca Energia, com
**Background Refresh** ligado no SideStore e nos ajustes do iOS.

**Rotina simples, que não exige deixar o VPN sempre ligado:** **a cada 5 dias**, ligue o LocalDevVPN, abra o SideStore, vá em **My Apps**, toque em
**Refresh All**, confira que a contagem do GBA Emu voltou para **7 dias** e desligue o VPN.

- Se o app **vencer** (para de abrir), ligue o VPN e toque em **Refresh All**. Os saves e os jogos **continuam lá**.
- **Não apague o app**: apagar apaga os saves. Por precaução, copie de vez em quando a pasta *Arquivos > No meu iPhone > GBA Emu* (ROMs, Saves e States).

---

## Erros e soluções

| O que aparece | O que significa e o que fazer |
|---|---|
| iloader não reconhece o iPhone | Troque o cabo (alguns só carregam), desbloqueie o iPhone, toque em **Confiar**. Windows: instale o iTunes pelo site da Apple. Linux: instale o `usbmuxd`. |
| SideStore: `HTTP error (401)`, `HTTP error (503)` ou `ADI native error (-45063)` | Falha do login com a Apple, não é culpa da sua conta. Use a configuração do **Passo 4**. |
| `Pairing Required: No valid pairing file has been loaded` | O SideStore só lê o pareamento ao abrir. Feche-o de vez e reabra, com o LocalDevVPN conectado. Se continuar, faça o **Passo 5B**. |
| `The pairing file format is ambiguous… Specify a preferred protocol` | O arquivo tem os dois protocolos juntos. Separe com `split_pairing.py` (Passo 5B) e importe só o **Remote Pairing**. |
| `VPN Connection Error: Lockdown session failed: Socket(… BrokenPipe)` ou `early eof` | O protocolo Lockdown está falhando. Faça **Reset Pairing Files** e importe **só** o `RemotePairing-only`. Reconecte o LocalDevVPN e reabra o SideStore. |
| Os campos de pareamento mostram "unknown" ou "Missing" | Reinicie o iPhone, conecte o LocalDevVPN **antes** de abrir o SideStore. |
| O iPhone mostra o arquivo de pareamento como `.xml` | Normal, o SideStore aceita. |
| O app instalado não abre ou fecha sozinho | Provavelmente expirou (7 dias) ou o certificado não foi confiado. Veja o Passo 6, item 3, e o Passo 8. |
| Tentou instalar e deu certo, mas o app some depois de 7 dias | O VPN estava desligado na hora da renovação. Veja o Passo 8. |
| Link: "Um dos jogos já está dentro da sala do Cabo Link" | Foi corrigido nas versões novas. Baixe a versão mais recente em **Releases**. |

**Se nada funcionar:** o caminho de emergência é o iloader, opção **Import IPA** (no computador, com cabo): instala o `.ipa` direto. Só que ele expira em 7 dias
e você repete com o cabo toda semana, até o SideStore voltar a funcionar.

## Segurança: o que fazer com o arquivo de pareamento
O arquivo de pareamento contém chaves que fazem um computador ser tratado como "confiável" pelo seu iPhone. **Nunca o envie para ninguém**, não o coloque
em nuvem nem em e-mail e apague as cópias depois de importar no SideStore. Se achar que ele vazou, vá em *Ajustes > Geral > Transferir ou Redefinir >
Redefinir > Redefinir Localização e Privacidade* e refaça o pareamento (isso também desfaz o do SideStore, então será preciso repetir o Passo 5).

## Atualizar o app no futuro
Baixe o `GBAEmu.ipa` mais novo em **Releases** (Passo 1) e instale pelo SideStore com o **+**, por cima do antigo: seus saves ficam.

---

## Apêndice A: gerar o `.ipa` você mesmo, de graça (se não houver arquivo em Releases)
Um Mac na nuvem do GitHub compila o app para você. Você precisa de uma **conta grátis no GitHub** (https://github.com).
1. Na página principal deste repositório, clique em **Fork** (canto superior direito) e confirme. Isso cria uma cópia sua, e é grátis.
2. Na **sua cópia**, clique na aba **Actions**. Se aparecer um botão pedindo para habilitar os workflows, clique nele.
3. À esquerda, clique em **Build iOS (.ipa)** e depois em **Run workflow > Run workflow**. Espere de 10 a 25 minutos (estimativa).
4. Abra a execução que terminou com a **marca verde ✔**, role até **Artifacts** e baixe **GBAEmu-ipa**. É um zip com o **`GBAEmu.ipa`** dentro.
   Dá para baixar pelo Safari do iPhone (o zip cai no app Arquivos; toque nele para extrair).
5. Volte ao **Passo 2**.
Se aparecer um **X vermelho**, abra a execução, clique em **Summary** e copie o texto do quadro "O build falhou" ao abrir uma *issue* no repositório original.
Em repositório público o build é grátis e sem limite. Em privado, o plano grátis dá cerca de 190 minutos de Mac por mês.

## Apêndice B: para quem mantém o repositório (publicar o `.ipa` para outras pessoas)
1. Suba o projeto no GitHub e deixe o repositório **público** (ROMs e saves nunca sobem: o projeto bloqueia `.gba` e `.sav`).
2. Na página do repositório, vá em **Releases > Draft a new release**, crie uma etiqueta (por exemplo `v1.0`) e clique em **Publish release**.
3. O GitHub roda o build sozinho (de 10 a 25 minutos) e **anexa o `GBAEmu.ipa`** à release. É esse arquivo que o Passo 1 manda baixar.
4. Para atualizar no futuro: atualize os arquivos, faça **Commit** e **Push** e publique uma nova release com outra etiqueta (`v1.1` etc.).
5. Se o build falhar com "label not found" ou "image retired", troque `macos-15` por `macos-latest` em `.github/workflows/build-ios.yml`.
Inclua o aviso de licença do mGBA (veja o [README do app iOS](../ios/README.md)) se distribuir o app compilado.
