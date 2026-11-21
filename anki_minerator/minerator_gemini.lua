-- minerator_gemini.lua
-- Gerador estruturado de cartoes (JSON Schema) com Google Gemini API

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")
local proc = require("minerator_proc")
local http = require("minerator_http")
local fs = require("minerator_fs")

local M = {}

M.default_model = "gemini-3.5-flash-lite"
M.cached_api_key = nil
M._no_thinking_models = {}

local RETRY_NEXT_STATUS = { [404] = true, [429] = true, [500] = true, [503] = true, [504] = true }

M.RESPONSE_SCHEMA = {
    type = "OBJECT",
    required = { "ipa", "meaning", "sense" },
    properties = {
        ipa = { type = "STRING" },
        meaning = { type = "STRING" },
        synonyms = { type = "ARRAY", items = { type = "STRING" } },
        context_meaning = { type = "STRING" },
        nuance = { type = "STRING" },
        culture = { type = "STRING" },
        sense = { type = "STRING" },
        other_expressions = { type = "ARRAY", items = { type = "STRING" } }
    }
}

function M.sanitize_api_key(raw_key)
    if not raw_key then return "" end
    return (raw_key:gsub("[%s\r\n]", ""))
end

function M.resolve_api_key(configured_key)
    local key = M.sanitize_api_key(configured_key)
    if key ~= "" then return key end
    if M.cached_api_key ~= nil then return M.cached_api_key end

    key = M.sanitize_api_key(os.getenv("GEMINI_API_KEY"))
    if key ~= "" then M.cached_api_key = key; return key end

    local res = proc.await_subprocess({
        "powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
        "[System.Environment]::GetEnvironmentVariable('GEMINI_API_KEY', 'User')"
    }, 8)
    if res and res.status == 0 and res.stdout and res.stdout ~= "" then
        key = M.sanitize_api_key(res.stdout)
        if key ~= "" then M.cached_api_key = key; return key end
    end
    M.cached_api_key = ""
    return ""
end

function M.save_debug_log(action, payload_str, response_str, error_info, api_key)
    local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
    local path = utils.join_path(fs.get_logs_dir(script_dir), "last_" .. (action or "card") .. ".json")
    local mask = fs.mask_secret(api_key)
    local safe_resp = (mask ~= "" and response_str) and response_str:gsub(api_key, mask) or response_str
    fs.write_json(path, {
        timestamp = os.date("%Y-%m-%d %H:%M:%S"),
        action = action or "card",
        key_hint = mask,
        payload = payload_str,
        raw_response = safe_resp,
        error = error_info
    })
end

function M.build_card_prompt(expression, sentence, kind)
    if kind == "sentence" then
        return string.format([[You are an expert English lexicographer creating high-yield Anki flashcards for an advanced learner.
Explain the FULL SENTENCE below in context.

Original Sentence: "%s"

STRICT REQUIREMENTS:
- Strictly monolingual in English (no Portuguese). Plain text values only (no HTML tags).
- ipa: phonetic rhythm or key phrase IPA.
- meaning: clear explanation of the full sentence in English.
- synonyms: array of 2-3 natural English paraphrases.
- context_meaning: what the speaker implies in this situation.
- nuance: tone and register (informal, colloquial, sarcastic, formal, etc.).
- culture: idiomatic structure or cultural background.
- other_expressions: array of idioms/phrasal verbs present in the sentence (or empty array).
- sense: concise 2-4 word summary of the core idea.]], sentence)
    end
    return string.format([[You are an expert English lexicographer creating high-yield Anki flashcards for an advanced learner.
Analyze the target expression in context.

Target Expression: "%s"
Original Sentence: "%s"

STRICT REQUIREMENTS:
- Strictly monolingual in English (no Portuguese). Plain text values only (no HTML tags).
- ipa: phonetic transcription of the target expression.
- meaning: clear dictionary-style definition in English.
- synonyms: array of 2-4 English synonyms.
- context_meaning: exact meaning in this specific sentence.
- nuance: tone and register (informal, colloquial, formal, literary, etc.).
- culture: origins or real-world usage notes.
- other_expressions: array of other idioms/phrasal verbs in the sentence (or empty array).
- sense: concise 2-4 word core meaning used for polysemy matching.]], expression, sentence)
end

