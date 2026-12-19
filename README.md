# LaunchPad

Um Launchpad clássico para o macOS 26+, nativo (Swift 6, SwiftUI + AppKit), sem dependências externas.
Grade de apps em tela cheia com páginas, busca, pastas, arrastar e soltar, modo editar com tremer, ordenação automática,
atalho global, ícone na barra de menus e no Dock.

> *A classic-style Launchpad for macOS 26+, written in Swift with no dependencies. The UI is in Portuguese (pt-BR).
> Download the DMG from Releases, or build it yourself with the Command Line Tools (no Xcode needed).*

## Download

Baixe o `.dmg` mais recente em **[Releases](../../releases)**, abra e arraste o **LaunchPad** para **Aplicativos**.

- Requer **macOS 26 ou mais novo** e **Mac com Apple Silicon** (arm64).
- O app não é assinado com certificado de desenvolvedor da Apple nem autenticado (notarizado). Na primeira vez,
  clique com o botão direito no LaunchPad em Aplicativos → **Abrir** → **Abrir**. Se o macOS ainda bloquear:
  ```bash
  xattr -dr com.apple.quarantine /Applications/LaunchPad.app
  ```
- Atalho padrão: **⌥ Espaço**. Ajustes: **⌘ ,** com o launcher aberto, ou pelo ícone na barra de menus.

### Atualizações

Em **Ajustes → Sobre → Buscar atualizações…** (também no menu do app e no ícone da barra de menus). O LaunchPad
consulta a última release deste repositório no GitHub e, se houver versão nova, baixa o DMG, confere o SHA-256
publicado, troca o app e reabre. A rede só é usada quando você clica. Em forks, aponte a chave
`LaunchPadUpdateRepo` do `Resources/Info.plist` para o seu repositório (`dono/repo`).

## Busca

Digite com o launcher aberto. A busca entende iniciais ("vsc" → Visual Studio Code), começo de palavras e
**erros de digitação**: troca por tecla vizinha no teclado, letra esquecida, letra dobrada ou duas letras
invertidas ("Whatsaoo" → WhatsApp, "spotfy" → Spotify, "calculafora" → Calculadora). Os nomes dos apps instalados
servem de dicionário; resultados com erro só aparecem quando nada casa exatamente.

## Logo

A logo **LP** tem variante clara e escura. Em **Ajustes → Aparência → Variação**, escolha seguir o sistema,
clara ou escura. As imagens de origem ficam em `icons-src/lp/`; para refazer os ícones, rode `scripts/make-icons.sh`.

## Fundo do launcher

Em **Ajustes → Aparência → Fundo**:

| Opção | O que faz |
|---|---|
| Papel de parede desfocado | O papel de parede atual do Mac, desfocado e levemente escurecido. |
| Papel de parede original | O papel de parede exatamente como está. As pastas e arquivos da mesa **não** aparecem. |
| Imagem escolhida | Uma foto ou um vídeo seu (do vídeo vale o 1º quadro), nítida ou desfocada. O app guarda uma cópia e não pede permissão nenhuma. |
| Cor ou degradê | Cor sólida, degradê linear (com direção) ou radial, com 2 ou 3 cores. Há alguns prontos. |

"Escurecer o fundo" ajusta o véu escuro em qualquer modo.

Papéis de parede em **vídeo** de outros apps (por exemplo, os animados) ficam em pastas protegidas que o LaunchPad
não pode ler. Nesse caso o app pede a permissão de **Gravação de Tela** e captura **só a janela do papel de parede**
(nunca os ícones da mesa nem outras janelas). A imagem é atualizada cada vez que o launcher fecha e substitui a
anterior (não acumula). Se preferir não dar essa permissão, use **Imagem escolhida** com uma cópia do vídeo ou um print dele.

## Compilar

Só as Command Line Tools bastam (`xcode-select --install`); o Xcode não é necessário.

```bash
scripts/build-app.sh      # compila (release, arm64), monta e assina build/LaunchPad.app
swift test                # testes do núcleo (Swift Testing)
scripts/install.sh        # copia para /Applications e abre
scripts/make-dmg.sh       # gera dist/LaunchPad-<versão>.dmg
```

Assinatura: o `build-app.sh` usa a identidade **"LaunchPad Dev"** do Keychain se existir; sem ela, assina ad-hoc.
Com assinatura ad-hoc as permissões (Gravação de Tela, Automação) são pedidas de novo a cada build, porque o macOS
vê um app "novo". Para evitar, crie um certificado autoassinado de assinatura de código chamado `LaunchPad Dev`
no Acesso às Chaves.

### Ferramentas de verificação

```bash
build/LaunchPad.app/Contents/MacOS/LaunchPad --selftest --out /tmp/lp-selftest   # autoverificação fora da tela (relatório + PNGs)
build/LaunchPad.app/Contents/MacOS/LaunchPad --dump-layout                       # mostra o layout importado do Launchpad do sistema

# Estresse na tela real, com uma cópia do layout: rola, abre/fecha e mostra a memória a cada segundo.
mkdir -p /tmp/lp-data && cp ~/Library/Application\ Support/LaunchPad/layout.json /tmp/lp-data/
LAUNCHPAD_DATA_DIR=/tmp/lp-data LAUNCHPAD_HOTKEY="ctrl+opt+shift+l" LAUNCHPAD_STRESS=60 LAUNCHPAD_STRESS_MODE=fuzz \
  build/LaunchPad.app/Contents/MacOS/LaunchPad
```

`LAUNCHPAD_STRESS_IMAGE="<arquivo>"` (ou `"<arquivo>|nitido"`) testa o fundo com imagem escolhida sem gravar os ajustes.
`LAUNCHPAD_STRESS_MODE` aceita `fuzz`, `edit`, `folder`, `idle` e `hidden` (combináveis com vírgula).

## Estrutura

- `Sources/LaunchPadCore` — lógica pura e testável: modelo, varredura de apps, layout e desfazer, importação do
  Launchpad do sistema, busca, geometria da grade, ajustes.
- `Sources/LaunchPadApp` — app (AppKit + SwiftUI): janela do launcher, desenho da grade, gestos, Ajustes, atalho.
- `Plugins/DockTile` — extensão do ícone do Dock (troca de logo).
- `Tests/LaunchPadCoreTests` — testes do núcleo.
- `PLANO-LAUNCHPAD.md` — especificação original e decisões de projeto.

Dados ficam em `~/Library/Application Support/LaunchPad/` (layout em JSON) e as preferências em
`defaults read dev.raul.launchpad`.

## Contribuir

Forks e pull requests são bem-vindos. Para personalizar, mude o `CFBundleIdentifier` em `Resources/Info.plist`
para não conflitar com esta versão. Antes de abrir um PR, rode `swift test` e o `--selftest`.

## Licença

[MIT](LICENSE). Projeto independente, sem relação com a Apple. "Launchpad" é marca da Apple Inc.
