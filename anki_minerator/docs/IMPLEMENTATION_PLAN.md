# Plano de Implementação: AnkiMinerator (Evolução por Fases)

> Documento de referência para agentes e desenvolvedores. Descreve a arquitetura alvo, todas as decisões fechadas com o usuário, os problemas diagnosticados e o roadmap detalhado em 5 fases para levar a maturidade média do projeto de **2,2 → ~3,9**.

---

## 1. Contexto e Decisões Fechadas

O **AnkiMinerator** é um script Lua (LuaJIT 2.1 dentro do `mpv` v0.42+ no Windows) para mineração de vocabulário com legenda colorida (overlay ASS), detecção prévia de expressões/phrasal verbs via Gemini API, detecção de polissemia e criação de flashcards via AnkiConnect.

**Decisões aprovadas pelo usuário (não reabrir sem necessidade):**

| Tema | Decisão |
|---|---|
| Modelo de nota no Anki | Criar note type dedicado **`AnkiMinerator`** automaticamente via AnkiConnect no deck `CIMV`. Cards legados (`Basic`) continuam sendo lidos normalmente. |
| Layout do card `AnkiMinerator` | **Frente:** frase com termo destacado + áudio + imagem. **Verso:** termo, IPA, significado, sinônimos, significado no contexto, nuance, contexto cultural, outras expressões e fonte. Paleta segue o overlay (âmbar para palavra, menta para expressão). |
| Cadência de execução | **Fase por fase:** implementar fase → rodar testes automatizados → validação manual do usuário no mpv → commit → próxima fase. |
| Escopo de diferenciação (Fase 5) | **Incluídos:** lematizador para palavras simples, polissemia com embeddings do Gemini, UX avançada (prévia/edição do card, desfazer, estender frase ±1 legenda, paginação do menu). |
| Fora de escopo | Graus de conhecimento por intervalo/ease do Anki (`cardsInfo`) e suporte a streams do `yt-dlp`. |
| Atalhos | Todos configuráveis no `anki_minerator.conf`; `m` continua sendo o padrão para minerar (abrindo menu); **`Ctrl+m`** passa a minerar o 1º candidato novo direto, sem abrir o menu. |
| Idioma do verso | Monolíngue em inglês (como hoje). |
| Smoke test com rede (Fases 3–5) | Autorizado executar comando pontual fora do sandbox para criar um card real com a tag `minerator-smoke`, validar via `notesInfo` e apagar via `deleteNotes`. |
| Limites de código do projeto | Arquivos ≤ 300 linhas de lógica; funções ≤ 50 linhas; complexidade ciclomática baixa; nesting ≤ 4 níveis. |

---

## 2. Visão Geral das Fases e Matriz de Maturidade

```mermaid
flowchart LR
    F1["Fase 1<br/>Correções críticas + harness de testes<br/>+ saneamento de dados"] --> F2["Fase 2<br/>Infra assíncrona (coroutines),<br/>config tipada, logs, README"]
    F2 --> F3["Fase 3<br/>Note type AnkiMinerator,<br/>Gemini JSON, dedupe, sync robusto"]
    F3 --> F4["Fase 4<br/>Analyzer por cue, parser ASS,<br/>áudio/imagem corretos, overlay"]
    F4 --> F5["Fase 5<br/>Lematizador, embeddings,<br/>prévia/desfazer/±1 cue/paginação"]
```

**Evolução esperada da matriz (escala 1–5):**

