-- minerator_migration.lua
-- Saneamento, backup e migracao de caches v1 -> v2

local utils = require("mp.utils")
local fs = require("minerator_fs")
local stopwords = require("minerator_stopwords")

local M = {}
M.CURRENT_VERSION = 2

function M.backup_files(script_dir, filenames, stamp)
    local tag = stamp or os.date("%Y%m%d_%H%M%S")
    local cache_dir = fs.get_cache_dir(script_dir)
    local bdir = utils.join_path(cache_dir, "backup_" .. tag)
    fs.ensure_dir(bdir)
    for _, name in ipairs(filenames) do
        local src = utils.join_path(script_dir, name)
        local content = fs.read_text(src)
        if content then fs.write_atomic(utils.join_path(bdir, name), content) end
    end
    return bdir
end

function M.sanitize_vocab_list(list)
    if type(list) ~= "table" then return {} end
    local clean, seen = {}, {}
    for _, w in ipairs(list) do
        if type(w) == "string" then
            local lw = w:lower():match("^%s*(.-)%s*$") or ""
            if lw ~= "" and not lw:find("%d") and (#lw > 1 or lw == "a" or lw == "i") and not seen[lw] then
                seen[lw] = true
                table.insert(clean, lw)
            end
        end
    end
    return clean
end

local function clean_single_sense(s)
    local dec = s:gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&apos;", "'"):gsub("&amp;", "&")
    dec = dec:gsub("^%s*\240\159\145\137%s*", ""):gsub("^%s*\226\158\161\239\184\143?%s*", ""):gsub("^%s*>%s*", "")
    local trimmed = dec:gsub("%s*[Ss]ynonyms%s*:.*$", "")
        :gsub("%s*[Ee]xpression%s+[Bb]reakdown%s*:.*$", "")
        :gsub("%s*•.*$", "")
        :match("^%s*(.-)%s*$") or ""
    if #trimmed <= 2 or trimmed:match(":$") then return "" end
    return trimmed
end

local function count_words(s)
    local n = 0
    for _ in tostring(s):gmatch("%S+") do n = n + 1 end
    return n
end

-- Limpa vazamentos, entidades HTML, cabecalhos truncados e chaves invalidas
function M.sanitize_senses_map(senses)
    if type(senses) ~= "table" then return {} end
    local clean = {}
    for k, arr in pairs(senses) do
        local key = tostring(k or ""):lower():match("^%s*(.-)%s*$") or ""
        if type(arr) == "table" and key ~= "" and not stopwords.is_function_word(key) and count_words(key) <= 6 then
            local seen, out = {}, {}
            for _, s in ipairs(arr) do
                if type(s) == "string" then
                    local trimmed = clean_single_sense(s)
                    if trimmed ~= "" and not seen[trimmed:lower()] then
                        seen[trimmed:lower()] = true
                        table.insert(out, trimmed)
                    end
                end
            end
            if #out > 0 then clean[k] = out end
        end
    end
    return clean
end

function M.read_meta(meta_path)
    return fs.read_json(meta_path) or {}
end

function M.write_meta(meta_path, meta)
    return fs.write_json(meta_path, meta or {})
end

local function sanitize_v2_caches(vocab_v2, senses_v2, manual_new, manual_legacy)
    local v2 = vocab_v2 and fs.read_json(vocab_v2)
    if type(v2) == "table" and v2.version == 2 then
        v2.targets = M.sanitize_vocab_list(v2.targets or {})
        v2.context = M.sanitize_vocab_list(v2.context or {})
        fs.write_json(vocab_v2, v2)
    end
    local s2 = senses_v2 and fs.read_json(senses_v2)
    if type(s2) == "table" then fs.write_json(senses_v2, M.sanitize_senses_map(s2)) end

    if manual_new and manual_legacy and not fs.read_text(manual_new) then
        local leg = fs.read_json(manual_legacy)
        if type(leg) == "table" then fs.write_json(manual_new, leg) end
    end
end

function M.run_if_needed(script_dir, vocab_path, senses_path, meta_path, extra)
    local meta = M.read_meta(meta_path)
    if (meta.schema_version or 0) >= M.CURRENT_VERSION then
        return meta.needs_full_sync == true
    end

    M.backup_files(script_dir, { "vocab_cache.json", "senses_cache.json", "manual_known_cache.json", "sync_meta.json" })
    local vlist = vocab_path and fs.read_json(vocab_path)
    if type(vlist) == "table" then fs.write_json(vocab_path, M.sanitize_vocab_list(vlist)) end
    local smap = senses_path and fs.read_json(senses_path)
    if type(smap) == "table" then fs.write_json(senses_path, M.sanitize_senses_map(smap)) end

    if extra then sanitize_v2_caches(extra.vocab_v2, extra.senses_v2, extra.manual_new, extra.manual_legacy) end

    meta.schema_version = M.CURRENT_VERSION
    meta.needs_full_sync = true
    M.write_meta(meta_path, meta)
    return true
end

function M.clear_full_sync_flag(meta_path)
    local meta = M.read_meta(meta_path)
    meta.schema_version = M.CURRENT_VERSION
    meta.needs_full_sync = false
    meta.last_sync_date = os.date("%Y-%m-%d")
    meta.timestamp = os.time()
    M.write_meta(meta_path, meta)
end

return M
