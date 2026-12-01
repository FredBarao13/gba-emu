# Como instalar o GBA Emu no iPhone sem Mac (e sem reinstalar toda semana)

Você **não precisa de Mac**. Um app de iPhone só pode ser compilado num Mac, então o GitHub empresta um **Mac na nuvem de graça**
que compila o app e entrega um arquivo `GBAEmu.ipa`. Depois você instala esse arquivo no iPhone com o **SideStore**, que **renova o app
sozinho** a cada 7 dias (a Apple limita apps instalados com Apple ID gratuito a 7 dias, e isso não tem como remover).

Resumo: **(A)** subir o projeto no GitHub → **(B)** o GitHub gera o `.ipa` → **(C)** instalar no iPhone, com ou sem cabo, conforme a versão do seu iOS.

> **Aviso honesto:** este código nunca foi compilado num Mac de verdade. O **primeiro build pode falhar** com algum erro pequeno.
> Se isso acontecer, o GitHub mostra os erros numa tela. Copie e envie para o Claude, que corrige. Depois você sobe de novo e repete a parte B.
> **As partes A e B não precisam de cabo nenhum.** Dá para fazê-las agora e instalar quando for possível.

Você vai precisar de: conta no GitHub (grátis), um Apple ID (grátis) e iOS **16 ou mais novo** (o app exige).

---

## A) Subir o projeto no GitHub (uma vez só, no Windows)

1. Crie uma conta grátis em **https://github.com**.
2. Instale o **GitHub Desktop**: **https://desktop.github.com**. Abra e entre com a sua conta.
3. Extraia o arquivo `GBAEmu.zip` numa pasta, por exemplo `C:\GBAEmu`. Entre até ver dentro dela as pastas **App**, **Bridge**, **scripts** e o arquivo **README.md**.
   Essa é a pasta do projeto (cuidado: o zip pode criar uma pasta dentro de outra de mesmo nome).
4. No GitHub Desktop: **File > Add local repository…** e escolha a pasta do projeto.
   Ele vai avisar que não é um repositório. Clique em **create a repository** e depois em **Create repository**.
5. Clique em **Commit to main** (escreva qualquer mensagem, por exemplo "primeira versão").
6. Clique em **Publish repository**. Dê o nome `gba-emu`.
   - **Desmarque** a caixa *Keep this code private* para o repositório ficar **público**. Em repositório público o build é **grátis e sem limite**.
     O que fica público é só o código do emulador. **ROMs e saves nunca sobem** (o projeto bloqueia arquivos `.gba` e `.sav`).
   - Se preferir deixar privado, funciona, mas o plano grátis dá cerca de **190 minutos de Mac por mês** (o Mac gasta 0,062 dólar por minuto,
     e o plano grátis inclui 12 dólares). Cada build deve levar de 10 a 25 minutos (estimativa, ainda não foi testado), ou seja, uns 8 a 15 builds por mês.

## B) Gerar o .ipa na nuvem

O build começa **sozinho** logo depois de publicar. Para acompanhar (ou para rodar de novo depois):

1. No navegador, abra o seu repositório em `github.com/SEU-USUARIO/gba-emu`.
2. Clique na aba **Actions**. Se aparecer um botão pedindo para habilitar os workflows, clique nele.
3. Clique em **Build iOS (.ipa)** (lista à esquerda) e, se quiser rodar de novo, em **Run workflow > Run workflow**.
4. Clique na execução que está rodando (bolinha amarela). Espere terminar:
   - **Marca verde ✔**: deu certo. Role a página até **Artifacts** e baixe **GBAEmu-ipa**. Isso baixa um zip; dentro dele está o **GBAEmu.ipa**.
     Dá para fazer isso **pelo Safari do iPhone** (o zip cai no app Arquivos; toque nele para extrair).
   - **X vermelho ✘**: o build falhou. Abra a execução e clique em **Summary** (no alto, à esquerda). Aparece o quadro
     **"O build falhou. Copie as linhas abaixo…"**. **Copie esse texto e mande para o Claude.** Em **Artifacts** também há o arquivo **logs** com tudo.

## C) Instalar no iPhone

Veja a versão do seu iOS em **Ajustes > Geral > Sobre > Versão do iOS** e siga **uma** das opções.

### Cuidados (valem para todas as opções)
Estas ferramentas **não são da Apple** nem minhas: são projetos de terceiros, e a lógica deles pode mudar. Por isso:
- **Use um Apple ID só para isso** (grátis, crie em appleid.apple.com, com verificação em duas etapas), não o seu Apple ID principal.
  Você digita a senha dele dentro dessas ferramentas. Os projetos afirmam que a senha não sai do aparelho, mas isso não foi verificado.
- **Baixe só dos endereços oficiais**, os que estão na página do projeto no GitHub. O SideInstaller avisa que existe uma cópia falsa
  (`sideinstaller.com`) que provavelmente é vírus. Comece sempre pelo GitHub: **github.com/FrizzleM/SideInstaller** e **github.com/nab138/iloader**.