| # | Frente | Atual | F1 | F2 | F3 | F4 | F5 | Alvo | Principal bloqueio atual |
|---|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|---|
| 1 | Limpeza de legendas | 3 | **4** | 4 | 4 | 4 | 4 | 4 | Apóstrofo tipográfico `’` quebra tokens; regex de falante gulosa |
| 2 | Classificação de palavras | 2 | 3 | 3 | 3 | 3 | **4** | 4 | ~48% de lixo no vocab (hashes/mídia); sem lematização |
| 3 | Overlay visual | 3 | 3 | 3 | 3 | **4** | 4 | 4 | `\an2` fixo ignora `sub-pos`/`sub-scale` e toggle com tecla `v` |
| 4 | Detecção de expressões | 3 | 3 | 3 | 3 | **4** | 4 | 4 | Síncrona (congela mpv), sem parser `.ass`, legenda errada, cache ao lado do vídeo |
| 5 | Polissemia | 2 | 3 | 3 | 3 | 3 | **4** | 4 | Sentidos vazando `Synonyms:`/`Breakdown:`; duplicatas no sync; heurística frágil |
| 6 | Seletor / UX de mineração | 2 | 3 | 3 | 3 | 3 | **4** | 4 | Bug "Frase inteira", `highlight_term` parcial/case-sensitive, limite de 9 itens |
| 7 | Mídia (áudio/imagem) | 3 | 3 | 3 | 3 | **4** | 4 | 4 | Fallback aponta para `mpv.com` inexistente; não seleciona faixa `aid`; screenshot 1080p |
| 8 | Geração com IA (Gemini) | 3 | 3 | 3 | **4** | 4 | **5** | 5 | Tempestade de fallback em todos os modelos; texto livre em vez de JSON schema |
| 9 | Integração com o Anki | 2 | 2 | 2 | **4** | 4 | 4 | 4 | Duplicatas nunca bloqueadas (1º campo tem áudio único); `Basic` inline; falhas silenciosas |
| 10 | Persistência / caches | 2 | 3 | 3 | **4** | 4 | 4 | 4 | `load_manual_cache` corrompe expressões; escrita não atômica |
| 11 | Desempenho / concorrência | 1 | 1 | **3** | 3 | **4** | 4 | 4 | Toda E/S bloqueia o player; scan de 10k+ palavras a cada cue |
| 12 | Segurança / privacidade | 2 | 3 | 3 | **4** | 4 | 4 | 4 | Chave na URL/CLI do curl; sem `.gitignore` (caches versionados) |
| 13 | Qualidade de código | 3 | 3 | **4** | 4 | 4 | 4 | 4 | Duplicação (ffmpeg/Gemini/JSON) e estado mutável compartilhado |
| 14 | Testes automatizados | 1 | 2 | 2 | **3** | 3 | 3 | 3 | Inexistentes |
| 15 | Documentação | 1 | 1 | **3** | 3 | 3 | 3 | 3 | Sem README e sem mapa de atalhos |
| 16 | Observabilidade | 2 | 2 | **3** | 3 | 3 | 3 | 3 | Sem `mp.msg`; único arquivo de log sobrescrito por módulos distintos |
| 17 | Configuração / portabilidade | 2 | 2 | **3** | 3 | 3 | 3 | 3 | Caminhos fixos (`C:\mpv\...`); parser próprio limitado |
| | **Média geral** | **2,2** | **2,6** | **2,9** | **3,3** | **3,6** | **3,9** | **3,9** | |

---

## 3. Arquitetura de Arquivos Alvo

