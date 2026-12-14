-- minerator_gemini.lua
-- Cliente unificado e gerador estruturado (JSON Schema) com Google Gemini API

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")
local proc = require("minerator_proc")
local http = require("minerator_http")
local fs = require("minerator_fs")
local prompts = require("minerator_prompts")

local M = {}

M.default_model = "gemini-3.5-flash-lite"
M.cached_api_key = nil
M._no_thinking_models = {}
M.RESPONSE_SCHEMA = prompts.CARD_SCHEMA
M.build_card_prompt = prompts.build_card_prompt

local RETRY_NEXT_STATUS = {
    [404] = true, [408] = true, [429] = true,
    [500] = true, [502] = true, [503] = true, [504] = true
}

local function non_empty(s)
    if type(s) ~= "string" then return nil end
    local t = s:match("^%s*(.-)%s*$")
    return (t and t ~= "") and t or nil
end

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

local function normalize_card_table(data)
    return {
        ipa = tostring(data.ipa or ""),
        meaning = tostring(data.meaning or ""),
        synonyms = normalize_string_list(data.synonyms),
        context_meaning = tostring(data.context_meaning or ""),
        nuance = tostring(data.nuance or ""),
        culture = tostring(data.culture or ""),
        sense = tostring(data.sense or ""),
        other_expressions = normalize_string_list(data.other_expressions)
    }
end

function M.parse_structured_response(raw_text)
    if not raw_text or raw_text == "" then return nil, "Texto vazio" end
    local clean = raw_text:gsub("^```[a-zA-Z]*\r?\n", ""):gsub("\r?\n```%s*$", "")
    local data, err = utils.parse_json(clean)
    if not data or type(data) ~= "table" then
        return nil, "JSON invalido do Gemini: " .. tostring(err)
    end
    return normalize_card_table(data), nil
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

local function build_payload_json(prompt, schema, use_thinking, thinking_level, model_name, temperature)
    local gen_cfg = {
        temperature = tonumber(temperature) or 0.2,
        maxOutputTokens = 1536,
        responseMimeType = "application/json"
    }
    if schema ~= false and type(schema) == "table" then gen_cfg.responseSchema = schema end
    if use_thinking and (thinking_level == "minimal" or thinking_level == "off") then
        if tostring(model_name or ""):match("^gemini%-3") then
            gen_cfg.thinkingConfig = { thinkingLevel = "MINIMAL" }
        else
            gen_cfg.thinkingConfig = { thinkingBudget = 0 }
        end
    end
    return utils.format_json({
        contents = { { parts = { { text = prompt } } } },
        generationConfig = gen_cfg
    })
end

local function call_model_once(model, prompt, schema, clean_key, thinking_level, timeout_s, temperature)
    local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent", model)
    local headers = { ["x-goog-api-key"] = clean_key }
    local use_thinking = (thinking_level == "minimal" or thinking_level == "off") and not M._no_thinking_models[model]
    local json_body = build_payload_json(prompt, schema, use_thinking, thinking_level, model, temperature)
    local resp = http.post_json(url, json_body, { headers = headers, timeout = timeout_s or 15 })

    if resp.status == 400 and use_thinking and (resp.body or ""):lower():find("thinking") then
        M._no_thinking_models[model] = true
        json_body = build_payload_json(prompt, schema, false, thinking_level, model, temperature)
        resp = http.post_json(url, json_body, { headers = headers, timeout = timeout_s or 15 })
    end
    if resp.status == 400 and schema and ((resp.body or ""):lower():find("schema") or (resp.body or ""):lower():find("responsemimetype")) then
        json_body = build_payload_json(prompt, false, false, thinking_level, model, temperature)
        resp = http.post_json(url, json_body, { headers = headers, timeout = timeout_s or 15 })
    end
    if resp.status == 0 and not resp.timeout and not resp.offline and resp.curl_exit ~= -1 then
        resp = http.post_json(url, json_body, { headers = headers, timeout = timeout_s or 15 })
    end
    return resp, json_body
end

local function extract_candidate_json(resp_body)
    local data = utils.parse_json(resp_body)
    local text = data and data.candidates and #data.candidates > 0
        and data.candidates[1].content and data.candidates[1].content.parts
        and data.candidates[1].content.parts[1].text
    if not text or text == "" then return nil, nil, "Resposta vazia do Gemini" end
    local clean = text:gsub("^```[a-zA-Z]*\r?\n", ""):gsub("\r?\n```%s*$", "")
    local parsed, perr = utils.parse_json(clean)
    if not parsed or type(parsed) ~= "table" then
        return nil, clean, "JSON invalido do Gemini: " .. tostring(perr)
    end
    return parsed, clean, nil
end

local function format_api_error(model, resp)
    local data = utils.parse_json(resp.body or "")
    local msg_api = data and data.error and non_empty(data.error.message)
    local detail = msg_api or non_empty(resp.err) or ("HTTP " .. tostring(resp.status))
    return string.format("(%s) %s", model, detail)
end

-- Cliente JSON unificado com fallback inteligente e backoff para 429
function M.call_generate_json(prompt, schema, api_key, opts)
    opts = opts or {}
    local clean_key = M.resolve_api_key(api_key)
    if clean_key == "" then return nil, nil, "Chave Gemini vazia (conf ou GEMINI_API_KEY)", nil end

    local models = M.build_model_list(opts.gemini_model or M.default_model, opts.gemini_fallback_models)
    local log_act, last_err = opts.log_action or "card", nil

    for _, model in ipairs(models) do
        local resp, json_body = call_model_once(model, prompt, schema, clean_key,
            opts.gemini_thinking_level or "minimal", opts.timeout or 15, opts.temperature)
        if resp.status == 200 and resp.body ~= "" then
            local parsed, clean, perr = extract_candidate_json(resp.body)
            if parsed then
                M.save_debug_log(log_act, json_body, resp.body, nil, clean_key)
                return parsed, clean, nil, model
            end
            last_err = string.format("(%s) %s", model, tostring(perr))
            M.save_debug_log(log_act, json_body, resp.body, last_err, clean_key)
        else
            last_err = format_api_error(model, resp)
            M.save_debug_log(log_act, json_body, resp.body, last_err, clean_key)
            if resp.status == 429 then
                proc.sleep(1.2)
            elseif resp.status == 0 then
                if resp.offline then break end
            elseif not RETRY_NEXT_STATUS[resp.status] then
                break
            end
        end
    end
    return nil, nil, last_err or "Nenhum modelo Gemini respondeu", nil
end

function M.generate_card_structured(expression, sentence, api_key, opts)
    opts = opts or {}
    local prompt = prompts.build_card_prompt(expression, sentence, opts.kind)
    local parsed, _, err, used = M.call_generate_json(prompt, prompts.CARD_SCHEMA, api_key, {
        gemini_model = opts.gemini_model,
        gemini_fallback_models = opts.gemini_fallback_models,
        gemini_thinking_level = opts.gemini_thinking_level,
        log_action = "card",
        timeout = opts.timeout or 15
    })
    if not parsed then
        msg.warn("Gemini falhou: " .. tostring(err))
        return nil, err, nil
    end
    return normalize_card_table(parsed), nil, used
end

return M
