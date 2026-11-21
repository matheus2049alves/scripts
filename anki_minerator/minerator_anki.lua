-- minerator_anki.lua
-- Comunicacao com AnkiConnect: modelo estruturado, dedupe antes da IA e sync robusto

local utils = require("mp.utils")
local msg = require("mp.msg")
local cleaner = require("minerator_cleaner")
local matcher = require("minerator_matcher")
local http = require("minerator_http")
local vocab = require("minerator_vocab")

local M = {}

M.anki_url = "http://127.0.0.1:8765"

function M.request(action, params, timeout_s)
    local payload_str = utils.format_json({
        action = action, version = 6, params = params or {}
    })
    if not payload_str then return nil, "Falha ao serializar JSON para AnkiConnect" end
    -- Em LuaJIT/mpv, tabela vazia {} serializa como []; AnkiConnect exige objeto {}
    payload_str = payload_str:gsub('"params":%[%]', '"params":{}')

    local resp = http.post_json(M.anki_url, payload_str, { timeout = timeout_s or 8 })

    if resp.err or resp.status == 0 or not resp.body or resp.body == "" then
        return nil, "AnkiConnect inacessivel em " .. M.anki_url
    end

    local data, parse_err = utils.parse_json(resp.body)
    if parse_err or not data then
        return nil, "Resposta invalida do AnkiConnect: " .. tostring(parse_err)
    end
    if data.error then return nil, tostring(data.error) end
    return data.result, nil
end

function M.check_status()
    local version, err = M.request("version", nil, 3)
    if err or not version then return false, err or "Desconectado" end
    return true, "AnkiConnect v" .. tostring(version)
end

function M.get_model_fields(model_name)
    local fields, err = M.request("modelFieldNames", { modelName = model_name })
    return (fields and not err) and fields or {}
end

function M.store_media(filename, local_file_path)
    return M.request("storeMediaFile", { filename = filename, path = local_file_path }, 15)
end

-- Adiciona nota com midia atomica (audio/picture anexados apenas se a nota for aceita)
function M.add_note_with_media(deck_name, model_name, fields, tags, audio_spec, picture_spec, allow_dup)
    local note = {
        deckName = deck_name,
        modelName = model_name,
        fields = fields,
        tags = tags or { "anki-minerator", "mpv-mining" },
        options = { allowDuplicate = (allow_dup == true), duplicateScope = "deck" }
    }
    if audio_spec then note.audio = { audio_spec } end
    if picture_spec then note.picture = { picture_spec } end
    return M.request("addNote", { note = note }, 15)
end

-- Verifica duplicata ANTES de chamar Gemini ou extrair audio
function M.check_duplicate(deck_name, model_name, target, kind, is_minerator_model)
    if kind == "new_sense" or kind == "sentence" then return false, nil end
    local clean_target = cleaner.normalize_item(target)
    if clean_target == "" then return false, nil end

    if is_minerator_model then
        local stub = { {
            deckName = deck_name, modelName = model_name,
            fields = { Target = target, Sentence = target },
            options = { allowDuplicate = false, duplicateScope = "deck" }
        } }
        local res, err = M.request("canAddNotesWithErrorDetail", { notes = stub }, 5)
        if not err and type(res) == "table" and res[1] then
            if res[1].canAdd == false then
                return true, string.format("Ja existe card para '%s' no deck", target)
            end
            return false, nil
        end
    end

    if vocab.has_target(clean_target) then
        return true, string.format("Termo '%s' ja esta no vocabulario", target)
    end
    return false, nil
end

local function resolve_field_val(fields, preferred, fallbacks)
    if preferred and fields[preferred] and fields[preferred].value then return fields[preferred].value end
    for _, name in ipairs(fallbacks) do
        if fields[name] and fields[name].value then return fields[name].value end
    end
    return nil
end

