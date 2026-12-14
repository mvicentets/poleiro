<p align="center"><img src="docs/imagens/icone.png" width="128" alt="Ícone do Poleiro: um passarinho pousado numa pílula preta"></p>

# Poleiro

**Uma "Dynamic Island" para o Mac.** Uma pílula com a hora fica no topo da tela, do tamanho da barra de menus.
Passe o mouse nela e ela abre: música, agenda, notas, arquivos, copiados, atalhos e a atividade do Mac.

App nativo (Swift/SwiftUI), leve (~1 MB) e sem conta: tudo fica no seu Mac.
Inspirado no [PixelPerch](https://github.com/Rover1218/PixelPerch), que faz algo parecido no Windows.

<p align="center">
  <img src="docs/imagens/pilula.png" width="420" alt="A pílula fechada no topo da tela, com a capa da música, a hora e o equalizador">
</p>
<p align="center">
  <img src="docs/imagens/music.png" width="640" alt="A ilha aberta na aba Música">
</p>

## Instalar

1. Baixe o **[Poleiro.zip](../../releases/latest/download/Poleiro.zip)** (página de [versões](../../releases)).
2. Abra o zip e arraste o **Poleiro** para a pasta **Aplicativos**.
3. Abra o Poleiro. Na primeira vez o macOS avisa que não pode verificar o desenvolvedor
   (o app não é assinado com um certificado pago da Apple). Para liberar:
   - abra **Ajustes do Sistema → Privacidade e Segurança**, role até o aviso sobre o Poleiro
     e clique em **Abrir Mesmo Assim**; ou
   - no Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Poleiro.app
     ```
4. Pronto: a pílula aparece no topo da tela principal. O ícone de cápsula na barra de menus tem
   **Abrir ao iniciar o Mac** e **Sair**.

Precisa do **macOS 14 (Sonoma) ou mais novo**. Funciona em Macs com chip Apple e com Intel.

## O que tem

| Aba | O que faz |
|---|---|
| **Música** | O que toca no Spotify ou no app Música: capa, barra de progresso (clique para pular) e controles. Clique na capa para ver a **playlist e o que vem a seguir**; clique numa música para tocá-la. |
| **Agenda** | Próximos compromissos do app Calendário (iCloud, Google… o que já estiver nele) e itens do app Lembretes, com caixinha para marcar como feito. |
| **Notas** | Bloco de notas que se salva sozinho e lembretes escritos do seu jeito: `ligar mãe 18h`, `dentista amanhã 9:30`, `chá em 5 min`, `academia 7 da noite`, `pagar conta dia 25/12`. |
| **Prateleira** | Arraste arquivos até a ilha; depois arraste-os para outra pasta ou app. Escolha se arrastar copia ou move. |
| **Copiados** | Histórico do que você copiou, com busca e itens fixos. Senhas de gerenciadores de senha são ignoradas. |
| **Atalhos** | Seus apps favoritos (botão +, ou arraste um app) e botões para Claude, ChatGPT, Gemini, Perplexity, Copilot e DeepSeek. |
| **Sistema** | Processador, memória, armazenamento e bateria. Clique num cartão para ver **o que está consumindo** (com ✕ para fechar o app) ou o tamanho das suas pastas. |

## Imagens

| | |
|---|---|
| ![Playlist e fila do Spotify](docs/imagens/playlist.png) | ![Agenda com Calendário e Lembretes](docs/imagens/agenda.png) |
| **Música:** playlist e o que vem a seguir | **Agenda:** Calendário e Lembretes da Apple |
| ![Notas e lembretes](docs/imagens/notes.png) | ![Prateleira de arquivos](docs/imagens/shelf.png) |
| **Notas:** bloco de notas e lembretes do seu jeito | **Prateleira:** arquivos à mão para arrastar |
| ![Histórico de copiados](docs/imagens/clipboard.png) | ![Atalhos de apps e IAs](docs/imagens/launcher.png) |
| **Copiados:** histórico com busca e itens fixos | **Atalhos:** seus apps e as IAs a um clique |
| ![Atividade do sistema](docs/imagens/system.png) | ![O que está usando o processador](docs/imagens/processos.png) |
| **Sistema:** processador, memória, disco e bateria | **Detalhe:** o que está consumindo, com ✕ para fechar |

<p align="center">
  <img src="docs/imagens/aviso.png" width="420" alt="Aviso de lembrete na pílula"><br>
  <sub>Na hora do lembrete, a pílula avisa com um som.</sub>
</p>

<sub>Imagens tiradas no modo demonstração (`POLEIRO_DEMO=1`), com músicas, arquivos e compromissos inventados.</sub>

## Permissões

O macOS pergunta uma vez por cada uma, quando você usa a função:

- **Automação (Spotify / Música)**: para mostrar a capa e usar os controles.
- **Calendários e Lembretes**: para a aba Agenda.
- **Mesa, Documentos e Downloads**: só se você abrir o detalhe do armazenamento.

## Playlist do Spotify (opcional)

O Spotify só mostra a fila e a playlist para apps conectados à sua conta, pela API oficial.
Cada pessoa conecta a própria conta uma vez (a ilha mostra estes passos):

1. Crie um app grátis no [painel de desenvolvedor do Spotify](https://developer.spotify.com/dashboard).
2. Em **Redirect URI** coloque `poleiro://spotify-callback` e marque **Web API**.
3. Cole o **Client ID** na ilha e clique em **Conectar**.

O login acontece no site do Spotify e a autorização fica num arquivo que só a sua conta do Mac pode ler. Com **Premium**, tocar uma música
da lista não faz a janela do Spotify aparecer; sem Premium funciona também, com uma piscada rápida do Spotify.
Playlists criadas pelo próprio Spotify ("This Is…", "Daily Mix", rádios) não podem ser lidas por apps novos;
nesses casos aparece só a fila.

## Privacidade

Sem conta, sem rastreamento. Notas, lembretes, prateleira, copiados e atalhos ficam em
`~/Library/Application Support/Poleiro`. O Poleiro só usa a internet para a capa do álbum do Spotify e,
se você conectar, para a API do Spotify.

## Compilar

Só precisa das Command Line Tools (`xcode-select --install`):

```bash
./build.sh          # build/Poleiro.app (universal)
./build.sh --zip    # também dist/Poleiro.zip
```

O ícone é desenhado por código em `icon/make-icon.swift`.

## Licença

[MIT](LICENSE)
