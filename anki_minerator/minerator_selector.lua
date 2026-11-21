-- minerator_selector.lua
-- Menu interativo OSD para selecao do termo especifico a minerar

local cleaner = require("minerator_cleaner")
local stopwords = require("minerator_stopwords")
local matcher = require("minerator_matcher")

local M = {}

M.active = false
M.menu_overlay = mp.create_osd_overlay("ass-events")

local function ci_word_pattern(term)
    local esc = term:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    local ci = esc:gsub("%a", function(c) return "[" .. c:lower() .. c:upper() .. "]" end)
    return "%f[%w']" .. ci .. "%f[^%w']"
end

-- Destaca a palavra ou expressao escolhida dentro da frase com tag HTML
function M.highlight_term(sentence, term, color)
    if not sentence or not term or term == "" or term == sentence or term == "Frase inteira" then
        return sentence
    end
    local col = color or "rgb(0, 255, 127)"
    local span_tpl = '<span style="color: %s; font-weight: bold;">%s</span>'

    -- 1. Tenta casar via matcher (suporta flexoes verbais e phrasal verbs separaveis)
    local s, e, matched = matcher.find_expression_in_text(sentence, term)
    if s and e and matched then
        return sentence:sub(1, s - 1) .. string.format(span_tpl, col, matched) .. sentence:sub(e + 1)
    end

    -- 2. Fallback: busca case-insensitive com fronteiras de palavra (evita "art" em "start")
    local pat = ci_word_pattern(term)
    local replaced, count = sentence:gsub(pat, function(m)
        return string.format(span_tpl, col, m)
    end, 1)
    if count > 0 then return replaced end

    return sentence .. string.format(' <span style="color: %s; font-weight: bold;">[%s]</span>', col, term)
end

-- Extrai todos os termos desconhecidos candidatos da frase de forma concisa
function M.extract_candidates(sentence, known_words, detected_expressions, mode)
    local candidates, seen = {}, {}
    local is_known_mode = (mode == "known")

    if detected_expressions then
        for _, expr in ipairs(detected_expressions) do
            local text = expr.matchedText or expr.canonical
            local norm = cleaner.normalize_item(text)
            local can_norm = cleaner.normalize_item(expr.canonical or "")
            local is_known = (norm ~= "" and known_words[norm]) or (can_norm ~= "" and known_words[can_norm])
            if norm ~= "" and not seen[norm] and (not is_known or expr.type == "new_sense" or is_known_mode) then
                seen[norm] = true
                table.insert(candidates, {
                    text = text, canonical = expr.canonical or text,
                    type = expr.type or "expression", sense = expr.sense
                })
            end
        end
    end

    for _, w in ipairs(cleaner.extract_words(sentence)) do
        if not stopwords.is_function_word(w) and (not known_words[w] or is_known_mode) and not seen[w] then
            local in_expr = false
            for _, expr in ipairs(candidates) do
                if matcher.is_word_in_expression(w, expr.text or "") or matcher.is_word_in_expression(w, expr.canonical or "") then
                    in_expr = true; break
                end
            end
            if not in_expr then
                seen[w] = true
                table.insert(candidates, { text = w, canonical = w, type = "word" })
            end
        end
    end

    if is_known_mode then
        table.insert(candidates, { text = sentence, label = "Todas as palavras da frase", canonical = sentence, type = "all" })
    else
        table.insert(candidates, { text = sentence, label = "Frase inteira", canonical = sentence, type = "sentence" })
    end
    return candidates
end

function M.close_menu()
    M.active = false
    M.menu_overlay:remove()
    for i = 0, 9 do mp.remove_key_binding("minerator-choice-" .. i) end
    mp.remove_key_binding("minerator-cancel-esc")
    mp.remove_key_binding("minerator-cancel-q")
end

local TAG_MAP = {
    new_sense = "{\\1c&HFF88B3&}[Novo Sentido]{\\1c&HFFFFFF&}",
    word      = "{\\1c&H79BAE6&}[Palavra]{\\1c&HFFFFFF&}",
    sentence  = "{\\1c&HAFA39C&}[Sentenca]{\\1c&HFFFFFF&}",
    all       = "{\\1c&HC8D48B&}[Todas]{\\1c&HFFFFFF&}"
}

local function format_candidate_line(key_label, cand)
    local label = cand.label or cand.text
    local tag = TAG_MAP[cand.type] or "{\\1c&HC8D48B&}[Expressao]{\\1c&HFFFFFF&}"
    return string.format("   {\\1c&H79BAE6&}[%s]{\\1c&HFFFFFF&}  %s  %s\\N", key_label, label, tag)
