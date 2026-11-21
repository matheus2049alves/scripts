-- minerator_migration.lua
-- Saneamento e backup de caches legados (Fase 1)

local utils = require("mp.utils")

local M = {}
M.CURRENT_VERSION = 1

local function read_text(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local c = f:read("*all"); f:close()
    return c
end

local function write_text(path, content)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(content); f:close()
    return true
end

local function ensure_dir(path)
    os.execute('mkdir "' .. path:gsub("/", "\\") .. '" 2>nul')
end

-- Faz copia de seguranca dos JSONs atuais antes de sanitizar
function M.backup_files(script_dir, filenames, stamp)
    local tag = stamp or os.date("%Y%m%d_%H%M%S")
    local bdir = utils.join_path(utils.join_path(script_dir, "cache"), "backup_" .. tag)
    ensure_dir(utils.join_path(script_dir, "cache"))
    ensure_dir(bdir)
    for _, name in ipairs(filenames) do
        local src = utils.join_path(script_dir, name)
        local content = read_text(src)
        if content then write_text(utils.join_path(bdir, name), content) end
    end
    return bdir
end

-- Remove tokens com digitos ou de 1 letra invalida da lista de vocabulario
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

-- Limpa vazamentos ("Synonyms:", "Expression Breakdown:") e deduplica sentidos
function M.sanitize_senses_map(senses)
    if type(senses) ~= "table" then return {} end
    local clean = {}
    for k, arr in pairs(senses) do
        if type(arr) == "table" then
            local seen, out = {}, {}
            for _, s in ipairs(arr) do
                if type(s) == "string" then
                    local trimmed = s:gsub("%s*[Ss]ynonyms%s*:.*$", "")
                        :gsub("%s*[Ee]xpression%s+[Bb]reakdown%s*:.*$", "")
                        :gsub("%s*•.*$", "")
                        :match("^%s*(.-)%s*$") or ""
                    if #trimmed > 2 and not seen[trimmed:lower()] then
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
    local raw = read_text(meta_path)
    if not raw then return {} end
    local data = utils.parse_json(raw)
    return (type(data) == "table") and data or {}
end

function M.write_meta(meta_path, meta)
    return write_text(meta_path, utils.format_json(meta or {}) or "{}")
end

-- Executa migracao unica para caches anteriores a schema_version = 1
function M.run_if_needed(script_dir, vocab_path, senses_path, meta_path)
    local meta = M.read_meta(meta_path)
    if (meta.schema_version or 0) >= M.CURRENT_VERSION then
        return meta.needs_full_sync == true
    end

    M.backup_files(script_dir, { "vocab_cache.json", "senses_cache.json", "manual_known_cache.json", "sync_meta.json" })

    local vraw = read_text(vocab_path)
    if vraw then
        local vlist = utils.parse_json(vraw)
        if type(vlist) == "table" then
            write_text(vocab_path, utils.format_json(M.sanitize_vocab_list(vlist)) or "[]")
        end
    end

    local sraw = read_text(senses_path)
    if sraw then
        local smap = utils.parse_json(sraw)
        if type(smap) == "table" then
            write_text(senses_path, utils.format_json(M.sanitize_senses_map(smap)) or "{}")
        end
    end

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
