-- minerator_gemini.lua
-- Gerador do verso de cartoes em ingles com Google Gemini API (assincrono)

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")
local proc = require("minerator_proc")
local http = require("minerator_http")
local fs = require("minerator_fs")

local M = {}

M.default_model = "gemini-3.5-flash-lite"
M.cached_models = nil
M.cached_api_key = nil

function M.sanitize_api_key(raw_key)
    if not raw_key then return "" end
    return (raw_key:gsub("[%s\r\n]", ""))
end

-- Resolve e cacheia a chave na sessao (config -> env -> Registro do Windows)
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

local function sort_gemini_models(models)
    local flash_lite, flash_std, others, sorted = {}, {}, {}, {}
    for _, item in ipairs(models) do
        local name = (item.name or ""):gsub("^models/", "")
        local can_gen = false
        for _, m in ipairs(item.supportedGenerationMethods or {}) do
            if m == "generateContent" then can_gen = true; break end
        end
        if can_gen and name:match("gemini") and not name:match("image") and not name:match("tts") and not name:match("computer%-use") then
            if name:match("flash%-lite") then table.insert(flash_lite, name)
            elseif name:match("flash") then table.insert(flash_std, name)
            else table.insert(others, name) end
        end
    end
    for _, list in ipairs({ flash_lite, flash_std, others }) do
        for _, m in ipairs(list) do table.insert(sorted, m) end
    end
    return sorted
end

