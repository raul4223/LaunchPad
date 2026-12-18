# PLANO — LaunchPad (launcher estilo Launchpad para macOS, uso pessoal)

> **Para o agente executor:** este arquivo é a especificação. Siga as fases e os gates na ordem, sem transformá-lo em outro plano. Onde estiver escrito "decisão do plano", não reabra a discussão; onde estiver "verificar antes", confirme na máquina antes de codar. Responda ao Raul em português (BR).

Data: 2026-11-09

---

## 1. Objetivo

Criar um app nativo de macOS, em Swift, para uso pessoal do Raul, que reproduz a experiência do Launchpad clássico (removido pela Apple no macOS 26) com **todas as funções** que o LaunchOS (https://launchosapp.com) oferece, inclusive as que lá são do plano Pro. No nosso app **não existe plano, licença, trial nem bloqueio**: tudo está sempre ligado.

**Sucesso =** o Raul instala `LaunchPad.app` em `/Applications`, abre por atalho / F4 / gesto / canto de tela / Dock / barra de menus, e encontra uma grade de apps igual em aparência e comportamento ao Launchpad clássico com visual Liquid Glass, com todas as funções da seção 4 funcionando.

### Não-objetivos
- Distribuir, vender ou publicar o app. É só para esta máquina.
- Sistema de licença, ativação, trial, telemetria, analytics, atualizador automático (Sparkle), feedback, 20 idiomas. Nada disso entra.
- Suporte a macOS anterior ao 26.

### Regras de implementação independente (obrigatórias)
O app é uma **implementação própria**. O LaunchOS instalado em `/Applications/LaunchOS.app` serve só como referência de comportamento observável (usar e olhar).
- **Não** copiar, extrair, descompilar ou desmontar nada do bundle do LaunchOS: binário, `Assets.car`, ícones, sons, vídeos, modelo Core Data, textos.
- **Não** mexer na licença/trial do LaunchOS nem em seus arquivos de preferências.
- **Não** usar o nome "LaunchOS", o logo ou os ícones deles. Nome do nosso app: **LaunchPad**. Bundle id: `dev.raul.launchpad`.
- Todos os textos da interface são escritos por nós, em pt-BR.
- Ícones do app: **somente** os dois PNGs que o Raul deixou na pasta (seção 6).

---

## 2. Ambiente verificado (2026-11-09)

| Item | Estado |
|---|---|
| macOS | 27.2 (build 26B123), Apple Silicon (arm64) |
| Swift | 6.4.2, via **Command Line Tools apenas** |
| Xcode | **não instalado** (`xcodebuild` e `actool` indisponíveis) |
| Disponíveis | `swift build`, `iconutil`, `sips`, `codesign`, SDK em `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk` |
| Banco do Launchpad antigo | **existe**: `$(getconf DARWIN_USER_DIR)com.apple.dock.launchpad/db/db` |
| LaunchOS | instalado (v2.5.0), atalho global dele hoje = ⌥Espaço |
| Pasta do projeto | só os 2 PNGs de ícone; não é repositório git |

**Consequência (decisão do plano):** projeto em **Swift Package Manager**, sem `.xcodeproj`, sem asset catalog compilado. O `.app` é montado por script. Não pedir ao Raul para instalar o Xcode.

---

## 3. Arquitetura

### 3.1 Stack
- Swift 6, alvo `macOS 26`. AppKit para janelas, eventos globais e integração com o sistema; SwiftUI para o conteúdo (grade, pastas, ajustes), usando as APIs Liquid Glass (`glassEffect`, `GlassEffectContainer`).
- **Zero dependências externas** (decisão do plano). Atalho global via Carbon `RegisterEventHotKey` com gravador próprio; nada de pacotes cujo `Bundle.module` complique a montagem manual do `.app`.
- Persistência: layout em **JSON** com escrita atômica em `~/Library/Application Support/LaunchPad/layout.json` (+ `layout.bak.json` rotativo); ajustes em `UserDefaults`; cache de ícones em `~/Library/Caches/dev.raul.launchpad/`.

### 3.2 Estrutura do pacote
```
LaunchPad/
├── Package.swift
├── PLANO-LAUNCHPAD.md
├── icons-src/                      # os 2 PNGs originais, renomeados (dark.png, light.png)
├── Resources/
│   ├── Info.plist
│   ├── AppIcon.icns                # gerado pelo script (variante padrão)
│   ├── AppIconDark.png / AppIconLight.png   # 1024px com alfa, para troca em runtime
│   └── pt-BR.lproj/Localizable.strings
├── scripts/
│   ├── make-icons.sh               # recorte + iconset + icns
│   ├── build-app.sh                # swift build -c release → monta .app → assina
│   └── install.sh                  # copia para /Applications e abre
├── Sources/
│   ├── LaunchPadCore/              # lógica pura, sem UI, testável
│   │   ├── Model/        (AppItem, Folder, Page, Layout, Settings)
│   │   ├── Scan/         (AppScanner, AppSources, Dedup, FSWatcher)
│   │   ├── Layout/       (LayoutStore, LayoutEngine, Reorganizer, Sorting)
│   │   ├── Search/       (FuzzyMatcher)
│   │   ├── Import/       (SystemLaunchpadImporter, BackupCodec)
│   │   └── Uninstall/    (LeftoverFinder, Trasher)
│   ├── LaunchPadApp/               # executável
│   │   ├── App/          (main, AppDelegate, AppState)
│   │   ├── Window/       (LauncherPanel, FullscreenController, WindowModeController, ScreenPicker)
│   │   ├── Triggers/     (HotKey, F4Tap, HotCorners, TrackpadPinch, StatusItem, DockIntegration)
│   │   ├── Grid/         (GridView, PagedContainer, ScrollContainer, IconCell, DragController, SelectionController, PageDots, SearchField)
│   │   ├── Folder/       (FolderOverlay, FolderPreviewIcon)
│   │   ├── Menus/        (AppMenu, FolderMenu, BackgroundMenu)
│   │   ├── Settings/     (janela de Ajustes: Geral, Interface, Layout, Aplicativos, Avançado, Sobre)
│   │   ├── Onboarding/
│   │   └── UninstallUI/
│   └── CoreCheck/                  # executável de asserts, caso `swift test` não funcione só com CLT
└── Tests/LaunchPadCoreTests/
```

### 3.3 Modelo de dados
```swift
struct AppItem   { id: UUID; bundleID: String?; path: String; defaultName: String;
                   alias: String?; hidden: Bool; category: String?;   // LSApplicationCategoryType
                   dateAdded: Date?; lastUsed: Date?; launchCount: Int; isAlias: Bool }
struct Folder    { id: UUID; name: String; pages: [[UUID]] }           // ids de AppItem
enum   Slot      { case app(UUID), folder(UUID), empty }
struct Page      { id: UUID; slots: [Slot] }
struct Layout    { version: Int; pages: [Page]; apps: [UUID: AppItem]; folders: [UUID: Folder] }
```
- Um app aparece **uma única vez** (na grade ou dentro de uma pasta). Apps ocultos ficam em `apps` mas fora de `pages`.
- `LayoutStore` é a única fonte de verdade (`@Observable`), com `undo` de 1 nível para operações destrutivas (reorganizar, importar, desagrupar tudo) e gravação com debounce de 300 ms.
- Reconciliação a cada scan: app novo → fim da última página (cria página se cheia); app removido do disco → sai do layout; pasta que fica com 1 app → dissolve.

### 3.4 Montagem do `.app` (sem Xcode)
`scripts/build-app.sh`:
1. `swift build -c release --arch arm64`
2. Montar `build/LaunchPad.app/Contents/{MacOS,Resources}`; copiar binário, `Info.plist`, `AppIcon.icns`, PNGs, `pt-BR.lproj`.
3. `Info.plist`: `CFBundleIdentifier=dev.raul.launchpad`, `CFBundleName=LaunchPad`, `CFBundleIconFile=AppIcon`, `LSMinimumSystemVersion=26.0`, `LSUIElement=true`, `NSHighResolutionCapable=true`, `NSPrincipalClass=NSApplication`, `LSApplicationCategoryType=public.app-category.productivity`, `NSAppleEventsUsageDescription` (texto próprio), `CFBundleDevelopmentRegion=pt-BR`, UTI exportado `dev.raul.launchpad.backup` com extensão `.launchpadbackup`.
4. Assinar. **Armadilha:** assinatura ad-hoc (`codesign -s -`) muda a cada build e o macOS **zera as permissões** (Acessibilidade, Acesso Total ao Disco) do app. Por isso: criar uma vez um certificado autoassinado de assinatura de código chamado `LaunchPad Dev` no Keychain de login (o script tenta `security find-identity`; se não achar, cai para ad-hoc e avisa). Criar o certificado altera o Keychain: **pedir confirmação ao Raul antes** e documentar o passo manual pelo Acesso às Chaves se a criação por linha de comando falhar.
5. `scripts/install.sh` copia para `/Applications/LaunchPad.app` (encerra a instância em execução antes) e abre.

---

## 4. Inventário de funcionalidades (paridade)

Levantado do site, da página `/features` e do uso do app instalado. **Todas entram, sem bloqueio.** A coluna "Fase" aponta para a seção 7.

### 4.1 Abrir e fechar
| # | Função | Como implementar | Fase |
|---|---|---|---|
| A1 | Abrir pelo ícone do Dock | `applicationShouldHandleReopen` alterna abrir/fechar | 2 |
| A2 | Ícone na barra de menus (liga/desliga) | `NSStatusItem`, clique esquerdo alterna, direito abre menu | 2 |
| A3 | Atalho global configurável | Carbon `RegisterEventHotKey` + gravador próprio; avisar conflito com atalhos do sistema. Padrão **⌥Espaço** (o LaunchOS usa o mesmo: fechar o LaunchOS durante os testes) | 2 |
| A4 | Tecla F4 | `CGEventTap` (precisa de Acessibilidade) capturando a tecla e consumindo o evento. Teclados antigos mandam a tecla Launchpad (keycode 131), os novos mandam Spotlight (177). **Verificar antes** com um logger de keycodes no teclado do Raul | 6 |
| A5 | Gesto de pinça no trackpad | Framework privado `MultitouchSupport` (`MTDeviceCreateList`, `MTRegisterContactFrameCallback`) carregado via `dlopen`. Opções: desligado · 3 dedos · 4 ou 5 dedos · 5 dedos. Pinça = distância média ao centroide diminuindo; abrir os dedos = fechar | 6 |
| A6 | Animação acompanha o gesto | Durante a pinça lenta, opacidade e escala seguem o progresso (0→1); ao soltar, completa ou cancela conforme o limiar (~50%) | 6 |
| A7 | Cantos de tela | Monitor global de `mouseMoved`; canto escolhido (4 opções + desligado), espera de ~150 ms, só cantos que não encostam em outro monitor. Ler `com.apple.dock wvous-*-corner` e avisar conflito com o Hot Corner do sistema | 6 |
| A8 | Fechar | Clique em área vazia (configurável) · Esc · repetir a ação de abrir · gesto de abrir os dedos · ao abrir um app | 2 |
| A9 | Menu do Dock com apps | `applicationDockMenu`: todos os apps em ordem alfabética, ou só recentes; opção desligado | 6 |
| A10 | Mostrar/ocultar ícone no Dock | `NSApp.setActivationPolicy(.regular / .accessory)` | 6 |
| A11 | Iniciar no login | `SMAppService.mainApp.register()` | 6 |

### 4.2 Navegação
| # | Função | Como implementar | Fase |
|---|---|---|---|
| B1 | Modo paginado horizontal (padrão) | Container próprio com offset contínuo e mola ao soltar | 2 |
| B2 | Modo rolagem vertical | `ScrollView` + grade preguiçosa, mesma célula | 5 |
| B3 | Roda do mouse troca página | Acumular delta; 1 página por "gesto" (debounce por fase/tempo) para mouses de roda lisa e de passos | 2 |
| B4 | Botões laterais do mouse | `otherMouseDown` botões 3/4 → página anterior/próxima | 2 |
| B5 | Arrastar o fundo troca página | Offset segue o cursor | 2 |
| B6 | Deslizar no trackpad | `scrollWheel` com `phase`; offset segue o dedo; respeita Rolagem Natural | 2 |
| B7 | Página automática ao arrastar app até a borda | Timer de ~600 ms na borda; passar da última cria página nova | 3 |
| B8 | Lembrar posição | Opções: retomar onde parou · sempre página principal · voltar à principal após 5 s / 15 s / 30 s / 1 min / 5 min | 5 |
| B9 | Indicador de páginas (pontinhos) clicável | — | 2 |

### 4.3 Teclado e busca
| # | Função | Detalhe | Fase |
|---|---|---|---|
| C1 | Setas movem o destaque | No paginado pula para a página do item; na rolagem centraliza o item | 2 |
| C2 | ⌘← / ⌘→ | Troca de página; passar do fim da página com as setas vira a página | 2 |
| C3 | Enter | Abre app ou pasta destacada; ao entrar na pasta, o 1º app fica destacado | 2 |
| C4 | Esc em cascata | cancela arrasto → cancela renomear → limpa busca → fecha pasta → fecha o launcher | 2 |
| C5 | ⌘, e ⌘Q | Ajustes e sair (com confirmação "não abrirá mais por atalho") | 2 |
| C6 | Digitar para buscar | Campo focado ao abrir; resultado em tempo real; Enter abre o 1º | 2 |
| C7 | Lógica de busca | Casa nome exibido, nome padrão e apelido; prefixo > iniciais ("vsc"→Visual Studio Code) > camelCase > substring; ignora acentos e caixa; ordena por qualidade | 2 |
| C8 | Mostrar apps ocultos na busca | Ajuste liga/desliga | 5 |

### 4.4 Gerenciamento de apps
| # | Função | Detalhe | Fase |
|---|---|---|---|
| D1 | Ordenação | Personalizada (manual) · Nome · Data de adição · Data da última abertura · Frequência de uso; crescente/decrescente; "ordenar também dentro das pastas". Arrastar só reordena no modo Personalizada (mostrar aviso nos outros) | 5 |
| D2 | Frequência de uso | **Decisão do plano:** contador próprio (lançamentos pelo app + `NSWorkspace.didActivateApplicationNotification` enquanto o LaunchPad roda). Não exige Acesso Total ao Disco | 5 |
| D3 | Datas | `kMDItemDateAdded` e `kMDItemLastUsedDate` via `MDItem`; fallback para datas do arquivo | 5 |
| D4 | Arrastar para reordenar | Prévia contínua: os vizinhos abrem espaço com animação; sem saltos de linha (histerese de ~30% da célula antes de trocar o alvo) | 3 |
| D5 | Multisseleção | ⌘+clique e ⌘+arrastar retângulo; contador "N itens selecionados"; arrastar o grupo, mover para pasta, juntar em nova pasta, ocultar em lote; "Selecionar tudo" | 5 |
| D6 | Arrastar para o Dock | Quando o arrasto sai da grade pela borda do Dock, iniciar `NSDraggingSession` com a URL do `.app`; o Dock aceita como soltar de arquivo | 3 |
| D7 | Adicionar ao Dock (menu) | Editar `persistent-apps` de `com.apple.dock` via `CFPreferences` + `killall Dock`. **Pedir confirmação ao Raul na 1ª vez** (reinicia o Dock) | 6 |
| D8 | Renomear (apelido) | Edição no lugar; apelido vazio volta ao nome padrão | 4 |
| D9 | Ocultar / reexibir | Pelo menu de contexto; lista de ocultos em Ajustes → Aplicativos | 5 |
| D10 | Desinstalação completa | Seção 5.3 | 7 |
| D11 | Reorganizar layout | Seção 5.2 | 5 |
| D12 | Atualização automática | FSEvents nas pastas-fonte; app instalado/removido aparece/some sem reabrir | 1 |

### 4.5 Pastas
| # | Função | Fase |
|---|---|---|
| E1 | Soltar um app sobre outro cria pasta (nome sugerido pela categoria do 1º app, senão "Sem título") | 4 |
| E2 | Soltar no centro de uma pasta adiciona; segurar sobre ela abre a pasta para escolher posição | 4 |
| E3 | Abrir com clique/Enter; fechar com Esc ou clique fora; animação de expandir/recolher a partir do ícone | 4 |
| E4 | Renomear clicando no título aberto ou pelo menu | 4 |
| E5 | Dissolver: automático com 1 app restante; manual pelo menu; apps voltam perto da posição da pasta | 4 |
| E6 | Pasta com várias páginas internas (grade 7×5 no clássico; aqui segue proporção da grade) | 4 |
| E7 | Ícone de pasta = miniatura 3×3 dos primeiros apps sobre vidro; rerenderiza quando o conteúdo muda | 4 |
| E8 | Arrastar app para fora da pasta (sair da área da pasta fecha a pasta e continua o arrasto na grade) | 4 |

### 4.6 Menus de contexto
- **App:** Abrir · Mostrar no Finder · Obter Informações · Mover para → (pastas / Nova pasta) · Renomear · Ocultar · Adicionar ao Dock · Desinstalar…
- **Pasta:** Renomear · Desagrupar
- **Seleção múltipla:** Juntar em nova pasta · Juntar em "X" · Mover para → · Ocultar · Limpar seleção
- **Área vazia / botão de menu ao lado da busca:** Ajustes… · Ordenar por → · Navegação → (Paginado / Rolagem) · Modo → (Tela cheia / Janela) · Selecionar · Reorganizar layout… · Sair

### 4.7 Modos de janela, grade e monitores
| # | Função | Detalhe | Fase |
|---|---|---|---|
| F1 | Tela cheia (padrão) | `NSPanel` sem borda cobrindo `screen.frame`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]`, nível logo abaixo do Dock (Dock continua visível por cima, como no clássico) | 2 |
| F2 | Modo janela | Painel de vidro central, cantos arredondados, redimensionável, mesma grade/pastas/ordenação | 5 |
| F3 | Ocultar o Dock enquanto visível | `NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]` enquanto o painel está ativo | 5 |
| F4 | Grade configurável | Colunas (4–12) e linhas (3–8) independentes; padrão 7×5 | 5 |
| F5 | Tamanho automático | Tamanho do ícone = função da área útil, da grade e do espaço do Dock; limitar largura máxima do conteúdo em telas grandes | 2 |
| F6 | Monitor | Abrir em: tela principal · tela ativa · tela do cursor · tela do Dock; recalcular ao mudar a configuração de telas (`didChangeScreenParametersNotification`) | 5 |

### 4.8 Aparência
| # | Função | Detalhe | Fase |
|---|---|---|---|
| G1 | Fundo: papel de parede do sistema | `NSVisualEffectView` (`behindWindow`) + véu escuro; opção "Desfocar papel de parede" liga/desliga (desligado = fundo quase transparente com véu leve) | 2 / 5 |
| G2 | Fundo: vidro | Liquid Glass com intensidade de material ajustável (slider) | 5 |
| G3 | Ocultar nomes | De apps e de pastas, separadamente | 5 |
| G4 | Ícone do app | Variante Escura / Clara / Seguir o sistema (seção 6) | 6 |
| G5 | Ícone da barra de menus | Escolha entre 2–3 glifos (SF Symbols `square.grid.3x3.fill`, `circle.grid.3x3.fill`) ou oculto | 6 |
| G6 | Ícones seguem o modo do sistema | Usar `NSWorkspace.shared.icon(forFile:)` (já devolve a variante escura/tingida); limpar cache ao mudar aparência (`AppleInterfaceThemeChangedNotification`) | 5 |
| G7 | Calendário dinâmico | Ícone do Calendário com dia/mês atuais desenhados por nós; atualizar à meia-noite | 8 |

### 4.9 Dados
| # | Função | Detalhe | Fase |
|---|---|---|---|
| H1 | Importar layout do Launchpad do sistema | Seção 5.1 | 1 |
| H2 | Backup: exportar / importar | Arquivo `.launchpadbackup` (JSON: layout + ajustes + versão); confirmar antes de sobrescrever | 5 |
| H3 | Restaurar padrão | Zera layout (alfabético) com confirmação e undo | 5 |
| H4 | Fontes de apps | Padrão: `/Applications`, `/System/Applications`, `/System/Applications/Utilities`, `~/Applications`, `/System/Library/CoreServices/Applications`. Pastas extras adicionáveis (discos externos, etc.) com security-scoped bookmark desnecessário (app não é sandbox) | 1 / 5 |
| H5 | Deduplicação | Por caminho real resolvido + bundle id; ignorar `.app` dentro de outro `.app`; subpastas até 2 níveis | 1 |
| H6 | Apps por alias | Resolver alias/symlink de `.app`; marcar `isAlias` (desinstalar remove só o alias) | 1 |
| H7 | (Opcional) Importar o layout atual do LaunchOS | Só se o Raul quiser: ler **uma cópia** do banco de dados dele em modo somente leitura e mapear páginas/pastas. Dados do próprio usuário; não tocar no original. Perguntar antes | 8 |

### 4.10 Primeira execução
Assistente em 4 telas: boas-vindas → escolher modo (Tela cheia / Janela) → origem do layout (Importar Launchpad do sistema / Começar do zero) → "Manter no Dock" + atalho. Reabrível em Ajustes → Avançado.

### 4.11 Janela de Ajustes (pt-BR)
- **Geral:** iniciar no login · mostrar ícone no Dock · ícone da barra de menus · menu do Dock (desligado/todos/recentes) · ícone do app
- **Interface:** modo de exibição · navegação · lembrar posição · exibir em (monitor) · fundo (papel de parede/vidro, desfoque, intensidade) · ocultar nomes · ocultar Dock · fechar ao clicar em área vazia
- **Layout:** grade (colunas × linhas) · ordenar por · posição das pastas · reorganizar layout… · preencher espaços vazios
- **Aplicativos:** fontes de apps · apps ocultos · mostrar ocultos na busca
- **Acionamento:** atalho · F4 · gesto do trackpad · canto de tela (com estado das permissões e botão "Conceder")
- **Avançado:** backup exportar/importar · importar Launchpad do sistema · restaurar padrão · logs · refazer assistente
- **Sobre:** versão e nota "app pessoal"

---

## 5. Mecânicas que precisam de cuidado

### 5.1 Importação do Launchpad do sistema
- Origem: `$(getconf DARWIN_USER_DIR)com.apple.dock.launchpad/db/db` (SQLite). **Copiar** `db`, `db-wal`, `db-shm` para um diretório temporário e abrir a cópia em modo somente leitura (`sqlite3` do sistema via `libsqlite3`).
- **Verificar antes:** rodar `.schema` na cópia. Estrutura esperada: `items(rowid, uuid, flags, type, parent_id, ordering)`, `apps(item_id, title, bundleid, …)`, `groups(item_id, title, …)`; `type`: 1 = raiz, 2 = pasta, 3 = página, 4 = app. Hierarquia: raiz → páginas → (app | pasta → páginas → apps), ordenada por `ordering`. Ignorar as páginas/raízes "holding" (ids de sistema, normalmente `rowid` ≤ 6 e raízes extras).
- Mapear por `bundleid` para os apps encontrados no scan; apps do banco que não existem mais são descartados; apps instalados que não estão no banco vão para o fim.
- Se a grade importada exceder a grade atual, redistribuir e avisar ("grade A×B ajustada para C×D").

### 5.2 Reorganizar layout
Diálogo com regras, aplicado a: página atual · páginas selecionadas · todas as páginas.
- **Ordenar por:** ordem atual · nome · data de adição · data de uso · frequência · tipo (categoria) · cor do ícone (matiz dominante via `CIAreaAverage`; "branco → vermelho" / "vermelho → branco").
- **Ordem:** crescente/decrescente · mais novo/mais antigo · mais/menos usado.
- **Posição das pastas:** antes dos apps · depois dos apps · misturadas.
- **Posição dos apps da Apple:** antes dos outros · depois dos outros · misturados.
- **Reorganizar entre páginas:** trata tudo como um layout só, movendo itens entre páginas.
- **Preencher espaços vazios:** puxa itens para frente conforme linhas × colunas.
- **Desagrupar todas as pastas:** apps vão para o fim da página de origem; se encher, transbordam para a próxima.
- Sempre: aviso "vai substituir o layout atual", link para exportar backup, e undo de 1 nível.

### 5.3 Desinstalação completa (operação destrutiva — regras rígidas)
1. Só **mover para o Lixo** (`FileManager.trashItem`). Nunca `rm`, nunca apagar definitivo.
2. Recusar: apps em `/System`, apps da Apple protegidos, o próprio LaunchPad. App em execução → perguntar "Encerrar" / "Forçar encerramento" antes.
3. Alias → remove só o arquivo de alias, sem varrer sobras.
4. Varredura de sobras por **bundle id exato** (e por nome do app só em correspondência exata de componente de caminho), nestas pastas: `~/Library/{Application Support, Caches, Preferences, Containers, Group Containers, Saved Application State, HTTPStorages, WebKit, Logs, Application Scripts, Cookies, LaunchAgents}`, `/Library/{Application Support, Caches, Preferences, LaunchAgents, LaunchDaemons, PreferencePanes}`, relatórios de falha em `~/Library/Logs/DiagnosticReports`. Group Containers: casar pelo sufixo do bundle id / team id lido da assinatura do app.
5. Mostrar a lista agrupada por tipo, com tamanho e caixa de seleção por item; **nada é removido sem o clique em "Mover para o Lixo"**.
6. Itens protegidos: listar e pedir senha de administrador pelo diálogo do sistema (`NSAppleScript` → `do shell script … with administrator privileges` executando um `mv` para o Lixo do usuário). Itens que falharem: informar a contagem e sugerir remover pelo Finder.
7. `Containers` exige Acesso Total ao Disco: detectar (tentar ler `~/Library/Containers/com.apple.Safari`), explicar e abrir o painel de Privacidade. Sem a permissão, a função continua funcionando com o que consegue ler.
8. **Durante o desenvolvimento, testar só com um app descartável criado para isso** (um `.app` falso com bundle id `dev.raul.lixo-teste` e arquivos falsos nas pastas acima). Não desinstalar apps reais do Raul.

### 5.4 Permissões
| Permissão | Para quê | Sem ela |
|---|---|---|
| Acessibilidade | Tecla F4 (event tap) | F4 desativado, resto funciona |
| Acesso Total ao Disco | Sobras em `Containers` na desinstalação | varredura parcial |
| Automação (Finder) | "Obter Informações" | item de menu desabilitado |
O gesto de trackpad e os cantos de tela não devem exigir permissão; se exigirem na prática, documentar no relatório. O app nunca pede permissão ao iniciar: só quando o Raul liga a função correspondente.

### 5.5 Desempenho (meta: 120 Hz sem engasgo)
- Ícones renderizados uma vez no tamanho exato da célula (@2x) e guardados em cache de memória + disco; nada de redimensionar `NSImage` a cada frame.
- Só as páginas atual ± 1 ficam montadas.
- Animações por `CALayer`/transform, sem relayout por frame.
- Janela criada uma vez e reaproveitada (mostrar/ocultar), para abrir em < 100 ms.
- **Se a grade em SwiftUI não segurar 120 Hz no arrasto**, trocar apenas `Grid/` por uma `NSView` com `CALayer` por célula, mantendo o `LayoutStore`. Registrar a troca no relatório.

---

## 6. Ícones do app

Arquivos fornecidos (1254×1254, **sem canal alfa**):
- `Imagem do ChatGPT 9 de nov. de 2026, 19_53_31-1.png` → variante **escura** (fundo preto)
- `Imagem do ChatGPT 9 de nov. de 2026, 19_53_31-2.png` → variante **clara** (fundo branco)

Passos (`scripts/make-icons.sh`, com um utilitário Swift pequeno usando CoreGraphics):
1. Mover os originais para `icons-src/dark.png` e `icons-src/light.png` (não apagar os originais).
2. Recortar por **geometria**, não por cor: máscara de superelipse (squircle contínuo) ajustada ao contorno do ícone (aprox. de 90 a 1165 px em cada eixo; medir a borda real por varredura de luminância). Isso remove o fundo preto/branco e a sombra externa.
3. Reposicionar em tela de 1024×1024 com o squircle ocupando 824×824 centralizado (margem padrão de ícone macOS), fundo transparente.
4. Gerar `AppIcon.iconset` (16, 32, 128, 256, 512 e @2x) com `sips`, depois `iconutil -c icns`.
5. `AppIcon.icns` padrão = variante **escura**. As duas variantes em 1024 px vão para `Resources/`.
6. Em execução: Ajustes → Geral → Ícone do app (Escuro / Claro / Seguir o sistema) aplica `NSApp.applicationIconImage`. Limitação aceita: com o app fechado, o Dock mostra a variante do `.icns`.
7. Conferir visualmente no Dock e no Finder: sem borda preta/branca, sem serrilhado.

Barra de menus: SF Symbol em modo template (não usar os PNGs).

---

## 7. Fases de execução

Cada fase termina num **gate**: rodar `scripts/build-app.sh`, abrir o app e provar os itens listados (captura de tela ou saída de comando). Não avançar com gate falhando. Sem commit/push sem pedido do Raul (sugerir `git init` na fase 0 e perguntar).

### Fase 0 — Esqueleto e empacotamento
- `Package.swift` (targets `LaunchPadCore`, `LaunchPadApp`, `CoreCheck`, testes), `Info.plist`, scripts, ícones (seção 6).
- App mínimo: `LSUIElement`, item na barra de menus com "Sair".
- **Gate:** `build/LaunchPad.app` abre, ícone correto no Finder (as duas variantes recortadas conferidas), `codesign -dv` ok, item aparece na barra de menus.

### Fase 1 — Núcleo de dados
- `AppScanner` (H4–H6), `FSWatcher` (D12), `LayoutStore` + reconciliação, `SystemLaunchpadImporter` (5.1), `FuzzyMatcher` (C7), `BackupCodec`.
- Testes de unidade (ou `CoreCheck`): dedup, reconciliação, dissolução de pasta, importação a partir de um banco de exemplo criado no teste, ranking da busca.
- **Gate:** comando de depuração `LaunchPad --dump-layout` imprime o layout importado do banco real do Raul, com contagem de páginas/pastas/apps coerente com `ls /Applications`.

### Fase 2 — Launcher em tela cheia, navegação, teclado, busca
- Painel (F1), fundo (G1), grade com tamanho automático (F5), paginação por todos os meios (B1, B3–B6, B9), abrir app com animação, fechar (A8), Dock/barra de menus/atalho (A1–A3), teclado e busca (C1–C7).
- **Gate:** vídeo curto ou sequência de capturas: abrir com ⌥Espaço, paginar com trackpad/roda/setas, buscar "saf" + Enter abre o Safari, Esc fecha. Abertura percebida como instantânea.

### Fase 3 — Arrastar e soltar
- Modo "tremer" ao segurar o clique, reordenação com prévia (D4), página automática na borda (B7), nova página ao passar do fim, arrastar para o Dock (D6), Esc cancela.
- **Gate:** mover um app da página 1 para a 3 e de volta; layout persiste após reiniciar o app; arrasto sem saltos de linha.

### Fase 4 — Pastas e renomear
- E1–E8, D8, menus de contexto de app e pasta (4.6).
- **Gate:** criar pasta arrastando, renomear, adicionar 3º app, tirar apps até dissolver; animação de abrir/fechar partindo do ícone.

### Fase 5 — Ajustes e personalização
- Janela de Ajustes completa (4.11), modo janela (F2), rolagem vertical (B2), grade (F4), monitores (F6), fundos (G1–G3, G6), lembrar posição (B8), ordenações (D1–D3), ocultar apps (D9, C8), multisseleção (D5), reorganizar (5.2), backup (H2, H3), fontes extras (H4), ocultar Dock (F3), assistente inicial (4.10).
- **Gate:** percorrer cada controle dos Ajustes e mostrar o efeito; exportar backup, bagunçar o layout, importar e conferir que voltou idêntico.

### Fase 6 — Acionadores avançados e integração com o Dock
- F4 (A4), pinça com animação que segue o gesto (A5, A6), cantos de tela (A7), menu do Dock (A9), ícone no Dock (A10), login (A11), adicionar ao Dock (D7), troca de ícone (G4, G5).
- **Gate:** cada acionador abre e fecha; pinça lenta mostra escala/opacidade acompanhando; conflito com Hot Corner do sistema é avisado. Itens que dependem de hardware/permissão que o agente não consegue acionar sozinho: listar para o Raul testar.

### Fase 7 — Desinstalação completa
- 5.3 inteira, com UI de revisão.
- **Gate:** app descartável de teste é desinstalado; todos os arquivos falsos aparecem na lista e vão para o Lixo; nenhum arquivo fora da lista é tocado (conferir com `ls` antes/depois).

### Fase 8 — Polimento e instalação
- G7, H7 (se pedido), revisão visual lado a lado com a referência (seção 8), estados vazios ("Nenhum app", "Sem resultados"), mensagens de erro em pt-BR, medição de fluidez.
- `scripts/install.sh` → `/Applications/LaunchPad.app`. **Não** remover nem desativar o LaunchOS; avisar o Raul de que os dois disputam o mesmo atalho e deixar a escolha com ele.
- **Gate final:** checklist da seção 4 inteira marcada como "confirmado", "parcial" ou "não testável por mim", com evidência.

---

## 8. Especificação visual

Referência = Launchpad clássico do macOS (que é o que o LaunchOS reproduz) com acabamento Liquid Glass do macOS 26/27. Antes da fase 2 e de novo na fase 8, abrir o LaunchOS instalado e comparar **olhando** (capturas de tela para comparação são permitidas; reutilizar imagens dele não).

- **Fundo:** papel de parede desfocado (raio alto) com véu escuro ~20–30%; no modo vidro, material translúcido uniforme.
- **Busca:** campo em cápsula de vidro, centralizado no topo (~240 pt de largura, ~28 pt de altura), lupa à esquerda, placeholder "Buscar"; botão circular de menu à direita dele.
- **Grade:** 7 colunas × 5 linhas por padrão; margens laterais generosas; ícones grandes (~15–17% da altura útil dividida pelas linhas, na prática 96–128 pt num MacBook), espaçamento uniforme.
- **Rótulo:** abaixo do ícone, 1 linha, centralizado, truncado no fim, branco com sombra leve, ~13 pt, peso regular. Ponto azul antes do nome para apps recém-instalados (opcional).
- **Pontinhos de página:** centralizados acima do Dock; ativo branco opaco, demais ~35%.
- **Pasta fechada:** quadrado arredondado de vidro do tamanho de um ícone, miniaturas 3×3 dentro.
- **Pasta aberta:** o resto da grade esmaece e desfoca; título grande centralizado acima; painel de vidro arredondado com a grade interna; transição de escala a partir do ícone (~0,3 s, mola suave).
- **Abrir/fechar o launcher:** ícones entram com escala 1,15 → 1,0 e fade (~0,25 s); saem com escala para 1,15 e fade. Ao abrir um app, o launcher some com fade rápido.
- **Destaque de teclado:** retângulo arredondado translúcido atrás do item.
- **Modo edição:** ícones tremem (rotação ±2°, fases aleatórias); botão "x" não é necessário (desinstalar fica no menu de contexto).
- **Modo janela:** painel de vidro ~960×640 centralizado, cantos ~26 pt, sombra suave, busca no topo, grade com rolagem.
- **Ajustes:** janela padrão do macOS com barra lateral ou abas no topo, controles nativos; nada de UI customizada.
- Respeitar "Reduzir movimento" e "Reduzir transparência" do sistema.

---

## 9. Riscos e pontos de atenção

| Risco | Tratamento |
|---|---|
| `MultitouchSupport` é privado e pode mudar entre versões | Carregar por `dlopen`/`dlsym` com falha silenciosa; se não carregar, a opção fica desabilitada com explicação |
| Keycode do F4 varia por teclado | Logger na fase 6; aceitar lista de keycodes |
| Permissões resetam a cada build | Certificado autoassinado estável (3.4) |
| Nível da janela vs. Dock/Mission Control no macOS 27 | Testar cedo na fase 2; ajustar `level`/`collectionBehavior` empiricamente |
| Conflito de atalho com o LaunchOS em execução | Fechar o LaunchOS nos testes (pedir ao Raul); não alterar a configuração dele |
| SwiftUI não segurar 120 Hz no arrasto | Plano B em 5.5 |
| Desinstalador apagar algo errado | Regras 5.3: só Lixo, casamento exato, revisão obrigatória, teste com app descartável |
| Editar `com.apple.dock` reinicia o Dock | Confirmar com o Raul na 1ª vez |

## 10. Relatório final esperado
Separar em três blocos: **(1) código entregue e verificado** (com evidência por gate), **(2) dependências externas / permissões que o Raul precisa conceder**, **(3) decisões que ficaram para o Raul** (importar layout do LaunchOS, atalho padrão, manter ou não o LaunchOS). Não declarar pronto o que não foi verificado.
