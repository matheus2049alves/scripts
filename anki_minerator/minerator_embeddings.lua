-- minerator_embeddings.lua
-- Comparacao semantica de polissemia via juiz LLM em lote + fallback por embeddings Gemini

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")
local http = require("minerator_http")
local fs = require("minerator_fs")
local cleaner = require("minerator_cleaner")
local gemini = require("minerator_gemini")
local prompts = require("minerator_prompts")

local M = {}

M.DEFAULT_MODEL = "gemini-embedding-001"
M.DEFAULT_THRESHOLD = 0.88
M.DIMS = 768

function M.normalize_vector(vec)
    if type(vec) ~= "table" or #vec == 0 then return nil end
    local sum = 0
    for i = 1, #vec do sum = sum + vec[i] * vec[i] end
    local norm = math.sqrt(sum)
    if norm <= 0 then return nil end
    local out = {}
    for i = 1, #vec do out[i] = vec[i] / norm end
    return out
end

function M.cosine_similarity(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a == 0 or #a ~= #b then return 0 end
    local dot, na, nb = 0, 0, 0
    for i = 1, #a do
        dot = dot + a[i] * b[i]
        na = na + a[i] * a[i]
        nb = nb + b[i] * b[i]
    end
    local denom = math.sqrt(na) * math.sqrt(nb)
    return (denom > 0) and (dot / denom) or 0
end

local function text_key(text)
    local norm = tostring(text or ""):lower():gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    return fs.fnv1a_hash(norm)
end

function M.get_cache_path(script_dir)
    local dir = fs.get_cache_dir(script_dir or mp.get_script_directory() or ".")
    return utils.join_path(dir, "embeddings.json")
end

function M.load_cache(script_dir)
    local raw = fs.read_json(M.get_cache_path(script_dir)) or {}
    local valid = {}
    for k, v in pairs(raw) do
        if type(v) == "table" and #v == M.DIMS then valid[k] = v end
    end
    return valid
end

function M.save_cache(script_dir, cache)
    return fs.write_json(M.get_cache_path(script_dir), cache or {})
end

function M.batch_embed(texts, api_key, model_name)
    if not texts or #texts == 0 or not api_key or api_key == "" then return {} end
    local model = (model_name and model_name ~= "") and model_name or M.DEFAULT_MODEL
    local reqs = {}
    for _, t in ipairs(texts) do
        table.insert(reqs, {
            model = "models/" .. model,
            content = { parts = { { text = t } } },
            taskType = "SEMANTIC_SIMILARITY",
            outputDimensionality = M.DIMS
        })
    end
    local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:batchEmbedContents", model)
    local resp = http.post_json(url, { requests = reqs }, { headers = { ["x-goog-api-key"] = api_key }, timeout = 20 })
    if resp.status ~= 200 or resp.body == "" then
        msg.warn("batchEmbedContents falhou: HTTP " .. tostring(resp.status))
        return nil
    end
    local data = utils.parse_json(resp.body)
    if not data or not data.embeddings then return nil end
    local out = {}
    for i, item in ipairs(data.embeddings) do
        out[i] = M.normalize_vector(item.values)
    end
    return out
end

local function decision_cache_key(term, det_sense, senses)
    return fs.fnv1a_hash(term .. "|" .. tostring(det_sense):lower() .. "|" .. table.concat(senses, "|"):lower())
end

local function load_decisions_cache(script_dir, opts)
    if opts.cache or opts.disable_llm_judge then return {} end
    local path = utils.join_path(fs.get_cache_dir(script_dir), "polysemy_decisions.json")
    return fs.read_json(path) or {}
end

local function save_decisions_cache(script_dir, opts, dcache)
    if opts.cache or opts.disable_llm_judge then return end
    local path = utils.join_path(fs.get_cache_dir(script_dir), "polysemy_decisions.json")
    fs.write_json(path, dcache)
end

local function collect_polysemy_targets(expressions, senses_map, known_words, dcache)
    local targets, pending = {}, {}
    for _, expr in ipairs(expressions or {}) do
        local can = cleaner.normalize_item(expr.canonical or "")
        local mat = cleaner.normalize_item(expr.matchedText or "")
        local key_term = (can ~= "" and known_words[can] and can) or (mat ~= "" and known_words[mat] and mat) or ""
        local senses = (can ~= "" and senses_map[can]) or (mat ~= "" and senses_map[mat])
        if key_term ~= "" and senses and #senses > 0 and expr.sense and expr.sense ~= "" then
            local ck = decision_cache_key(key_term, expr.sense, senses)
            if dcache[ck] ~= nil then
                expr.is_new_sense = (dcache[ck] == true)
            else
                table.insert(targets, { expr = expr, ck = ck })
                table.insert(pending, {
                    index = #targets, term = key_term, sentence = expr.cue_text or "",
                    detected_sense = expr.sense, known_senses = senses
                })
            end
        end
    end
    return targets, pending
end

local function judge_polysemy_llm(expressions, senses_map, known_words, api_key, opts)
    if opts.disable_llm_judge or not api_key or api_key == "" then return 0, false end
    local script_dir = opts.script_dir or mp.get_script_directory() or "."
    local dcache = load_decisions_cache(script_dir, opts)
    local targets, pending = collect_polysemy_targets(expressions, senses_map, known_words, dcache)
    if #pending == 0 then return 0, true end

    local annotated, any_ok = 0, false
    for i = 1, #pending, 30 do
        local batch = {}
        for j = i, math.min(i + 29, #pending) do table.insert(batch, pending[j]) end
        local parsed = gemini.call_generate_json(prompts.build_polysemy_prompt(batch), prompts.POLYSEMY_SCHEMA, api_key, {
            gemini_model = opts.gemini_model, gemini_fallback_models = opts.gemini_fallback_models,
            gemini_thinking_level = opts.gemini_thinking_level or "minimal", log_action = "polysemy", timeout = 20, temperature = 0.1
        })
        if parsed and type(parsed.decisions) == "table" and #parsed.decisions > 0 then
            any_ok = true
            for _, dec in ipairs(parsed.decisions) do
                local t = targets[tonumber(dec.index) or 0]
                if t and type(dec.is_new_sense) == "boolean" then
                    t.expr.is_new_sense = dec.is_new_sense
                    dcache[t.ck] = dec.is_new_sense
                    annotated = annotated + 1
                end
            end
        end
    end
    if any_ok then save_decisions_cache(script_dir, opts, dcache) end
    return annotated, any_ok
end

local function collect_missing_texts(expressions, senses_map, known_words, cache)
    local missing, seen = {}, {}
    local function add_txt(t)
        if not t or t == "" then return end
        local k = text_key(t)
        if not cache[k] and not seen[k] then seen[k] = t; table.insert(missing, t) end
    end
    for _, expr in ipairs(expressions or {}) do
        local can = cleaner.normalize_item(expr.canonical or "")
        local mat = cleaner.normalize_item(expr.matchedText or "")
        local senses = (can ~= "" and senses_map[can]) or (mat ~= "" and senses_map[mat])
        local is_known = (can ~= "" and known_words[can]) or (mat ~= "" and known_words[mat])
        if is_known and senses and #senses > 0 and expr.sense and expr.sense ~= "" and expr.is_new_sense == nil then
            add_txt(expr.sense)
            for _, s in ipairs(senses) do add_txt(s) end
        end
    end
    return missing
end

-- Anota expr.is_new_sense via juiz LLM com fallback automatico por embeddings
function M.annotate_polysemy(expressions, senses_map, known_words, api_key, opts)
    if not expressions or #expressions == 0 or not senses_map or not known_words then return 0 end
    opts = opts or {}
    local llm_count, llm_ok = judge_polysemy_llm(expressions, senses_map, known_words, api_key, opts)
    if llm_ok and llm_count > 0 then return llm_count end

    local script_dir = opts.script_dir or mp.get_script_directory() or "."
    local cache = opts.cache or M.load_cache(script_dir)
    local missing = collect_missing_texts(expressions, senses_map, known_words, cache)
    if #missing > 0 and api_key and api_key ~= "" then
        for i = 1, #missing, 80 do
            local batch = {}
            for j = i, math.min(i + 79, #missing) do table.insert(batch, missing[j]) end
            local vecs = M.batch_embed(batch, api_key, opts.gemini_embedding_model)
            if vecs then for idx, vec in ipairs(vecs) do cache[text_key(batch[idx])] = vec end end
        end
        if not opts.cache then M.save_cache(script_dir, cache) end
    end

    local threshold = tonumber(opts.sense_similarity_threshold) or M.DEFAULT_THRESHOLD
    local annotated = llm_count
    for _, expr in ipairs(expressions) do
        local can = cleaner.normalize_item(expr.canonical or "")
        local mat = cleaner.normalize_item(expr.matchedText or "")
        local senses = (can ~= "" and senses_map[can]) or (mat ~= "" and senses_map[mat])
        local det_vec = expr.sense and cache[text_key(expr.sense)]
        if expr.is_new_sense == nil and senses and #senses > 0 and det_vec then
            local max_sim, any_vec = -1, false
            for _, s in ipairs(senses) do
                local sv = cache[text_key(s)]
                if sv and #sv == #det_vec then any_vec = true; max_sim = math.max(max_sim, M.cosine_similarity(det_vec, sv)) end
            end
            if any_vec then expr.is_new_sense = (max_sim < threshold); annotated = annotated + 1 end
        end
    end
    return annotated
end

return M
