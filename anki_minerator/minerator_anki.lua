-- minerator_anki.lua
-- Comunicacao com AnkiConnect via curl no mpv (Windows)

local utils = require("mp.utils")
local cleaner = require("minerator_cleaner")
local matcher = require("minerator_matcher")

local M = {}

M.anki_url = "http://127.0.0.1:8765"
M.known_senses = {}

-- Executa uma requisicao sincrona ao AnkiConnect via curl
function M.request(action, params)
    local json_str = utils.format_json({ action = action, version = 6, params = params or {} })
    if not json_str then return nil, "Falha ao serializar JSON para AnkiConnect" end

    local res = mp.command_native({
        name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { "curl.exe", "-s", "--max-time", "5", "-X", "POST", "-H", "Content-Type: application/json", "-d", json_str, M.anki_url }
    })

    if res.status ~= 0 or not res.stdout or res.stdout == "" then
        return nil, "AnkiConnect inacessivel em " .. M.anki_url
    end

    local data, parse_err = utils.parse_json(res.stdout)
    if parse_err or not data then return nil, "Resposta invalida do AnkiConnect: " .. tostring(parse_err) end
    if data.error then return nil, tostring(data.error) end
    return data.result, nil
end

function M.check_status()
    local version, err = M.request("version")
    if err or not version then return false, err or "Desconectado" end
    return true, "AnkiConnect v" .. tostring(version)
end

function M.get_model_fields(model_name)
    local fields, err = M.request("modelFieldNames", { modelName = model_name })
    return (fields and not err) and fields or { "Front", "Back" }
end

function M.store_media(filename, local_file_path)
    return M.request("storeMediaFile", { filename = filename, path = local_file_path })
end

function M.add_card(deck_name, model_name, fields_table, tags_table)
    local note_params = {
        deckName = deck_name, modelName = model_name, fields = fields_table,
        tags = tags_table or { "anki-minerator", "mpv-mining" },
        options = { allowDuplicate = false, duplicateScope = "deck" }
    }
    return M.request("addNote", { note = note_params })
end

-- Adiciona um sentido semantico evitando duplicatas exatas (case-insensitive)
function M.add_sense(senses_tbl, term, meaning)
    if not senses_tbl or not term or term == "" or not meaning then return false end
    local trimmed = meaning:match("^%s*(.-)%s*$") or ""
    if trimmed == "" then return false end
    local key = cleaner.normalize_item(term)
    if key == "" then return false end

    senses_tbl[key] = senses_tbl[key] or {}
    local low = trimmed:lower()
    for _, existing in ipairs(senses_tbl[key]) do
        if existing:lower() == low then return false end
    end
    table.insert(senses_tbl[key], trimmed)
    return true
end

-- Extrai destaques e palavras limpas de uma frente e verso
function M.extract_front_vocab(front_val, back_val, known_words, senses_tbl)
    if not front_val or front_val == "" then return 0 end
    local count = 0
    local meaning = (senses_tbl and back_val) and matcher.extract_meaning_from_back(back_val) or ""

    for _, tag in ipairs({ "<span[^>]*>(.-)</span>", "<b[^>]*>(.-)</b>" }) do
        for hl in front_val:gmatch(tag) do
            local clean_hl = cleaner.remove_media_refs(cleaner.remove_html_and_tags(hl))
            local hn = cleaner.normalize_item(clean_hl)
            if hn ~= "" and not hn:find("%d") then
                if not known_words[hn] then known_words[hn] = true; count = count + 1 end
                if meaning ~= "" then M.add_sense(senses_tbl, hn, meaning) end
            end
        end
    end

    local clean_text = cleaner.remove_media_refs(cleaner.remove_html_and_tags(front_val))
    for _, w in ipairs(cleaner.extract_words(clean_text)) do
        if not known_words[w] then known_words[w] = true; count = count + 1 end
    end
    return count
end

local function resolve_field_val(fields, preferred, fallbacks)
    if preferred and fields[preferred] and fields[preferred].value then return fields[preferred].value end
    for _, name in ipairs(fallbacks) do
        if fields[name] and fields[name].value then return fields[name].value end
    end
    return nil
end

local function extract_words_from_notes(notes, known_words, front_field, back_field)
    local count = 0
    for _, note in ipairs(notes) do
        local fields = note.fields or {}
        local front_val = resolve_field_val(fields, front_field, { "Front", "Frente" })
        if not front_val then
            for _, f_data in pairs(fields) do front_val = f_data.value; break end
        end
        local back_val = resolve_field_val(fields, back_field, { "Back", "Verso" })
        count = count + M.extract_front_vocab(front_val, back_val, known_words, M.known_senses)
    end
    return count