- Apple ID gratuito instala **no máximo 3 apps** ao mesmo tempo (o SideStore ocupa 1) e **10 instalações por semana**.

### C1) iOS 27 ou mais novo: sem cabo e sem PC
O SideInstaller instala o SideStore direto no iPhone. Passos, segundo a página dele e um guia (as telas podem variar; o próprio app orienta):
1. No **Safari do iPhone**, abra **github.com/FrizzleM/SideInstaller** e use o link de instalação oficial que está lá.
   Se um link falhar, tente outro (os certificados mudam).
2. Na **App Store**, instale o **LocalDevVPN**. Abra uma vez e deixe a VPN **desligada** até o SideInstaller pedir.
3. Ligue o **Modo Desenvolvedor**: **Ajustes > Privacidade e Segurança > Modo Desenvolvedor**. O iPhone reinicia.
4. Abra o **SideInstaller**, entre com o Apple ID (o de uso exclusivo), escolha **SideStore** e instale.
   Quando pedir, ligue a VPN do LocalDevVPN, permita **Rede Local** e digite o código de 6 dígitos que o iOS mostra
   (em **Ajustes > Privacidade e Segurança > Desenvolvedor**). Se pedir, digite o código de verificação do Apple ID.
5. Confie no certificado: **Ajustes > Geral > VPN e Gerenciamento de Dispositivo** > seu Apple ID > **Confiar**.
6. Abra o **SideStore**, entre com o mesmo Apple ID, toque em **+** e escolha o **GBAEmu.ipa** (no app Arquivos). Deixe a VPN ligada enquanto ele assina.

### C2) iOS 16 a 26.x: precisa de um PC com cabo, **uma única vez**
Estas versões exigem gerar um "arquivo de pareamento" num computador. Sem cabo não tem jeito. Qualquer cabo que ligue o iPhone ao PC serve:
o cabo branco antigo (USB comum para Lightning) ou um adaptador USB-C para USB-A, que custa pouco em lojas de eletrônicos.
Enquanto isso, faça as partes A e B, que não precisam de cabo.
1. No Windows, instale o **iTunes** pelo **site da Apple** (https://www.apple.com/itunes/download/win64), não pela Microsoft Store.
2. Baixe o **iloader** em **github.com/nab138/iloader** (ou iloader.app). Conecte o iPhone, desbloqueie e toque em **Confiar**.
3. No iloader, entre com o Apple ID (o de uso exclusivo) e use a opção de **instalar o SideStore e importar o pareamento**.
4. No iPhone: **Modo Desenvolvedor** (como no passo 3 acima) e confie no certificado (passo 5 acima).
5. Instale o **LocalDevVPN** pela App Store. Abra o **SideStore**, entre com o mesmo Apple ID, toque em **+** e escolha o **GBAEmu.ipa**.
   O `.ipa` pode ser baixado direto no iPhone (parte B). Dali em diante **não precisa mais de PC nem de cabo**.

### C3) Alternativa simples, mas com cabo toda semana: Sideloadly
Instale o iTunes (site da Apple) e o **Sideloadly** (https://sideloadly.io), conecte o iPhone, arraste o `GBAEmu.ipa`, entre com o Apple ID e clique em **Start**.
Se aparecer erro de identificador (Bundle ID), mude-o em **Advanced Options** para algo só seu, por exemplo `com.seunome.gbaemu`. Precisa repetir toda semana.

### Colocar as ROMs
No iPhone, abra o app **Arquivos** e copie os arquivos `.gba` (iCloud Drive, e-mail, AirDrop etc.). No GBA Emu, toque em **+** e escolha a ROM.
Ela fica na tela inicial do app até você removê-la.

### Renovação automática (a cada 7 dias)
O SideStore mostra uma contagem de 7 dias em cada app e **renova em segundo plano antes de vencer**. Para isso funcionar:
- o **LocalDevVPN precisa estar ligado** e o iPhone no **Wi-Fi**;
- abra o **SideStore** de vez em quando.

Se o app chegar a vencer, abra o SideStore, ligue o LocalDevVPN e toque em **Refresh All**. Não precisa de PC. Os saves e os jogos continuam lá.
**Não apague o app** (apagar apaga os saves). Por precaução, copie de vez em quando a pasta
*Arquivos > No meu iPhone > GBA Emu* (ela contém ROMs, Saves e States) para outro lugar.

---

## Quando o Claude corrigir algo (atualizar o projeto)
1. Substitua na pasta do projeto os arquivos que o Claude mandar (ou a pasta inteira, se vier um zip novo).
2. No GitHub Desktop aparecem as mudanças: escreva uma mensagem, clique em **Commit to main** e depois em **Push origin**.
3. O build roda sozinho. Repita a parte B e instale o `.ipa` novo pelo SideStore por cima do antigo (os dados ficam).

## Se o GitHub aposentar o Mac usado
O arquivo `.github/workflows/build-ios.yml` usa o Mac `macos-15`. Se algum dia o build falhar com "label not found" ou "image retired", troque `macos-15` por `macos-latest` nessa linha.
