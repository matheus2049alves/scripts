# AnkiMinerator (mpv)

Script Lua para `mpv` (Windows) voltado à mineração de sentenças e expressões para o Anki com legenda colorida (overlay ASS), detecção de expressões e *phrasal verbs* via Gemini AI, lematização, polissemia semântica por embeddings, prévia interativa e extração de áudio/screenshot sem travar a reprodução.

## Requisitos

- **mpv** v0.42+ (LuaJIT 2.1 embutido)
- **Anki** aberto com o add-on **AnkiConnect** (`http://127.0.0.1:8765`)
- **curl.exe** (nativo no Windows 10/11)
- **ffmpeg.exe** (na pasta do `mpv`, no `PATH`, ou configurado em `ffmpeg_path`)
- **Chave da API Gemini**: definida em `GEMINI_API_KEY` (variável de ambiente do Windows) ou em `gemini_api_key` no `anki_minerator.conf`

## Mapa de Atalhos Padrão

Todos os atalhos são configuráveis em `anki_minerator.conf` (ou via `input.conf` usando `script-binding anki_minerator/<nome>`):

| Tecla | Binding | Ação |
|---|---|---|
| `m` | `minerator-open-menu` | Abre menu OSD paginado (`1–9` termo, `n/p` página, `0` frase inteira) |
| `Ctrl+m` | `minerator-mine-direct` | Minera o 1º candidato novo direto (sem menu de seleção) |
| `Alt+a` | `minerator-analyze-subtitles` | Analisa (ou cancela) a legenda do vídeo com IA e embeddings |
| `c` | `minerator-toggle-color` | Liga/desliga a legenda colorida |
| `v` | *(nativo mpv)* | Oculta/exibe a legenda junto com o toggle nativo do mpv |
| `Ctrl+Shift+r` | `minerator-reload-vocab` | Ressincroniza todo o vocabulário com o AnkiConnect |
| `Ctrl+Shift+k` | `minerator-mark-known` | Abre menu para marcar termos como "Já Sabia" |
| `Ctrl+Shift+p` | `minerator-mark-postponed` | Marca palavras da legenda atual como "adiadas" nesta sessão |
| `Ctrl+z` | `minerator-undo-last` | Desfaz o último card criado (confirmação em 2 toques, apaga no Anki e reverte cache) |

### Atalhos na Prévia do Card (`preview_before_add=yes`)

| Tecla | Ação |
|---|---|
| `Enter` | Enviar card ao Anki |
| `t` | Editar o termo alvo e consultar novamente |
| `r` | Regenerar resposta do Gemini |
| `[` / `]` | Estender frase e áudio com a legenda anterior / próxima |
| `e` | Enviar ao Anki e abrir no editor (`guiEditNote`) |
| `Esc` / `q` | Cancelar mineração |

## Cores da Legenda

- **Branco suave:** palavra conhecida (ou flexão lematizada) ou funcional (*stopword*)
- **Âmbar:** palavra nova
- **Menta (sublinhado):** expressão / *phrasal verb* / *collocation* nova
- **Violeta (sublinhado):** expressão conhecida em um **novo sentido** (polissemia)
- **Cinza:** adiada na sessão

## Logs e Testes

- Logs de execução: console do `mpv` (tecla `` ` ``) e arquivos diagnósticos em `logs/` (com chaves API mascaradas).
- Suíte de testes automatizados (headless no LuaJIT do `mpv`):
  ```powershell
  C:\mpv\mpv.exe --no-config --idle=yes --vo=null --ao=null --msg-level=all=no,run=info --script=tests/run.lua
  ```