```text
anki_minerator/
├── main.lua                    # Bootstrap mínimo, observadores e binds de atalho
├── anki_minerator.conf         # Configurações + atalhos configuráveis
├── README.md                   # [NEW F2] Documentação completa e mapa de atalhos
├── .gitignore                  # [NEW F1] Ignora caches pessoais e logs
├── docs/
│   └── IMPLEMENTATION_PLAN.md  # Este plano
├── minerator_config.lua        # [NEW F2] Defaults tipados, parser e leitura de binds
├── minerator_fs.lua            # [NEW F2] Escrita atômica JSON, paths, hash FNV-1a, backups
├── minerator_proc.lua          # [NEW F2] Wrapper async mp.command_native_async + coroutines
├── minerator_http.lua          # [NEW F2] HTTP POST via curl.exe com arquivos temp (body/headers)
├── minerator_jobs.lua          # [NEW F2] Fila serializada de mineração + snapshot de cue
├── minerator_miner.lua         # [NEW F2] Pipeline de mineração de um job (substitui main.mine_target)
├── minerator_vocab.lua         # [NEW F3] Targets, context, senses, manual_known e persistência v2
├── minerator_notetype.lua      # [NEW F3] Schema do note type AnkiMinerator + ensure_model()
├── minerator_card.lua          # [NEW F3] Montagem de campos (AnkiMinerator e fallback Basic)
├── minerator_subparser.lua     # [NEW F4] Parser unificado SRT, VTT e ASS por cue
├── minerator_overlay.lua       # [NEW F4] Render ASS respeitando sub-pos, sub-scale e tecla v
├── minerator_lemma.lua         # [NEW F5] Tabela de irregulares + regras de sufixo por candidatos
├── minerator_embeddings.lua    # [NEW F5] batchEmbedContents + similaridade de cosseno + cache
├── minerator_history.lua       # [NEW F5] Anel de últimos 20 cues + pilha de desfazer (10 notas)
├── minerator_preview.lua       # [NEW F5] Overlay de prévia/edição antes do envio ao Anki
├── minerator_{cleaner,matcher,classifier,selector,analyzer,anki,gemini,media,stopwords}.lua  # [MODIFY]
├── cache/                      # [NEW] vocab.json, senses.json, embeddings.json, expressions/<hash>.json, backups
├── logs/                       # [NEW] last_<acao>.json com API key mascarada
└── tests/                      # [NEW F1]
    ├── run.lua                 # Runner headless dentro do LuaJIT do mpv
    ├── tiny_test.lua           # Micro-framework de asserções + mocks
    ├── fixtures/               # JSONs/SRTs/ASSs de exemplo
    └── test_*.lua              # Suítes por módulo + test_syntax + test_quality
```

---

## 4. Detalhamento por Fase

### Fase 1: Correções Críticas, Harness de Testes e Saneamento de Dados

**Objetivo:** eliminar todos os bugs confirmados de integridade de dados e UX sem alterar a arquitetura síncrona ainda, protegendo tudo com uma suíte de testes rodando no LuaJIT embutido no `mpv`.

#### 4.1 Infraestrutura de Testes (`tests/run.lua`, `tests/tiny_test.lua`)
- Roda em modo headless dentro do próprio `mpv` (não exige instalação externa de Lua ou `busted`):
  ```powershell
  C:\mpv\mpv.exe --no-config --idle=yes --vo=null --ao=null --msg-level=all=no,run=info --script=tests/run.lua
  ```
- Stub minimalista do módulo `mp` e `mp.utils` / `mp.options` quando necessário (ou usa os nativos do mpv em execução).
- **Testes obrigatórios desde a F1:**
  - `test_syntax.lua`: executa `loadfile` em todos os `.lua` do projeto.
  - `test_quality.lua`: verifica que nenhum arquivo `.lua` ultrapassa 300 linhas e nenhuma função de módulo ultrapassa 50 linhas.
  - `test_cleaner.lua`, `test_selector.lua`, `test_matcher.lua`, `test_classifier_cache.lua`, `test_meaning.lua`.

#### 4.2 Correções de Bugs
1. **`minerator_selector.lua`:**
   - **Bug "Frase inteira":** candidato passa a carregar `text = sentence` e `label = "Frase inteira"` (separando exibição de dado). Fixar tecla **`0`** para "Frase inteira" para nunca sumir em frases com >9 candidatos.
   - **`highlight_term`:** usar `matcher.find_expression_in_text` como primeira tentativa (para destacar `"looked it up"` quando o termo for `"look up"`), e no fallback usar fronteiras de palavra `%f[%w']` + matching case-insensitive (`[Aa]` por letra).
   - **`Ctrl+m` (direct mining):** em `main.lua`, fazer `Ctrl+m` minerar diretamente o primeiro candidato novo (se houver) sem abrir menu, diferenciando-o de `m`.
2. **`main.lua`:**
   - `mine_target` recebe `kind` (`word|expression|new_sense|sentence`). No modo `sentence`, usar prompt específico para explicar a frase inteira e **não** inserir a frase completa em `known_words`.