-- Extrai vocabulario respeitando note type dedicado vs modelo Basic legado
function M.extract_note_vocab(note, front_field, back_field)
    local fields = note.fields or {}
    if fields.Target and fields.Target.value and fields.Target.value ~= "" then
        local target_clean = cleaner.remove_html_and_tags(fields.Target.value)
        vocab.add_target(target_clean)
        local sense_val = (fields.Sense and fields.Sense.value ~= "" and fields.Sense.value)
            or (fields.Meaning and fields.Meaning.value ~= "" and fields.Meaning.value)
        if sense_val then vocab.add_sense(target_clean, cleaner.remove_html_and_tags(sense_val)) end
        if fields.Sentence and fields.Sentence.value then
            local sent = cleaner.remove_media_refs(cleaner.remove_html_and_tags(fields.Sentence.value))
            for _, w in ipairs(cleaner.extract_words(sent)) do vocab.add_context_word(w) end
        end
        return
    end

    local front_val = resolve_field_val(fields, front_field, { "Front", "Frente" })
    if not front_val then
        for _, f_data in pairs(fields) do front_val = f_data.value; break end
    end
    if not front_val or front_val == "" then return end

    local back_val = resolve_field_val(fields, back_field, { "Back", "Verso" })
    local meaning = back_val and matcher.extract_meaning_from_back(back_val) or ""
    for _, tag in ipairs({ "<span[^>]*>(.-)</span>", "<b[^>]*>(.-)</b>" }) do
        for hl in front_val:gmatch(tag) do
            local hn = cleaner.normalize_item(cleaner.remove_media_refs(cleaner.remove_html_and_tags(hl)))
            if hn ~= "" and not hn:find("%d") then
                vocab.add_target(hn)
                if meaning ~= "" then vocab.add_sense(hn, meaning) end
            end
        end
    end
    local clean_front = cleaner.remove_media_refs(cleaner.remove_html_and_tags(front_val))
    for _, w in ipairs(cleaner.extract_words(clean_front)) do vocab.add_context_word(w) end
end

local function fetch_notes_batch_with_retry(batch)
    local notes_info, err = M.request("notesInfo", { notes = batch }, 15)
    if notes_info then return notes_info, nil end
    msg.warn("Retry em lote de notesInfo: " .. tostring(err))
    return M.request("notesInfo", { notes = batch }, 15)
end

function M.fetch_vocabulary_by_query(query, front_field, back_field, reset_all)
    local note_ids, err = M.request("findNotes", { query = query }, 12)
    if err or not note_ids then return nil, err or "Nenhuma nota encontrada" end

    if reset_all then vocab.reset(); vocab.senses = {} end
    if #note_ids == 0 then return { partial = false, failed_batches = 0, total = 0 }, nil end

    local batch_size, failed_batches = 200, 0
    for i = 1, #note_ids, batch_size do
        local batch = {}
        for j = i, math.min(i + batch_size - 1, #note_ids) do table.insert(batch, note_ids[j]) end
        local notes_info, b_err = fetch_notes_batch_with_retry(batch)
        if notes_info then
            for _, note in ipairs(notes_info) do M.extract_note_vocab(note, front_field, back_field) end
        else
            failed_batches = failed_batches + 1
            msg.error("Lote notesInfo falhou apos retry: " .. tostring(b_err))
        end
    end
    return { partial = (failed_batches > 0), failed_batches = failed_batches, total = #note_ids }, nil
end

function M.fetch_deck_vocabulary(deck_name, front_field, back_field)
    return M.fetch_vocabulary_by_query('deck:"' .. deck_name .. '"', front_field, back_field, true)
end

function M.sync_daily(deck_name, days_back, meta_path, vocab_v2_path, senses_v2_path, front_field, back_field, fs_mod)
    local meta = fs_mod.read_json(meta_path) or {}
    if meta.last_sync_date == os.date("%Y-%m-%d") then return nil, "already_synced" end
    if not M.check_status() then return nil, "anki_offline" end

    local before_targets = 0; for _ in pairs(vocab.targets) do before_targets = before_targets + 1 end
    local days = tonumber(days_back) or 7
    local query = string.format('deck:"%s" (added:%d or edited:%d)', deck_name, days, days)
    local res, err = M.fetch_vocabulary_by_query(query, front_field, back_field, false)
    if not res then return nil, err end
    if res.partial then return nil, string.format("partial_sync:%d", res.failed_batches) end

    vocab.save(vocab_v2_path, senses_v2_path)
    meta.last_sync_date = os.date("%Y-%m-%d"); meta.timestamp = os.time()
    fs_mod.write_json(meta_path, meta)

    local after_targets = 0; for _ in pairs(vocab.targets) do after_targets = after_targets + 1 end
    return math.max(0, after_targets - before_targets), nil
end

function M.load_from_tsv(tsv_path)
    local f = io.open(tsv_path, "r")
    if not f then return false, "Nao foi possivel abrir TSV: " .. tostring(tsv_path) end
    vocab.reset()
    for line in f:lines() do
        if not line:match("^#") and line:match("%S") then
            local front, back = line:match("^([^\t]+)\t?(.*)$")
            if front then
                M.extract_note_vocab({ fields = { Front = { value = front }, Back = { value = back or "" } } }, "Front", "Back")
            end
        end
    end
    f:close()
    return true, nil
end

return M
