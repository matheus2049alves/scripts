-- minerator_matcher.lua
-- Reconhecimento de expressões, flexões verbais, separáveis e comparador semântico de polissemia

local lemma = require("minerator_lemma")

local M = {}

M.PARTICLES = {
    ["up"] = true, ["down"] = true, ["in"] = true, ["out"] = true,
    ["off"] = true, ["on"] = true, ["over"] = true, ["under"] = true,
    ["away"] = true, ["back"] = true, ["about"] = true, ["around"] = true,
    ["across"] = true, ["through"] = true, ["along"] = true, ["by"] = true,
    ["forward"] = true, ["ahead"] = true, ["apart"] = true, ["together"] = true,
    ["into"] = true, ["onto"] = true
}

M.IRREGULAR_FORMS = lemma.IRREGULAR_FORMS
M.REVERSE_IRREGULAR = lemma.REVERSE_IRREGULAR
M.get_verb_forms = lemma.get_verb_forms

local function match_phrasal_verb(lower_text, text, words)
    local verb, particle = words[1], words[2]
    if not M.PARTICLES[particle] then return nil end

    local verb_forms = M.get_verb_forms(verb)
    local esc_part = particle:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")

    for _, vform in ipairs(verb_forms) do
        local esc_v = vform:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
        -- Contiguo (ex: looked up) ou separavel por 1 a 2 palavras (ex: looked it up)
        local patterns = {
            "%f[%a]" .. esc_v .. "%s+" .. esc_part .. "%f[%A]",
            "%f[%a]" .. esc_v .. "%s+[%w']+%s+" .. esc_part .. "%f[%A]",
            "%f[%a]" .. esc_v .. "%s+[%w']+%s+[%w']+%s+" .. esc_part .. "%f[%A]"
        }
        for _, pat in ipairs(patterns) do
            local s, e = lower_text:find(pat)
            if s and e then return s, e, text:sub(s, e) end
        end
    end
    return nil
end

