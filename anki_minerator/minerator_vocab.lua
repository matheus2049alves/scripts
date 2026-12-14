-- minerator_vocab.lua
-- Gerenciamento de vocabulario v2 (targets vs context, sentidos e persistencia atomica)

local utils = require("mp.utils")
local cleaner = require("minerator_cleaner")
local fs = require("minerator_fs")

local M = {}

M.targets = {}
M.context = {}
M.senses = {}

function M.new_store()
    return { targets = {}, context = {}, senses = {} }
end

local function add_to_set(set_tbl, word)
    if not word or word == "" then return false end
    if not set_tbl[word] then set_tbl[word] = true; return true end
    return false
end

local function set_to_sorted_list(set_tbl)
    local list = {}
    for k, _ in pairs(set_tbl or {}) do table.insert(list, k) end
    table.sort(list)
    return list
end

function M.reset()
    M.targets = {}
    M.context = {}
end

function M.add_target_to(store, term)
    local norm = cleaner.normalize_item(term)
    if norm == "" or norm:find("%d") then return false end
    return add_to_set(store.targets, norm)
end

function M.add_context_to(store, word)
    local norm = cleaner.normalize_word(word)
    if norm == "" or norm:find("%d") or (#norm == 1 and norm ~= "a" and norm ~= "i") then return false end
    return add_to_set(store.context, norm)
end

function M.add_sense_to(store, term, meaning)
    if not term or term == "" or not meaning then return false end
    local trimmed = tostring(meaning):match("^%s*(.-)%s*$") or ""
    if trimmed == "" then return false end
    local key = cleaner.normalize_item(term)
    if key == "" then return false end

    store.senses[key] = store.senses[key] or {}
    local low = trimmed:lower()
    for _, ex in ipairs(store.senses[key]) do
        if ex:lower() == low then return false end
    end
    table.insert(store.senses[key], trimmed)
    return true
end

function M.add_target(term) return M.add_target_to(M, term) end
function M.add_context_word(word) return M.add_context_to(M, word) end
function M.add_sense(term, meaning) return M.add_sense_to(M, term, meaning) end

function M.replace_from(store)
    M.targets = store.targets or {}
    M.context = store.context or {}
    M.senses = store.senses or {}
end

function M.merge_store(store)
    local added = 0
    for w, _ in pairs(store.targets or {}) do
        if add_to_set(M.targets, w) then added = added + 1 end
    end
    for w, _ in pairs(store.context or {}) do
        add_to_set(M.context, w)
    end
    for k, arr in pairs(store.senses or {}) do
        for _, s in ipairs(arr) do M.add_sense(k, s) end
    end
    return added
end

function M.build_known_set(context_as_known)
    local known = {}
    for w, _ in pairs(M.targets) do known[w] = true end
    if context_as_known ~= false then
        for w, _ in pairs(M.context) do known[w] = true end
    end
    return known
end

function M.sync_to_classifier(classifier, context_as_known)
    classifier.known_words = M.build_known_set(context_as_known)
    classifier.known_senses = M.senses
    if classifier.rebuild_lemma_index then classifier.rebuild_lemma_index() end
end

function M.save(vocab_v2_path, senses_path)
    fs.ensure_dir(vocab_v2_path:match("^(.*)[/\\][^/\\]+$") or "")
    local ok_v = fs.write_json(vocab_v2_path, {
        version = 2,
        targets = set_to_sorted_list(M.targets),
        context = set_to_sorted_list(M.context)
    })
    local ok_s = true
    if senses_path and senses_path ~= "" then
        ok_s = fs.write_json(senses_path, M.senses)
    end
    return ok_v and ok_s
end

-- Carrega cache v2, migrando automaticamente do formato v1 se necessario
function M.load(vocab_v2_path, legacy_vocab_path, senses_path, legacy_senses_path)
    M.reset()
    local data = fs.read_json(vocab_v2_path)
    if data and data.version == 2 then
        for _, w in ipairs(data.targets or {}) do M.targets[w] = true end
        for _, w in ipairs(data.context or {}) do M.context[w] = true end
    elseif legacy_vocab_path then
        local legacy = fs.read_json(legacy_vocab_path)
        if type(legacy) == "table" then
            for _, w in ipairs(legacy) do
                if type(w) == "string" and w ~= "" then M.targets[w] = true end
            end
        end
    end

    local sdata = fs.read_json(senses_path) or (legacy_senses_path and fs.read_json(legacy_senses_path))
    M.senses = (type(sdata) == "table") and sdata or {}
    return (data ~= nil) or (next(M.targets) ~= nil)
end

function M.merge_from(other_targets, other_context)
    return M.merge_store({ targets = other_targets, context = other_context })
end

function M.has_target(term)
    local norm = cleaner.normalize_item(term)
    return norm ~= "" and M.targets[norm] == true
end

function M.count_known(context_as_known)
    local n = 0
    for _ in pairs(M.build_known_set(context_as_known)) do n = n + 1 end
    return n
end

function M.get_v2_paths(script_dir)
    local cache_dir = fs.get_cache_dir(script_dir)
    return utils.join_path(cache_dir, "vocab.json"), utils.join_path(cache_dir, "senses.json")
end

return M