local function normalize_string_list(val)
    local out = {}
    if type(val) == "table" then
        for _, v in ipairs(val) do
            local s = tostring(v or ""):match("^%s*(.-)%s*$")
            if s and s ~= "" then table.insert(out, s) end
        end
    elseif type(val) == "string" and val ~= "" then
        for part in val:gmatch("[^,]+") do
            local s = part:match("^%s*(.-)%s*$")
            if s and s ~= "" then table.insert(out, s) end
        end
    end
    return out
end

function M.parse_structured_response(raw_text)
    if not raw_text or raw_text == "" then return nil, "Texto vazio" end
    local clean = raw_text:gsub("^```[a-zA-Z]*\r?\n", ""):gsub("\r?\n```%s*$", "")
    local data, err = utils.parse_json(clean)
    if not data or type(data) ~= "table" then
        return nil, "JSON invalido do Gemini: " .. tostring(err)
    end
    return {
        ipa = tostring(data.ipa or ""),
        meaning = tostring(data.meaning or ""),
        synonyms = normalize_string_list(data.synonyms),
        context_meaning = tostring(data.context_meaning or ""),
        nuance = tostring(data.nuance or ""),
        culture = tostring(data.culture or ""),
        sense = tostring(data.sense or ""),
        other_expressions = normalize_string_list(data.other_expressions)
    }, nil
end