3. **`minerator_cleaner.lua`:**
   - Adicionar `normalize_quotes(t)`: converter `’` (`\226\128\153`) e `‘` (`\226\128\152`) para `'`, e aspas curvas para `"`, antes de tokenizar (`don’t` deixa de virar `don` + `t`).
   - Adicionar `remove_media_refs(t)`: remover `[sound:...]` e nomes de arquivo (`foo_bar.mp3`, `img.jpg`, etc.).
   - Em `extract_words`: rejeitar tokens que contenham dígitos (`not norm:find("%d")`) e tokens de 1 caractere exceto `"a"` e `"i"`.
   - Em `remove_speaker_names`: restringir a prefixos em **CAIXA ALTA**, no máximo 3 palavras e ≤25 chars (`^%s*[%u%d][%u%d_%- ]*:%s*` com checagem de comprimento/palavras), preservando `"The thing is: we..."`.
4. **`minerator_classifier.lua`:**
   - `load_manual_cache`: trocar `cleaner.normalize_word(w)` por `cleaner.normalize_item(w)` para preservar espaços de expressões como `"looking forward"`.
5. **`minerator_matcher.lua`:**
   - `extract_meaning_from_back`: converter `<br>` / `</p>` / `</div>` em `\n` **antes** de remover tags HTML; extrair `Meaning:` até `\n` ou antes de `Synonyms:` / `Expression Breakdown:`; se não houver rótulo `Meaning:`/`Significado:`, retornar `""` (nunca os 100 primeiros caracteres aleatórios).
6. **`minerator_anki.lua`:**
   - Aplicar `cleaner.remove_media_refs` antes de `extract_words` em `extract_words_from_notes` e `load_from_tsv`.
   - Criar helper de inserção em `M.known_senses` com deduplicação (normalizado lowercase + trim).
   - Zerar `M.known_senses = {}` no início de `fetch_deck_vocabulary` (carga completa).
7. **`minerator_media.lua` e `minerator_analyzer.lua`:**
   - Unificar busca de `ffmpeg` em `media.find_ffmpeg()` na ordem: (1) `M.ffmpeg_path` configurado; (2) `mp.command_native({"expand-path", "~~exe_dir/ffmpeg.exe"})` (encontra `C:\mpv\ffmpeg.exe`); (3) `ffmpeg.exe` no PATH.
   - Corrigir fallback de `mpv` em `minerator_media.lua` de `mpv.com` para `~~exe_dir/mpv.exe` adicionando `--no-config` nos argumentos para não carregar scripts recursivamente.

#### 4.3 Saneamento dos Caches e `.gitignore`
- Criar `.gitignore` ignorando `vocab_cache.json`, `senses_cache.json`, `manual_known_cache.json`, `sync_meta.json`, `gemini_last_response.json`, `cache/`, `logs/`, `*_expressions.json`. Remover os já rastreados do índice com `git rm --cached` (mantendo os arquivos no disco).
- Migração automática ao iniciar:
  - Fazer backup dos JSONs atuais em `cache/backup_<YYYYMMDD_HHMMSS>/`.
  - Sanitizar `vocab_cache.json` removendo tokens com dígitos e registrando `needs_full_sync = true` em `sync_meta.json` para reconstruir tudo limpo na próxima conexão com o Anki.
  - Sanitizar `senses_cache.json` truncando vazamentos (`Synonyms:` / `Expression Breakdown:`) e deduplicando.

---

### Fase 2: Infraestrutura Assíncrona, Configuração, Logs e Documentação

**Objetivo:** eliminar qualquer travamento do player (`mpv` continua reproduzindo normalmente durante extração de mídia, chamadas Gemini e AnkiConnect) e estabelecer a base modular de suporte.

1. **`minerator_proc.lua`:**
   - `await_subprocess(args, timeout_s)`: suspende a coroutine atual e retoma no callback de `mp.command_native_async`.
   - `spawn(fn, ...)`: executa `xpcall(fn, debug.traceback, ...)` dentro de coroutine, logando erros sem derrubar o script.
   - Injeção de runner falso (`set_runner`) para testes unitários assíncronos sem subprocessos reais.
