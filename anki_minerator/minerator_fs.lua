-- minerator_fs.lua
-- Utilitarios de sistema de arquivos, JSON atomico, hash, escape HTML e mascaramento

local utils = require("mp.utils")
local msg = require("mp.msg")

local M = {}
local temp_seq = 0

function M.ensure_dir(path)
    if not path or path == "" then return false end
    local info = utils.file_info(path)
    if info and info.is_dir then return true end
    local win_path = path:gsub("/", "\\")
    os.execute('mkdir "' .. win_path .. '" 2>nul')
    info = utils.file_info(path)
    return info ~= nil and info.is_dir == true
end

function M.read_text(path)
    if not path or path == "" then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local content = f:read("*all")
    f:close()
    return content
end

-- Escrita atomica via arquivo temporario + troca segura
function M.write_atomic(path, content)
    if not path or path == "" or content == nil then return false end
    temp_seq = temp_seq + 1
    local tmp = string.format("%s.tmp.%d.%d", path, os.time(), temp_seq)
    local f = io.open(tmp, "wb")
    if not f then
        msg.error("Falha ao abrir arquivo temporario: " .. tostring(tmp))
        return false
    end
    local ok_w = f:write(content)
    f:close()
    if not ok_w then os.remove(tmp); return false end

    local bak = path .. ".bak"
    os.remove(bak)
    local has_orig = (utils.file_info(path) ~= nil)
    if has_orig and not os.rename(path, bak) then
        os.remove(tmp)
        return false
    end
    if not os.rename(tmp, path) then
        if has_orig then os.rename(bak, path) end
        os.remove(tmp)
        return false
    end
    os.remove(bak)
    return true
end

function M.read_json(path)
    local raw = M.read_text(path)
    if not raw or raw == "" then return nil end
    local data, err = utils.parse_json(raw)
    if err or type(data) ~= "table" then return nil end
    return data
end

function M.write_json(path, tbl)
    local encoded = utils.format_json(tbl)
    if not encoded then return false end
    return M.write_atomic(path, encoded)
end

function M.temp_filepath(prefix, extension)
    local temp_dir = os.getenv("TEMP") or "C:\\Windows\\Temp"
    temp_seq = temp_seq + 1
    local filename = string.format("%s_%d_%d_%d.%s",
        prefix or "minerator", os.time(), temp_seq, math.random(100, 999), extension or "tmp")
    return utils.join_path(temp_dir, filename), filename
end

-- Hash FNV-1a 32-bit em hexadecimal para chaves de cache portaveis
function M.fnv1a_hash(str)
    local s = tostring(str or "")
    local hash = 2166136261
    if bit and bit.bxor then
        for i = 1, #s do
            hash = bit.bxor(hash, s:byte(i))
            hash = (hash * 16777619) % 4294967296
        end
    else
        for i = 1, #s do
            hash = ((hash + s:byte(i)) * 16777619) % 4294967296
        end
    end
    return string.format("%08x", hash)
end

local HTML_ENTITIES = {
    ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;",
    ['"'] = "&quot;", ["'"] = "&#39;"
}

function M.html_escape(str)
    if not str then return "" end
    return (tostring(str):gsub("[&<>\"']", HTML_ENTITIES))
end

function M.mask_secret(secret)
    if not secret or secret == "" then return "" end
    local s = tostring(secret)
    if #s <= 8 then return "***" end
    return s:sub(1, 4) .. "..." .. s:sub(-3)
end

function M.get_logs_dir(script_dir)
    local dir = utils.join_path(script_dir, "logs")
    M.ensure_dir(dir)
    return dir
end

function M.get_cache_dir(script_dir)
    local dir = utils.join_path(script_dir, "cache")
    M.ensure_dir(dir)
    return dir
end

return M