function M.structured_to_plain_text(d, heading)
    if not d then return nil end
    local lines = {
        heading or "Analysis",
        "IPA: " .. (d.ipa ~= "" and d.ipa or "/.../"),
        "Meaning: " .. d.meaning,
        "Synonyms: " .. (#d.synonyms > 0 and table.concat(d.synonyms, ", ") or "None"),
        "",
        "Expression Breakdown:",
        "• Meaning in Context: " .. d.context_meaning,
        "• Nuance (Tone & Register): " .. d.nuance,
        "• Cultural Implications & Context: " .. d.culture,
        "• Other Idioms / Phrasal Verbs in Sentence: " .. (#d.other_expressions > 0 and table.concat(d.other_expressions, ", ") or "None")
    }
    return table.concat(lines, "\n")
end

local function format_escaped_line(line)
    local esc = fs.html_escape(line)
    local prefixes = { "IPA:", "Meaning:", "Synonyms:", "Expression Breakdown:", "Sentence:", "• Meaning", "• Nuance", "• Cultural", "• Other" }
    for _, p in ipairs(prefixes) do
        if esc:sub(1, #p) == p then return (esc:gsub("^([^:]+:)", "<b>%1</b>")) end
    end
    return esc
end

function M.format_back_html(raw_text, source_title, time_formatted)
    if not raw_text or raw_text == "" then return "" end
    local lines = {}
    for line in raw_text:gmatch("[^\r\n]+") do
        local trimmed = line:match("^%s*(.-)%s*$") or ""
        if trimmed ~= "" then table.insert(lines, format_escaped_line(trimmed)) end
    end
    local footer = source_title and string.format('<br><br><small style="color: #6b7280;">Source: %s @ %s</small>',
        fs.html_escape(source_title), fs.html_escape(time_formatted or "00:00")) or ""
    return string.format('<div style="text-align: left; line-height: 1.6; font-size: 16px;">%s%s</div>', table.concat(lines, "<br>"), footer)
end

function M.get_blank_template(expression, sentence, source_title, time_formatted)
    return string.format('<div style="text-align: left; line-height: 1.6; font-size: 16px;"><b>%s</b><br><b>Meaning:</b> [Enter definition]<br><b>Sentence:</b> "%s"<br><small style="color: #6b7280;">Source: %s @ %s</small></div>',
        fs.html_escape(expression), fs.html_escape(sentence), fs.html_escape(source_title or "Local Video"), fs.html_escape(time_formatted or "00:00"))
end

function M.build_model_list(preferred, fallback_csv)
    local list, seen = {}, {}
    local function add(m)
        local s = tostring(m or ""):match("^%s*(.-)%s*$") or ""
        if s ~= "" and not seen[s] then seen[s] = true; table.insert(list, s) end
    end
    add(preferred or M.default_model)
    for part in tostring(fallback_csv or ""):gmatch("[^,]+") do add(part) end
    return list
end

local function build_payload_json(prompt, use_thinking, thinking_level, use_schema)
    local gen_cfg = {
        temperature = 0.2,
        maxOutputTokens = 1024,
        responseMimeType = "application/json"
    }
    if use_schema ~= false then gen_cfg.responseSchema = M.RESPONSE_SCHEMA end
    if use_thinking and (thinking_level == "minimal" or thinking_level == "off") then
        gen_cfg.thinkingConfig = { thinkingBudget = 0 }
    end
    return utils.format_json({
        contents = { { parts = { { text = prompt } } } },
        generationConfig = gen_cfg
    })
end

local function call_model_once(model, prompt, clean_key, thinking_level)
    local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent", model)
    local headers = { ["x-goog-api-key"] = clean_key }
    local use_thinking = (thinking_level == "minimal" or thinking_level == "off") and not M._no_thinking_models[model]
    local json_body = build_payload_json(prompt, use_thinking, thinking_level, true)
    local resp = http.post_json(url, json_body, { headers = headers, timeout = 15 })

    if resp.status == 400 and use_thinking then
        M._no_thinking_models[model] = true
        json_body = build_payload_json(prompt, false, thinking_level, true)
        resp = http.post_json(url, json_body, { headers = headers, timeout = 15 })
    end
    if resp.status == 400 then
        json_body = build_payload_json(prompt, false, thinking_level, false)
        resp = http.post_json(url, json_body, { headers = headers, timeout = 15 })
    end
    if resp.status == 0 then
        resp = http.post_json(url, json_body, { headers = headers, timeout = 15 })
    end
    return resp, json_body
end

function M.generate_card_structured(expression, sentence, api_key, opts)
    opts = opts or {}
    local clean_key = M.resolve_api_key(api_key)
    if clean_key == "" then return nil, "Chave Gemini vazia (conf ou GEMINI_API_KEY)" end

    local prompt = M.build_card_prompt(expression, sentence, opts.kind)
    local models = M.build_model_list(opts.gemini_model or M.default_model, opts.gemini_fallback_models)
    local last_err = nil

    for _, model in ipairs(models) do
        local resp, json_body = call_model_once(model, prompt, clean_key, opts.gemini_thinking_level or "minimal")
        if resp.status == 200 and resp.body ~= "" then
            local data = utils.parse_json(resp.body)
            local text = data and data.candidates and #data.candidates > 0
                and data.candidates[1].content and data.candidates[1].content.parts
                and data.candidates[1].content.parts[1].text
            local parsed, perr = M.parse_structured_response(text)
            if parsed then
                M.save_debug_log("card", json_body, resp.body, nil, clean_key)
                return parsed, nil, model
            end
            last_err = perr or "Resposta sem conteudo estruturado"
        else
            local data = utils.parse_json(resp.body or "")
            local api_msg = data and data.error and data.error.message or resp.err or ("HTTP " .. tostring(resp.status))
            last_err = string.format("(%s) %s", model, tostring(api_msg))
            M.save_debug_log("card", json_body, resp.body, last_err, clean_key)
            if resp.status == 0 or not RETRY_NEXT_STATUS[resp.status] then break end
        end
    end
    msg.warn("Gemini falhou: " .. tostring(last_err))
    return nil, last_err or "Nenhum modelo Gemini respondeu", nil
end

return M