2. **`minerator_http.lua`:**
   - `post_json(url, payload_tbl, opts)`: escreve payload e arquivo de headers (`-H @headers_file`) em arquivos temporários únicos no `%TEMP%` (removendo chave da URL e linha de comando, e evitando limite de 32 KB do Windows). Usa `-w "\n%{http_code}"` para devolver `{ status, body, err }`.
3. **`minerator_fs.lua`:**
   - `write_atomic(path, content)` escrevendo em `.tmp` e renomeando; `read_json` / `write_json`; `fnv1a_hash(str)`; garantia de diretórios `cache/` e `logs/`.
4. **`minerator_jobs.lua` + `minerator_miner.lua`:**
   - Fila FIFO serializada de jobs de mineração. Cada acionamento de `m` / `Ctrl+m` tira snapshot imediato de `last_cue` e `screenshot` e enfileira o job.
   - `minerator_miner.lua` divide o fluxo em funções pequenas (≤50 linhas): `capture_media`, `check_duplicate`, `generate_ai`, `submit_anki`, `commit_vocab`.
5. **`minerator_config.lua`:**
   - Tabela `DEFAULTS` tipada; parser de `anki_minerator.conf` com suporte a comentários inline `#` e validação por tipo.
   - Atalhos configuráveis no `.conf`: `key_mine`, `key_mine_direct`, `key_analyze`, `key_toggle_color`, `key_reload_vocab`, `key_mark_known`, `key_postpone` (mais `key_undo` na F5), via `mp.add_key_binding` nomeado (também compatível com `input.conf`).
6. **Observabilidade e Segurança:**
   - Substituir prints/silêncios por `mp.msg` (`info`, `warn`, `error`, `debug`).
   - Logs de payload/resposta separados por ação em `logs/last_card.json` e `logs/last_analyzer.json`, mascarando chaves (`AIza...***`).
   - Cachear resultado de `gemini.resolve_api_key` em memória (evita abrir PowerShell a cada card).
   - Função `html_escape()` aplicada em título da mídia, frase e campos vindos da IA.
7. **`README.md`:**
   - Requisitos, instalação, configuração (`anki_minerator.conf`, variável `GEMINI_API_KEY`), tabela de atalhos e resolução de problemas.

---

### Fase 3: Integração Anki, Modelo `AnkiMinerator` e Gemini Estruturado

**Objetivo:** cards estruturados, zero duplicatas acidentais, Gemini com JSON Schema e sync à prova de falhas.

1. **`minerator_notetype.lua`:**
   - Schema do modelo **`AnkiMinerator`**:
     1. `Target` *(1º campo — usado pelo Anki para checagem nativa de duplicatas)*
     2. `Sentence`
     3. `TargetInContext`
     4. `Kind` (`word` | `expression` | `new_sense` | `sentence`)
     5. `Audio`
     6. `Image`
     7. `IPA`
     8. `Meaning`
     9. `Synonyms`
     10. `ContextMeaning`
     11. `Nuance`
     12. `Culture`
     13. `OtherExpressions`
     14. `Sense` *(2–4 palavras para polissemia)*
     15. `Source`
     16. `Timestamp`
   - `ensure_model()`: verifica `modelNames`; se `AnkiMinerator` não existir, chama `createModel` com CSS na paleta editorial (`#e6ba79` âmbar / `#8bd4c8` menta / `#b388ff` violeta). Se já existir, checa `modelFieldNames` e apenas **avisa** caso falte campo (nunca altera o schema automaticamente para não forçar full sync no AnkiWeb).
2. **`minerator_card.lua`:**
   - Constrói os 16 campos do modelo `AnkiMinerator` a partir do JSON do Gemini e das mídias.
   - Preserva modo legado (`note_format=basic`) para eventual rollback via configuração.
