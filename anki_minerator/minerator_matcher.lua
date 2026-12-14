-- minerator_matcher.lua
-- Reconhecimento de expressoes (2 e 3 palavras), flexoes e comparador semantico

local lemma = require("minerator_lemma")

local M = {}

M.PARTICLES = {
    ["up"] = true, ["down"] = true, ["in"] = true, ["out"] = true,
    ["off"] = true, ["on"] = true, ["over"] = true, ["under"] = true,
    ["away"] = true, ["back"] = true, ["about"] = true, ["around"] = true,
    ["across"] = true, ["through"] = true, ["along"] = true, ["by"] = true,
    ["forward"] = true, ["ahead"] = true, ["apart"] = true, ["together"] = true,
    ["into"] = true, ["onto"] = true, ["of"] = true, ["with"] = true,
    ["for"] = true, ["to"] = true, ["from"] = true
}

M.IRREGULAR_FORMS = lemma.IRREGULAR_FORMS
M.REVERSE_IRREGULAR = lemma.REVERSE_IRREGULAR
M.get_verb_forms = lemma.get_verb_forms

local function esc_pat(s)
    return (s:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"))
end

local function boundary_pattern(raw_str)
    local pat = esc_pat(raw_str)
    local pre = raw_str:sub(1, 1):match("[%w']") and "%f[%w']" or ""
    local post = raw_str:sub(-1):match("[%w']") and "%f[^%w']" or ""
    return pre .. pat .. post
end

local function find_first_pattern(lower_text, text, patterns)
    for _, pat in ipairs(patterns) do
        local s, e = lower_text:find(pat)
        if s and e then return s, e, text:sub(s, e) end
    end
    return nil
end

local function match_phrasal_verb(lower_text, text, words)
    local verb = words[1]
    local is_three = (#words >= 3) and (M.PARTICLES[words[2]] or M.PARTICLES[words[3]])
    if not is_three and not M.PARTICLES[words[2]] then return nil end

    local tail_pat = is_three and (esc_pat(words[2]) .. "%s+" .. esc_pat(words[3])) or esc_pat(words[2])
    local verb_forms = M.get_verb_forms(verb)

    for _, vform in ipairs(verb_forms) do
        local ev = esc_pat(vform)
        local patterns = {
            "%f[%a]" .. ev .. "%s+" .. tail_pat .. "%f[%A]",
            "%f[%a]" .. ev .. "%s+[%w']+%s+" .. tail_pat .. "%f[%A]",
            "%f[%a]" .. ev .. "%s+[%w']+%s+[%w']+%s+" .. tail_pat .. "%f[%A]"
        }
        local s, e, m = find_first_pattern(lower_text, text, patterns)
        if s and e then return s, e, m end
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
        local s, e = lower_text:find(boundary_pattern(matched))
        if s and e then return s, e, text:sub(s, e) end
    end

    if canonical ~= "" and #canonical > 2 then
        local s, e = lower_text:find(boundary_pattern(canonical))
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

-- Localiza palavra simples ou suas flexoes (verbais/plurais) no texto original
function M.find_single_word_in_text(text, word)
    if not text or text == "" or not word or word == "" then return nil end
    local w = word:lower():match("^%s*(.-)%s*$") or ""
    if w == "" or w:find("%s") then return nil end
    local lower_text = text:lower()

    local forms, seen = {}, {}
    local function add(f)
        if f and f ~= "" and not seen[f] then seen[f] = true; table.insert(forms, f) end
    end
    add(w)
    for _, vf in ipairs(M.get_verb_forms(w)) do add(vf) end
    if w:match("[^aeiou]y$") then add(w:sub(1, -2) .. "ies") end
    add(w .. "s"); add(w .. "es")

    for _, f in ipairs(forms) do
        local s, e = lower_text:find(boundary_pattern(f))
        if s and e then return s, e, text:sub(s, e) end
    end
    return nil
end

function M.is_word_in_expression(word, expr_text)
    if not word or not expr_text then return false end
    local w = word:lower()
    local lower_expr = expr_text:lower()
    if lower_expr:find(boundary_pattern(w)) then return true end

    for token in lower_expr:gmatch("[%w']+") do
        for _, f in ipairs(M.get_verb_forms(token)) do
            if f == w then return true end
        end
    end
    return false
end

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
        :gsub("</[Dd][Ii][Vv]>", "\n"):gsub("</[Pp]>", "\n"):gsub("</[Ll][Ii]>", "\n")
    local clean = with_breaks:gsub("<[^>]+>", " "):gsub("[ \t]+", " ")
    local m = clean:match("[Mm]eaning%s*:%s*([^\r\n]+)") or clean:match("[Ss]ignificado%s*:%s*([^\r\n]+)")
    if not m then return "" end
    m = m:gsub("%s*[Ss]ynonyms%s*:.*$", ""):gsub("%s*[Ee]xpression%s+[Bb]reakdown%s*:.*$", "")
        :gsub("%s*•.*$", ""):gsub("^%s*(.-)%s*$", "%1")
    return (#m > 2) and m or ""
end

return M