end

local function fetch_vocabulary_by_query(query, front_field, back_field)
    local note_ids, err = M.request("findNotes", { query = query })
    if err or not note_ids then return nil, err or "Nenhuma nota encontrada" end
    if #note_ids == 0 then return {}, nil end

    local words = {}
    local batch_size = 500
    for i = 1, #note_ids, batch_size do
        local batch = {}
        for j = i, math.min(i + batch_size - 1, #note_ids) do table.insert(batch, note_ids[j]) end
        local notes_info = M.request("notesInfo", { notes = batch })
        if notes_info then
            extract_words_from_notes(notes_info, words, front_field, back_field)
        end
    end
    return words, nil
end

function M.fetch_deck_vocabulary(deck_name, front_field, back_field)
    M.known_senses = {}
    return fetch_vocabulary_by_query('deck:"' .. deck_name .. '"', front_field, back_field)
end

function M.fetch_incremental_vocabulary(deck_name, days_back, front_field, back_field)
    local days = tonumber(days_back) or 7
    local query = string.format('deck:"%s" (added:%d or edited:%d)', deck_name, days, days)
    return fetch_vocabulary_by_query(query, front_field, back_field)
end

function M.load_from_tsv(tsv_path)
    local f = io.open(tsv_path, "r")
    if not f then return nil, "Nao foi possivel abrir o arquivo TSV: " .. tostring(tsv_path) end
    local known_words, lines_read = {}, 0
    for line in f:lines() do
        if not line:match("^#") and line:match("%S") then
            local front, back = line:match("^([^\t]+)\t?(.*)$")
            if front then
                M.extract_front_vocab(front, back, known_words, nil)
                lines_read = lines_read + 1
            end
        end
    end
    f:close()
    return known_words, lines_read
end

function M.save_cache(cache_path, known_words)
    local word_list = {}
    for w, _ in pairs(known_words) do table.insert(word_list, w) end
    local json_str = utils.format_json(word_list)
    if not json_str then return false end
    local f = io.open(cache_path, "w"); if not f then return false end
    f:write(json_str); f:close()
    return true
end

function M.load_cache(cache_path)
    local f = io.open(cache_path, "r"); if not f then return nil end
    local content = f:read("*all"); f:close()
    local list = utils.parse_json(content)
    if not list or type(list) ~= "table" then return nil end
    local known_words = {}
    for _, w in ipairs(list) do known_words[w] = true end
    return known_words
end

function M.save_senses_cache(cache_path, senses)
    if not cache_path or cache_path == "" then return false end
    local f = io.open(cache_path, "w"); if not f then return false end
    f:write(utils.format_json(senses or {}) or "{}"); f:close()
    return true
end

function M.load_senses_cache(cache_path)
    if not cache_path or cache_path == "" then return {} end
    local f = io.open(cache_path, "r"); if not f then return {} end
    local content = f:read("*all"); f:close()
    local data = utils.parse_json(content)
    return (data and type(data) == "table") and data or {}
end

function M.get_last_sync_date(meta_path)
    local f = io.open(meta_path, "r"); if not f then return nil end
    local content = f:read("*all"); f:close()
    local data = utils.parse_json(content)
    return (data and type(data) == "table") and data.last_sync_date or nil
end

function M.save_last_sync_date(meta_path, date_str)
    local f = io.open(meta_path, "w"); if not f then return false end
    f:write(utils.format_json({ last_sync_date = date_str or os.date("%Y-%m-%d"), timestamp = os.time() }) or "{}")
    f:close()
    return true
end

function M.is_synced_today(meta_path)
    return M.get_last_sync_date(meta_path) == os.date("%Y-%m-%d")
end

function M.sync_daily(deck_name, days_back, meta_path, known_words, cache_path, front_field, senses_path, back_field)
    if M.is_synced_today(meta_path) then return nil, "already_synced" end
    if not M.check_status() then return nil, "anki_offline" end

    local inc_words, err = M.fetch_incremental_vocabulary(deck_name, days_back, front_field, back_field)
    if not inc_words then return nil, err end

    local added = 0
    for w, _ in pairs(inc_words) do
        if not known_words[w] then known_words[w] = true; added = added + 1 end
    end

    M.save_last_sync_date(meta_path)
    if added > 0 then M.save_cache(cache_path, known_words) end
    if senses_path then M.save_senses_cache(senses_path, M.known_senses) end
    return added, nil
end

return M
