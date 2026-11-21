-- minerator_cleaner.lua
-- Limpeza de legendas e normalizacao de tokens conforme regras do AnkiMinerator

local M = {}

-- Normaliza aspas e apostrofos tipograficos antes de tokenizar (ex: don’t -> don't)
function M.normalize_quotes(text)
    if not text then return "" end
    local clean = text:gsub("\226\128[\152\153]", "'")
    clean = clean:gsub("\226\128[\156\157]", '"')
    return clean
end

-- Remove referencias de midia que nao sao vocabulario ([sound:...], arquivos .mp3/.jpg/etc)
function M.remove_media_refs(text)
    if not text then return "" end
    local clean = text:gsub("%[sound:[^%]]*%]", " ")
    clean = clean:gsub("[%w_%-%.]+%.[%a][%w]*%f[^%w]", " ")
    return clean
end

-- 1. Remove tags HTML e de formatacao/posicionamento
function M.remove_html_and_tags(text)
    if not text then return "" end
    local clean = text:gsub("<[^>]+>", " ")
    clean = clean:gsub("%{[^}]+%}", " ")
    clean = clean:gsub("&nbsp;", " ")
    clean = clean:gsub("&amp;", "&")
    clean = clean:gsub("&quot;", '"')
    clean = clean:gsub("&#39;", "'")
    return clean
end

-- 2. Remove efeitos sonoros entre colchetes ou parenteses em maiusculas
function M.remove_bracketed_sounds(text)
    if not text then return "" end
    local clean = text:gsub("%[[^%]]*%]", " ")
    clean = clean:gsub("%([%u%s%d]+%)", " ")
    return clean
end

-- 3. Remove nomes de falantes em CAIXA ALTA no inicio da linha (ex: "JOHN:", "MAN 2:", ">>")
local function is_upper_speaker(prefix)
    if #prefix == 0 or #prefix > 25 then return false end
    if prefix:match("%l") then return false end
    local words = 0
    for _ in prefix:gmatch("%S+") do words = words + 1 end
    return words >= 1 and words <= 3
end

function M.remove_speaker_names(text)
    if not text then return "" end
    local lines = {}
    for line in text:gmatch("[^\r\n]+") do
        local l = line:gsub("^%s*>>%s*", "")
        local prefix, rest = l:match("^%s*([^:]+):%s*(.*)$")
        if prefix and is_upper_speaker(prefix) then
            l = rest
        end
        table.insert(lines, l)
    end
    local combined = table.concat(lines, " ")
    return (combined:gsub("%s*>>%s*", " "))
end

-- 4. Ajusta espacamentos e pontuacoes
function M.adjust_spacing(text)
    if not text then return "" end
    local clean = text:gsub("[\r\n]+", " ")
    clean = clean:gsub("%s+", " ")
    clean = clean:gsub("%s+([,.:;?!])", "%1")
    clean = clean:gsub("(%w)%s+['’]%s+(%w)", "%1'%2")
    return clean:match("^%s*(.-)%s*$") or ""
end

-- Funcao principal de limpeza de legenda
function M.clean_cue_text(raw_text)
    if not raw_text or raw_text == "" then return "" end
    local t = M.normalize_quotes(raw_text)
    t = M.remove_html_and_tags(t)
    t = M.remove_bracketed_sounds(t)
    t = M.remove_speaker_names(t)
    return M.adjust_spacing(t)
end

-- Normaliza uma palavra para comparacao no vocabulario
function M.normalize_word(raw_word)
    if not raw_word then return "" end
    local lower = string.lower(M.normalize_quotes(raw_word))
    local normalized = lower:gsub("[^a-z0-9']", "")
    normalized = normalized:gsub("^'+", ""):gsub("'+$", "")
    return normalized:match("^%s*(.-)%s*$") or ""
end

-- Normaliza um item (palavra ou expressao multi-palavra)
function M.normalize_item(text)
    if not text then return "" end
    local clean = M.normalize_quotes(text):lower():match("^%s*(.-)%s*$") or ""
    if clean:find("%s") then
        local collapsed = clean:gsub("%s+", " ")
        return (collapsed:gsub("[^a-z0-9'%s]", "")):match("^%s*(.-)%s*$") or ""
    end
    return M.normalize_word(clean)
end

-- Extrai lista de palavras validas normalizadas (sem digitos nem tokens de 1 letra invalidos)
function M.extract_words(text)
    local words = {}
    if not text then return words end
    local clean = M.remove_media_refs(M.normalize_quotes(text))
    for w in clean:gmatch("[%w']+") do
        local norm = M.normalize_word(w)
        if norm ~= "" and not norm:find("%d") and (#norm > 1 or norm == "a" or norm == "i") then
            table.insert(words, norm)
        end
    end
    return words
end

return M
