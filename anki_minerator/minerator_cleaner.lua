-- minerator_cleaner.lua
-- Limpeza de legendas e normalizacao de tokens conforme regras do AnkiMinerator

local M = {}

local SDH_WORDS = {
    "sigh", "groan", "gasp", "laugh", "chuckl", "sob", "pant", "whisper", "mutter",
    "murmur", "grunt", "snort", "cough", "clear", "music", "singing", "speaking",
    "inaudible", "applause", "cheering", "scream", "crying", "breathing", "sniffl",
    "bleep", "buzz", "ringing", "knocking", "footsteps", "thunder", "wind", "door",
    "scoff", "exhal", "inhal", "sniff", "snicker", "snarl", "yawn", "bell", "siren"
}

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

-- Escapa chaves ASS para exibicao segura em overlays ass-events
function M.ass_escape(text)
    if not text then return "" end
    return (tostring(text):gsub("[\r\n]+", " "):gsub("{", "\\{"):gsub("}", "\\}"))
end

-- 1. Remove tags HTML/ASS preservando palavras partidas por tags inline
function M.remove_html_and_tags(text)
    if not text then return "" end
    local clean = text:gsub("<[Bb][Rr]%s*/?>", "\n"):gsub("</[Pp]>", "\n"):gsub("</[Dd][Ii][Vv]>", "\n")
    clean = clean:gsub("<[^>]+>", ""):gsub("%{[^}]+%}", "")
    clean = clean:gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&quot;", '"')
    clean = clean:gsub("&#39;", "'"):gsub("&apos;", "'"):gsub("&#x27;", "'")
    clean = clean:gsub("&lt;", "<"):gsub("&gt;", ">")
    clean = clean:gsub("&ndash;", "-"):gsub("&mdash;", "-"):gsub("&hellip;", "...")
    return clean
end

local function is_sdh_paren(inner)
    if not inner or inner == "" or #inner > 32 then return false end
    if not inner:match("%l") and inner:match("%u") then return true end
    local low = inner:lower()
    if low:match("^in %a+$") then return true end
    for _, w in ipairs(SDH_WORDS) do
        if low:find(w, 1, true) then return true end
    end
    return false
end

-- 2. Remove efeitos sonoros entre colchetes, parenteses SDH e linhas musicais
function M.remove_bracketed_sounds(text)
    if not text then return "" end
    local clean = text:gsub("%[[^%]]*%]", " ")
    clean = clean:gsub("%(([^%)]*)%)", function(inner)
        return is_sdh_paren(inner) and " " or ("(" .. inner .. ")")
    end)
    local lines = {}
    for line in (clean .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        local has_note = line:find("\226\153\170", 1, true) or line:find("\226\153\171", 1, true)
        local stripped = line:gsub("\226\153[\170\171]", "")
        if not has_note or stripped:match("^%s*$") then
            table.insert(lines, stripped)
        end
    end
    return table.concat(lines, "\n")
end

-- 3. Remove nomes de falantes em CAIXA ALTA no inicio da linha (ex: "JOHN:", "MAN 2:", "- JOHN:")
local function is_upper_speaker(prefix)
    if #prefix == 0 or #prefix > 25 or prefix:match("%l") then return false end
    local words = 0
    for _ in prefix:gmatch("%S+") do words = words + 1 end
    return words >= 1 and words <= 3
end

function M.remove_speaker_names(text)
    if not text then return "" end
    local lines = {}
    for line in text:gmatch("[^\r\n]+") do
        local l = line:gsub("^%s*>>%s*", ""):gsub("^%s*%-%s+", "")
        local prefix, rest = l:match("^%s*([^:]+):%s*(.*)$")
        if prefix and is_upper_speaker(prefix) then l = rest end
        l = l:gsub("%s+%-%s+(%u)", " %1")
        table.insert(lines, l)
    end
    return (table.concat(lines, " "):gsub("%s*>>%s*", " "))
end

-- 4. Ajusta espacamentos e pontuacoes
function M.adjust_spacing(text)
    if not text then return "" end
    local clean = text:gsub("[\r\n]+", " "):gsub("%s+", " "):gsub("%s+([,.:;?!])", "%1")
    clean = clean:gsub("(%w)%s+['’]%s+(%w)", "%1'%2")
    return clean:match("^%s*(.-)%s*$") or ""
end

local function is_credit_line(cleaned)
    local low = cleaned:lower()
    return low:match("^english%s*%-?%s*sdh$") ~= nil
        or low:match("^subtitles?%s+by%s+") ~= nil
        or low:match("^synced%s+and%s+corrected%s+by%s+") ~= nil
end

-- Funcao principal de limpeza de legenda
function M.clean_cue_text(raw_text)
    if not raw_text or raw_text == "" then return "" end
    local t = M.normalize_quotes(raw_text)
    t = M.remove_html_and_tags(t)
    t = M.remove_bracketed_sounds(t)
    t = M.remove_speaker_names(t)
    local res = M.adjust_spacing(t)
    if is_credit_line(res) then return "" end
    return res
end

function M.normalize_word(raw_word)
    if not raw_word then return "" end
    local lower = string.lower(M.normalize_quotes(raw_word))
    local normalized = lower:gsub("[^a-z0-9']", ""):gsub("^'+", ""):gsub("'+$", "")
    return normalized:match("^%s*(.-)%s*$") or ""
end

function M.normalize_item(text)
    if not text then return "" end
    local clean = M.normalize_quotes(text):lower():match("^%s*(.-)%s*$") or ""
    if clean:find("%s") then
        local collapsed = clean:gsub("%s+", " ")
        return (collapsed:gsub("[^a-z0-9'%s]", "")):match("^%s*(.-)%s*$") or ""
    end
    return M.normalize_word(clean)
end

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