function M.fetch_available_models(api_key)
    if M.cached_models and #M.cached_models > 0 then return M.cached_models end
    local clean_key = M.resolve_api_key(api_key)
    local fallback = { M.default_model, "gemini-3.5-flash", "gemini-flash-latest" }
    if clean_key == "" then return { M.default_model } end

    local resp = http.get("https://generativelanguage.googleapis.com/v1beta/models", {
        headers = { ["x-goog-api-key"] = clean_key }, timeout = 8
    })
    if resp.status ~= 200 or resp.body == "" then return fallback end
    local data = utils.parse_json(resp.body)
    if not data or not data.models then return fallback end

    local sorted = sort_gemini_models(data.models)
    M.cached_models = (#sorted > 0) and sorted or fallback
    return M.cached_models
end

function M.save_debug_log(action, payload_str, response_str, error_info, api_key)
    local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
    local logs_dir = fs.get_logs_dir(script_dir)
    local path = utils.join_path(logs_dir, "last_" .. (action or "card") .. ".json")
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

local BOLD_LABELS = {
    "IPA:", "Meaning:", "Synonyms:", "Expression Breakdown:", "Sentence:",
    "• Meaning in Context:", "• Nuance", "• Cultural", "• Other"
}

local function format_escaped_line(line)
    local esc = fs.html_escape(line)
    for _, lbl in ipairs(BOLD_LABELS) do
        if esc:sub(1, #lbl) == lbl then
            return (esc:gsub("^([^:]+:)", "<b>%1</b>"))
        end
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
    local footer = ""
    if source_title then
        footer = string.format('<br><br><small style="color: #6b7280;">Source: %s @ %s</small>',
            fs.html_escape(source_title), fs.html_escape(time_formatted or "00:00"))
    end
    return string.format('<div style="text-align: left; line-height: 1.6; font-size: 16px;">%s%s</div>',
        table.concat(lines, "<br>"), footer)
end

function M.get_blank_template(expression, sentence, source_title, time_formatted)
    return string.format([[<div style="text-align: left; line-height: 1.6; font-size: 16px;">
<b>%s</b><br>
<b>IPA:</b> /.../<br>
<b>Meaning:</b> [Enter definition]<br>
<b>Synonyms:</b> [Enter synonyms]<br><br>
<b>Expression Breakdown:</b><br>
<b>Sentence:</b> "%s"<br>
• <b>Meaning in Context:</b> <br>
• <b>Nuance (Tone &amp; Register):</b> <br>
• <b>Cultural Implications:</b> <br>
• <b>Other Idioms / Phrasal Verbs in Sentence:</b> None<br><br>
<small style="color: #6b7280;">Source: %s @ %s</small>
</div>]], fs.html_escape(expression), fs.html_escape(sentence),
        fs.html_escape(source_title or "Local Video"), fs.html_escape(time_formatted or "00:00"))
end

function M.build_card_prompt(expression, sentence, kind)
    if kind == "sentence" then
        return string.format([[You are an expert English lexicographer creating high-yield Anki flashcards for an advanced learner.
Create the back of an Anki flashcard explaining the FULL SENTENCE below in context.

Original Sentence: "%s"

STRICT NORMATIVE REQUIREMENTS:
1. STRICTLY MONOLINGUAL IN ENGLISH. DO NOT write or translate anything to Portuguese.
2. OUTPUT CLEAN HUMAN-READABLE PLAIN TEXT ONLY. DO NOT use any HTML tags (NO <div>, <p>, <strong>, <b>, <ul>, <li>).
3. Format with natural line breaks and the exact 5 sections:
Sentence Analysis
IPA: /key_phrase_or_sentence_rhythm/
Meaning: clear explanation of the full sentence in English
Synonyms: natural paraphrases of this sentence

Expression Breakdown:
• Meaning in Context: what the speaker implies in this situation
• Nuance (Tone & Register): e.g., informal, colloquial, formal, sarcastic
• Cultural Implications & Context: idiomatic structure or cultural background
• Other Idioms / Phrasal Verbs in Sentence: note any idioms, slang or phrasal verbs present or "None"
4. Do NOT wrap in markdown backticks (```). Return plain text directly.]], sentence)
    end
    return string.format([[You are an expert English lexicographer creating high-yield Anki flashcards for an advanced learner.
Create the back of an Anki flashcard for the following expression in context.

Target Expression: "%s"
Original Sentence: "%s"

STRICT NORMATIVE REQUIREMENTS:
1. STRICTLY MONOLINGUAL IN ENGLISH. DO NOT write or translate anything to Portuguese.
2. OUTPUT CLEAN HUMAN-READABLE PLAIN TEXT ONLY. DO NOT use any HTML tags (NO <div>, <p>, <strong>, <b>, <ul>, <li>).
3. Format with natural line breaks and the exact 5 sections:
%s
IPA: /phonetic_transcription/
Meaning: clear definition in English
Synonyms: comma-separated list of synonyms

Expression Breakdown:
• Meaning in Context: exact meaning in this specific sentence
• Nuance (Tone & Register): e.g., informal, colloquial, formal, literary
• Cultural Implications & Context: origins, real-world usage
• Other Idioms / Phrasal Verbs in Sentence: note any others present or "None"
4. Do NOT wrap in markdown backticks (```). Return plain text directly.]], expression, sentence, expression)
end

local function extract_gemini_text(raw_body)
    local data, parse_err = utils.parse_json(raw_body or "")
    local parts = data and data.candidates and #data.candidates > 0 and data.candidates[1].content and data.candidates[1].content.parts
    if parts and #parts > 0 and parts[1].text then
        return (parts[1].text:gsub("^```[a-z]*\r?\n", ""):gsub("\r?\n```$", "")), nil
    end
    if data and data.error then
        return nil, string.format("Gemini %s: %s", tostring(data.error.code or 400), tostring(data.error.message))
    end
    return nil, parse_err or "Resposta sem conteudo"
end

function M.generate_card_back(expression, sentence, api_key, preferred_model, kind)
    local clean_key = M.resolve_api_key(api_key)
    if clean_key == "" then return nil, "Chave Gemini vazia (conf ou GEMINI_API_KEY)" end

    local payload = {
        contents = { { parts = { { text = M.build_card_prompt(expression, sentence, kind) } } } },
        generationConfig = { temperature = 0.2, maxOutputTokens = 1024 }
    }
    local json_body = utils.format_json(payload)
    local family = M.fetch_available_models(clean_key)
    local models = {}
    if preferred_model and preferred_model ~= "" then table.insert(models, preferred_model) end
    for _, m in ipairs(family) do if m ~= preferred_model then table.insert(models, m) end end

    local last_err = nil
    for _, model in ipairs(models) do
        local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent", model)
        local resp = http.post_json(url, json_body, { headers = { ["x-goog-api-key"] = clean_key }, timeout = 15 })
        if resp.err or resp.status == 0 then
            last_err = resp.err or "Falha de conexao"
        else
            local txt, err_msg = extract_gemini_text(resp.body)
            if txt then
                M.save_debug_log("card", json_body, resp.body, nil, clean_key)
                return txt, nil, model
            end
            last_err = string.format("(%s) %s", model, err_msg)
            M.save_debug_log("card", json_body, resp.body, last_err, clean_key)
        end
    end
    msg.warn("Gemini falhou: " .. tostring(last_err))
    return nil, last_err or "Nenhum modelo Gemini respondeu", nil
end

return M