3. **`minerator_gemini.lua`:**
   - Usar `responseMimeType = "application/json"` + `responseSchema` exigindo `ipa`, `meaning`, `synonyms`, `context_meaning`, `nuance`, `culture`, `other_expressions`, `sense`.
   - Prompt separado quando `kind == "sentence"`.
   - **Fallback inteligente:** tentar apenas o modelo preferido + `gemini_fallback_models` do `.conf`, avançando **somente** em HTTP `404`, `429`, `500`, `503`, `504`. Em `400`/`401`/`403` abortar imediatamente. Remover `fetch_available_models`.
   - Enviar `thinkingConfig = { thinkingBudget = ... }` conforme `gemini_thinking_level=minimal`; se retornar HTTP 400 por incompatibilidade do modelo, refazer 1x sem `thinkingConfig`.
   - Header `x-goog-api-key` via arquivo de headers do `minerator_http.lua`.
4. **`minerator_anki.lua` + `minerator_vocab.lua`:**
   - **Dedupe antes da IA:** consultar `canAddNotesWithErrorDetail` (e `findNotes` para `Target:"<termo>"` quando `kind ~= "new_sense"`). Se já existir, notificar no OSD e abortar antes de chamar o Gemini. Para `new_sense`, enviar `allowDuplicate = true`.
   - **Mídia atômica na criação:** usar os campos `audio` e `picture` dentro do próprio `addNote` (evita arquivos órfãos se o card falhar).
   - **Sync robusto:** lotes de 200 notas, timeout 15s, 1 retry por lote; se qualquer lote falhar, marcar `partial = true`, avisar no OSD e **não sobrescrever** o cache consolidado.
   - **Leitura ciente do note type:** se a nota tiver campos `Target`/`Sense`, ler direto sem regex de HTML; se for legada (`Basic`), ler `<span>`/`<b>` + `back_field` configurado no `.conf`.
   - **Vocab v2 (`cache/vocab.json`):** `{ version = 2, targets = [...], context = [...] }`, com opção `context_words_as_known=yes|no` e migração automática da v1.

---

### Fase 4: Analyzer por Cue, Parser ASS, Mídia Correta e Overlay

**Objetivo:** análise precisa por cue (sem congelar o player e com suporte a `.ass`), áudio da faixa correta e overlay respeitando as preferências do usuário.

1. **`minerator_subparser.lua`:**
   - Parser unificado para `.srt`, `.vtt` e `.ass` (`[Events]` / `Format:` / `Dialogue:`, juntando linhas `\N` do mesmo cue e descartando comandos de desenho `{\p1}`).
   - Retorna lista ordenada `{ { start, finish, text }, ... }`.
2. **`minerator_analyzer.lua`:**
   - Localizar a faixa de legenda **`selected`** no `track-list`: se externa, ler direto; se embutida, extrair via `ffmpeg -map 0:<ff-index>` (resolve erro quando há faixas externas misturadas).
   - Processar lotes de ~40 cues com **concorrência 2** via coroutines, atualizando progresso no OSD e permitindo cancelar pressionando `Alt+a` novamente.
   - Guardar `cue_start` em cada expressão detectada; com `strict_cue_matching=yes`, ativar a expressão apenas no cue correspondente (±0,5s), evitando falsos positivos quando a mesma expressão aparece com sentido literal em outro ponto do vídeo.
   - Salvar cache em `cache/expressions/<fnv1a(video_path|track_id|lang)>.json`.
   - Pré-computar a tabela de expressões multi-palavra conhecidas ao carregar/atualizar o vocabulário (elimina varredura de 10k+ palavras a cada troca de legenda).
3. **`minerator_matcher.lua`:**
   - Reduzir janela de partículas separáveis de até 3 para até 2 palavras intermediárias (reduz falsos positivos).
4. **`minerator_media.lua`:**
   - Identificar faixa de áudio `selected` no `track-list` (incluindo faixa de áudio externa) e passar `-map 0:<ff-index>` ao `ffmpeg`.
   - Redimensionar screenshot (`image_max_height=480`, `image_quality=80`) via `ffmpeg` ou filtro de escala no momento da captura/conversão.
   - Opções `audio_format=mp3|opus` e `audio_normalize=no|yes` (`loudnorm`).
   - Verificar empiricamente no mpv se `sub-start` inclui `sub-delay` e compensar se necessário.
