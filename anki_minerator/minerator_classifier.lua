-- minerator_classifier.lua
-- Classificação de termos e geração de string formatada em ASS para o mpv

local cleaner = require("minerator_cleaner")
local stopwords = require("minerator_stopwords")
local matcher = require("minerator_matcher")
local lemma = require("minerator_lemma")
local fs = require("minerator_fs")
local utils = require("mp.utils")

local M = {}

M.known_words = {}    -- Conhecidas: presentes em alguma frente do deck
M.manual_known = {}   -- Lista "ja sabia" manual
M.postponed = {}      -- Adiados nesta sessao
M.known_senses = {}   -- Mapa de sentidos conhecidos do Anki
M.lemma_index = {}    -- Indice de candidatos de lema das conhecidas
M.lemmatize = true

-- Cores editoriais em formato ASS (BGR: &HBBGGRR&)
-- Conhecidas e funcionais são texto branco neutro (fim do arco-íris)
M.colors = {
    neutral = "&HEFF1ED&",        -- Branco suave / Off-white (#edf1ef)
    new = "&H79BAE6&",            -- Âmbar suave (#e6ba79) para palavras novas
    new_expression = "&HC8D48B&", -- Menta / Verde-água (#8bd4c8) para expressões novas
    new_sense = "&HFF88B3&",      -- Violeta (#b388ff) para novos sentidos de polissemia
    postponed = "&HC8CCBD&"       -- Cinza discreto (#bdccc8)
}

function M.rebuild_lemma_index()
    if not M.lemmatize then M.lemma_index = {}; return end
    M.lemma_index = lemma.build_index(M.known_words)
    for k, v in pairs(lemma.build_index(M.manual_known)) do
        M.lemma_index[k] = v
    end
end

function M.is_word_known(norm)
    if not norm or norm == "" then return false end
    if M.manual_known[norm] or M.known_words[norm] then return true end
    if not M.lemmatize then return false end
    return lemma.is_known(norm, M.known_words, M.lemma_index)
        or lemma.is_known(norm, M.manual_known, nil)
end

-- Classifica uma unica palavra e devolve a cor ASS
function M.classify_word(raw_word)
    local norm = cleaner.normalize_word(raw_word)
    if norm == "" or norm:match("^%d+$") or stopwords.is_function_word(norm) then
        return M.colors.neutral, "neutral"
    end
    if M.postponed[norm] then
        return M.colors.postponed, "postponed"
    end
    if M.is_word_known(norm) then
        return M.colors.neutral, "known"
    end
    return M.colors.new, "new"
end

-- Determina a cor e o tipo de uma expressao (embeddings + fallback por palavras-chave)
function M.classify_expression(expr, known_words, manual_known, postponed, known_senses)
    local kw = known_words or M.known_words
    local mk = manual_known or M.manual_known
    local pp = postponed or M.postponed
    local ks = known_senses or M.known_senses
    local canonical = cleaner.normalize_item(expr.canonical or "")
    local matched = cleaner.normalize_item(expr.matchedText or "")

    if (canonical ~= "" and pp and pp[canonical]) or (matched ~= "" and pp and pp[matched]) then
        return M.colors.postponed, "postponed"
    end
    if (canonical ~= "" and mk and mk[canonical]) or (matched ~= "" and mk and mk[matched]) then
        return M.colors.neutral, "manual_known"
    end

    local is_known = (canonical ~= "" and kw and kw[canonical]) or (matched ~= "" and kw and kw[matched])
    if not is_known then
        return M.colors.new_expression, "new"
    end

    if expr.is_new_sense == true then
        return M.colors.new_sense, "new_sense"
    elseif expr.is_new_sense == false then
        return M.colors.neutral, "known"
    end

    if expr.sense and ks then
        local senses = ks[canonical] or (matched ~= "" and ks[matched])
        if senses and #senses > 0 and not matcher.is_same_sense(expr.sense, senses) then
            return M.colors.new_sense, "new_sense"
        end
    end

    return M.colors.neutral, "known"
end

-- Identifica os intervalos de caracteres das expressões que exigem destaque visual
local function find_expression_ranges(cleaned_text, expressions, known_words, manual_known, postponed, known_senses)
    local ranges = {}
    if not expressions or #expressions == 0 then return ranges end

    for _, expr in ipairs(expressions) do
        local s, e = expr.start_pos, expr.end_pos
        if not (s and e) then
            s, e = matcher.find_expression_in_text(cleaned_text, expr)
        end
        if s and e then
            local color, expr_type = M.classify_expression(expr, known_words, manual_known, postponed, known_senses)
            if expr_type == "new" or expr_type == "new_sense" or expr_type == "postponed" then
                table.insert(ranges, { start_pos = s, end_pos = e, color = color, type = expr_type })
            end
        end
    end
    return ranges
end

-- Retorna a expressão ativa para a posição atual de caractere
local function get_active_range(pos, ranges)
    for _, r in ipairs(ranges) do
        if pos >= r.start_pos and pos <= r.end_pos then return r end
    end
    return nil
end

local function append_word_ass(parts, word, w_start, w_end, ranges, in_underline)
    local esc_word = cleaner.ass_escape(word)
    local range = get_active_range(w_start, ranges)
    if range then
        if not in_underline then
            table.insert(parts, string.format("{\\1c%s\\u1}%s", range.color, esc_word))
            in_underline = true
        else
            table.insert(parts, string.format("{\\1c%s}%s", range.color, esc_word))
        end
        if w_end >= range.end_pos then
            table.insert(parts, "{\\u0}"); in_underline = false
        end
        return in_underline
    end
    if in_underline then table.insert(parts, "{\\u0}"); in_underline = false end
    table.insert(parts, string.format("{\\1c%s}%s", M.classify_word(word), esc_word))
    return false
end

-- Gera a linha da legenda com formatação ASS limpa e sublinhado em termos de destaque
function M.format_ass_line(cleaned_text, font_size, expressions)
    if not cleaned_text or cleaned_text == "" then return "" end

    local prefix = string.format("{\\an2\\fs%d\\b1\\bord2.5\\3c&H000000&\\shad1\\4c&H000000&}", font_size or 28)
    local ranges = find_expression_ranges(cleaned_text, expressions, M.known_words, M.manual_known, M.postponed, M.known_senses)
    local parts, pos, total_len, in_underline = {}, 1, #cleaned_text, false

    while pos <= total_len do
        local w_start, w_end = cleaned_text:find("[%w']+", pos)
        if not w_start then
            if in_underline then table.insert(parts, "{\\u0}") end
            table.insert(parts, string.format("{\\1c%s}%s", M.colors.neutral, cleaner.ass_escape(cleaned_text:sub(pos))))
            return prefix .. table.concat(parts, "")
        end
        if w_start > pos then
            local range = get_active_range(pos, ranges)
            if not (range and in_underline) then
                if in_underline then table.insert(parts, "{\\u0}"); in_underline = false end
                table.insert(parts, string.format("{\\1c%s}", M.colors.neutral))
            end
            table.insert(parts, cleaner.ass_escape(cleaned_text:sub(pos, w_start - 1)))
        end
        in_underline = append_word_ass(parts, cleaned_text:sub(w_start, w_end), w_start, w_end, ranges, in_underline)
        pos = w_end + 1
    end

    if in_underline then table.insert(parts, "{\\u0}") end
    return prefix .. table.concat(parts, "")
end

local function mark_expressions_in_set(set_tbl, expressions)
    for _, expr in ipairs(expressions or {}) do
        local can = cleaner.normalize_item(expr.canonical or "")
        local mat = cleaner.normalize_item(expr.matchedText or "")
        if can ~= "" then set_tbl[can] = true end
        if mat ~= "" then set_tbl[mat] = true end
    end
end

-- Marca palavras e expressoes da frase como "ja sabia"
function M.mark_sentence_as_known(text, expressions)
    for _, w in ipairs(cleaner.extract_words(text)) do
        if not stopwords.is_function_word(w) then M.manual_known[w] = true end
    end
    mark_expressions_in_set(M.manual_known, expressions)
end

-- Marca um termo específico (palavra ou expressão) como "já sabia"
function M.mark_term_as_known(term)
    if not term or term == "" then return end
    local norm = cleaner.normalize_item(term)
    if norm ~= "" then M.manual_known[norm] = true end
    for _, w in ipairs(cleaner.extract_words(term)) do
        if not stopwords.is_function_word(w) then M.manual_known[w] = true end
    end
end

-- Salva a lista manual "já sabia" de forma atomica em JSON
function M.save_manual_cache(path)
    if not path or path == "" then return false end
    local dir = path:match("^(.*)[/\\][^/\\]+$")
    if dir and dir ~= "" then fs.ensure_dir(dir) end
    local list = {}
    for w, _ in pairs(M.manual_known) do table.insert(list, w) end
    table.sort(list)
    return fs.write_json(path, list)
end

-- Carrega a lista manual "já sabia" do arquivo JSON (com fallback legado)
function M.load_manual_cache(path, legacy_path)
    local list = (path and path ~= "" and fs.read_json(path))
        or (legacy_path and legacy_path ~= "" and fs.read_json(legacy_path))
    if not list or type(list) ~= "table" then return false end
    for _, w in ipairs(list) do
        local norm = cleaner.normalize_item(w)
        if norm ~= "" then M.manual_known[norm] = true end
    end
    return true
end

-- Marca palavras e expressoes da frase como "adiado"
function M.mark_sentence_as_postponed(text, expressions)
    for _, w in ipairs(cleaner.extract_words(text)) do
        if not stopwords.is_function_word(w) then M.postponed[w] = true end
    end
    mark_expressions_in_set(M.postponed, expressions)
end

return M