function M.find_expression_in_text(text, expr_or_str)
    if not text or text == "" or not expr_or_str then return nil end
    local lower_text = text:lower()

    local canonical, matched = "", ""
    if type(expr_or_str) == "table" then
        canonical = (expr_or_str.canonical or ""):lower():match("^%s*(.-)%s*$") or ""
        matched = (expr_or_str.matchedText or ""):lower():match("^%s*(.-)%s*$") or ""
    else
        canonical = tostring(expr_or_str):lower():match("^%s*(.-)%s*$") or ""
    end

    if matched ~= "" and #matched > 2 then
        local s, e = lower_text:find("%f[%a]" .. matched:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1") .. "%f[%A]")
        if s and e then return s, e, text:sub(s, e) end
    end

    if canonical ~= "" and #canonical > 2 then
        local s, e = lower_text:find("%f[%a]" .. canonical:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1") .. "%f[%A]")
        if s and e then return s, e, text:sub(s, e) end
    end

    local words = {}
    for w in canonical:gmatch("[%w']+") do table.insert(words, w) end
    if #words >= 2 then
        local s, e, m = match_phrasal_verb(lower_text, text, words)
        if s and e then return s, e, m end
    end

    return nil
end

function M.is_word_in_expression(word, expr_text)
    if not word or not expr_text then return false end
    local w = word:lower()
    local lower_expr = expr_text:lower()
    if lower_expr:find("%f[%a]" .. w .. "%f[%A]") then return true end

    for token in lower_expr:gmatch("[%w']+") do
        local forms = M.get_verb_forms(token)
        for _, f in ipairs(forms) do
            if f == w then return true end
        end
    end
    return false
end

-- Lematizador simples para comparação de sentido semântico
function M.simple_stem(word)
    local w = word:lower():match("^%s*(.-)%s*$") or ""
    if #w <= 3 then return w end
    if w:match("nesses$") then return w:sub(1, -7) end
    if w:match("ness$") then return w:sub(1, -5) end
    if w:match("tions$") then return w:sub(1, -6) end
    if w:match("tion$") then return w:sub(1, -5) end
    if w:match("ingly$") then return w:sub(1, -6) end
    if w:match("ing$") and #w > 5 then return w:sub(1, -4) end
    if w:match("edly$") then return w:sub(1, -5) end
    if w:match("ed$") and #w > 4 then return w:sub(1, -3) end
    if w:match("ies$") and #w > 4 then return w:sub(1, -4) .. "y" end
    if w:match("es$") and #w > 4 then return w:sub(1, -3) end
    if w:match("ly$") and #w > 4 then return w:sub(1, -3) end
    if w:match("s$") and not w:match("ss$") and #w > 3 then return w:sub(1, -2) end
    return w
end

local SENSE_STOPWORDS = {
    ["a"]=true,["an"]=true,["the"]=true,["and"]=true,["or"]=true,["of"]=true,["to"]=true,["in"]=true,
    ["for"]=true,["with"]=true,["on"]=true,["at"]=true,["by"]=true,["from"]=true,["as"]=true,["is"]=true,
    ["be"]=true,["that"]=true,["this"]=true,["it"]=true,["not"]=true,["someone"]=true,["something"]=true,
    ["de"]=true,["da"]=true,["do"]=true,["em"]=true,["para"]=true,["com"]=true,["um"]=true,["uma"]=true
}

function M.extract_sense_keywords(text)
    local keywords = {}
    if not text or text == "" then return keywords end
    local clean = text:gsub("<[^>]+>", " "):lower()
    for token in clean:gmatch("[%w']+") do
        if #token >= 3 and not SENSE_STOPWORDS[token] and not token:match("^%d+$") then
            local stem = M.simple_stem(token)
            if #stem >= 3 and not SENSE_STOPWORDS[stem] then keywords[stem] = true end
        end
    end
    return keywords
end

function M.compute_sense_overlap(set_a, set_b)
    local size_a, size_b, matches = 0, 0, 0
    for _ in pairs(set_a) do size_a = size_a + 1 end
    for _ in pairs(set_b) do size_b = size_b + 1 end
    if size_a == 0 or size_b == 0 then return 0 end
    for item, _ in pairs(set_a) do
        if set_b[item] then matches = matches + 1 end
    end
    return matches / math.min(size_a, size_b)
end

function M.is_same_sense(detected_sense, known_meanings, threshold)
    if not detected_sense or detected_sense:match("^%s*$") then return true end
    if not known_meanings or #known_meanings == 0 then return false end
    local limit = threshold or 0.34
    local det_keywords = M.extract_sense_keywords(detected_sense)
    local count = 0; for _ in pairs(det_keywords) do count = count + 1 end
    if count == 0 then return true end

    for _, meaning in ipairs(known_meanings) do
        local m_keywords = M.extract_sense_keywords(meaning)
        if M.compute_sense_overlap(det_keywords, m_keywords) >= limit then return true end
    end
    return false
end

function M.extract_meaning_from_back(back_text)
    if not back_text or back_text == "" then return "" end
    local with_breaks = back_text:gsub("<[Bb][Rr]%s*/?>", "\n")
        :gsub("</[Dd][Ii][Vv]>", "\n")
        :gsub("</[Pp]>", "\n")
        :gsub("</[Ll][Ii]>", "\n")
    local clean = with_breaks:gsub("<[^>]+>", " "):gsub("[ \t]+", " ")
    local m = clean:match("[Mm]eaning%s*:%s*([^\r\n]+)") or clean:match("[Ss]ignificado%s*:%s*([^\r\n]+)")
    if not m then return "" end
    m = m:gsub("%s*[Ss]ynonyms%s*:.*$", "")
        :gsub("%s*[Ee]xpression%s+[Bb]reakdown%s*:.*$", "")
        :gsub("%s*•.*$", "")
        :gsub("^%s*(.-)%s*$", "%1")
    return (#m > 2) and m or ""
end

return M