5. **`minerator_overlay.lua`:**
   - Respeitar `sub-pos` e `sub-scale` calculando `\pos` a partir de `osd-dimensions` (`PlayResY=720`).
   - Observar mudanças externas em `sub-visibility` (tecla `v` do mpv) para ocultar/exibir o overlay junto com o toggle nativo do usuário.

---

### Fase 5: Diferenciação (Lematizador, Embeddings e UX Avançada)

**Objetivo:** elevar a inteligência linguística e o fluxo de mineração para o nível de referência.

1. **`minerator_lemma.lua`:**
   - Centralizar tabela expandida de irregulares (~150 verbos + substantivos irregulares como *children*, *feet*, *mice*), compartilhada com `minerator_matcher.lua`.
   - `candidates(word)`: gera candidatos de lema com regras de sufixos (`-ies/-ied→y`, `-es`, `-s`, `-ed`, `-ing`, `-er/-est`, desdobramento de consoante como `stopped→stop`, mínimo 3 chars no radical).
   - No `classifier` / `vocab`, construir índice de lemas ou testar `candidates(w)` contra o vocabulário (`lemmatize=yes`).
2. **`minerator_embeddings.lua`:**
   - Integrar `batchEmbedContents` da API Gemini (`gemini-embedding-001`, `outputDimensionality=256`, `taskType=SEMANTIC_SIMILARITY`), normalizando os vetores e persistindo em `cache/embeddings.json` (por hash do texto do sentido).
   - Executar durante a análise (`Alt+a`) para os pares `(sentido_detectado, sentidos_conhecidos)` das expressões já conhecidas, gravando a flag booleana `is_new_sense` no cache do vídeo (custo zero durante a reprodução).
   - Similaridade de cosseno com `sense_similarity_threshold=0.78`; se offline ou sem vetor, fallback automático para `matcher.is_same_sense`.
3. **`minerator_history.lua`:**
   - Anel com os últimos 20 cues exibidos (`{ text, start, finish }`).
   - Pilha com as últimas 10 notas mineradas na sessão (`{ note_id, target, sense, kind }`).
4. **`minerator_preview.lua` + Desfazer + Paginação:**
   - Quando `preview_before_add=yes`, exibir OSD com resumo do card gerado antes de enviar ao Anki:
     - `Enter`: enviar ao Anki.
     - `t`: editar termo alvo (usando `mp.input.get` disponível no mpv 0.39+).
     - `r`: regenerar com Gemini.
     - `[` / `]`: estender frase com legenda anterior (via `history`) ou próxima (via cues parseados da F4), atualizando `start`/`finish` do áudio.
     - `e`: enviar e abrir no editor do Anki (`guiEditNote`).
     - `Esc`: cancelar.
   - **Desfazer (`key_undo=Ctrl+z`):** confirmação em dois toques; remove nota do Anki (`deleteNotes`) e reverte `targets` e `senses` nos caches locais.
   - **Menu paginado (`minerator_selector.lua`):** `1–9` para os itens da página atual, `n`/`p` para navegar páginas e `0` fixo para "Frase inteira".

---

## 5. Verificação

- **Testes automatizados (offline, após cada edição relevante e ao final de cada fase):**
  ```powershell
  C:\mpv\mpv.exe --no-config --idle=yes --vo=null --ao=null --msg-level=all=no,run=info --script=tests/run.lua
  ```
- **Smoke test de integração (ao final das Fases 3, 4 e 5, com aprovação pontual fora do sandbox):** cria nota com tag `minerator-smoke` no Anki local, verifica campos via `notesInfo` e remove via `deleteNotes`.
- **Validação manual no mpv + commit:** ao término de cada fase, o usuário testa o checklist da fase no player real antes de avançar para a seguinte.