end

local function bind_choice_key(key_str, cand, on_select)
    mp.add_forced_key_binding(key_str, "minerator-choice-" .. key_str, function()
        M.close_menu()
        if on_select then on_select(cand) end
    end)
end

function M.open_menu(candidates, on_select, on_cancel, opts_menu)
    if M.active then M.close_menu() end
    M.active = true
    opts_menu = opts_menu or {}

    local border = opts_menu.border_color or "&H79BAE6&"
    local cancel_col = opts_menu.cancel_color or "&HAFA39C&"
    local title = opts_menu.title_text or "  {\\1c&H79BAE6&}MINERAR NO ANKI{\\1c&HFFFFFF&} — Escolha a palavra ou expressao em foco:\\N"

    local regular, sentence_cand = {}, nil
    for _, c in ipairs(candidates) do
        if c.type == "sentence" and not sentence_cand then sentence_cand = c else table.insert(regular, c) end
    end

    local lines = {
        "{\\an5\\fs22\\b1\\bord2\\3c&H000000&\\shad1\\1c&HFFFFFF&}",
        string.format("{\\1c%s}═══════════════════════════════════════════════{\\1c&HFFFFFF&}\\N", border),
        title,
        string.format("{\\1c%s}───────────────────────────────────────────────{\\1c&HFFFFFF&}\\N", border)
    }

    local max_items = math.min(#regular, 9)
    for i = 1, max_items do
        table.insert(lines, format_candidate_line(tostring(i), regular[i]))
        bind_choice_key(tostring(i), regular[i], on_select)
    end
    if sentence_cand then
        table.insert(lines, format_candidate_line("0", sentence_cand))
        bind_choice_key("0", sentence_cand, on_select)
    end

    local range_lbl = (max_items > 0 and ("1-" .. max_items .. (sentence_cand and ",0" or "")) or "0")
    table.insert(lines, string.format("{\\1c%s}───────────────────────────────────────────────{\\1c&HFFFFFF&}\\N", border))
    table.insert(lines, string.format("  Pressione {\\1c&H79BAE6&}[%s]{\\1c&HFFFFFF&} para escolher | {\\1c%s}[ESC/Q]{\\1c&HFFFFFF&} Cancelar\\N", range_lbl, cancel_col))
    table.insert(lines, string.format("{\\1c%s}═══════════════════════════════════════════════{\\1c&HFFFFFF&}", border))

    local cancel_fn = function() M.close_menu(); if on_cancel then on_cancel() end end
    mp.add_forced_key_binding("ESC", "minerator-cancel-esc", cancel_fn)
    mp.add_forced_key_binding("q", "minerator-cancel-q", cancel_fn)

    M.menu_overlay.data = table.concat(lines, "")
    M.menu_overlay:update()
end

function M.open_known_menu(sentence, classifier, analyzer, manual_cache_file, on_complete)
    local exprs = analyzer and analyzer.find_expressions_in_sentence(sentence) or {}
    local all_known = {}
    for k, v in pairs(classifier.known_words or {}) do all_known[k] = v end
    for k, v in pairs(classifier.manual_known or {}) do all_known[k] = v end

    local candidates = M.extract_candidates(sentence, all_known, exprs, "known")
    if #candidates <= 1 then
        mp.osd_message("[AnkiMinerator] Todas as palavras da frase ja sao conhecidas!", 2.5); return
    end

    mp.set_property_bool("pause", true)
    local menu_opts = {
        title_text = "  {\\1c&HC8CCBD&}JÁ SABIA{\\1c&HFFFFFF&} — Escolha o termo que você já conhece:\\N",
        border_color = "&HC8CCBD&", cancel_color = "&HAFA39C&"
    }
    M.open_menu(candidates, function(selected)
        mp.set_property_bool("pause", false)
        if selected.type == "all" then
            classifier.mark_sentence_as_known(sentence)
            mp.osd_message("[AnkiMinerator] Frase inteira marcada como conhecida!", 2.5)
        else
            classifier.mark_term_as_known(selected.text)
            mp.osd_message(string.format("[AnkiMinerator] '%s' marcado como conhecido!", selected.text), 2.5)
        end
        if manual_cache_file then classifier.save_manual_cache(manual_cache_file) end
        if on_complete then on_complete() end
    end, function() mp.set_property_bool("pause", false) end, menu_opts)
end

return M
