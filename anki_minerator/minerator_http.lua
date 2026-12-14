-- minerator_http.lua
-- Cliente HTTP baseado em curl.exe com payload e headers em arquivos temporarios

local utils = require("mp.utils")
local msg = require("mp.msg")
local proc = require("minerator_proc")
local fs = require("minerator_fs")

local M = {}

local function non_empty(s)
    if type(s) ~= "string" then return nil end
    local t = s:match("^%s*(.-)%s*$")
    return (t and t ~= "") and t or nil
end

local function escape_curl_val(val)
    return tostring(val):gsub("\\", "\\\\"):gsub('"', '\\"')
end

-- Monta arquivo de configuracao do curl (-K) ocultando URL/headers da linha de comando
function M.build_curl_config(url, headers, body_path, timeout_s)
    local lines = {
        string.format('url = "%s"', escape_curl_val(url)),
        "silent",
        "show-error",
        string.format("max-time = %d", tonumber(timeout_s) or 15),
        'write-out = "\\n%{http_code}"'
    }
    if body_path then
        table.insert(lines, 'request = "POST"')
        table.insert(lines, 'header = "Content-Type: application/json"')
        table.insert(lines, string.format('data-binary = "@%s"', escape_curl_val(body_path)))
    end
    for k, v in pairs(headers or {}) do
        table.insert(lines, string.format('header = "%s: %s"', escape_curl_val(k), escape_curl_val(v)))
    end
    return table.concat(lines, "\n") .. "\n"
end

function M.parse_http_response(raw_stdout)
    if not raw_stdout or raw_stdout == "" then return 0, "" end
    local body, code_str = raw_stdout:match("^(.*)\r?\n(%d%d%d)%s*$")
    if code_str then
        return tonumber(code_str) or 0, body
    end
    local only_code = raw_stdout:match("^%s*(%d%d%d)%s*$")
    if only_code then
        return tonumber(only_code) or 0, ""
    end
    return 0, raw_stdout
end

local function execute_curl(url, headers, body_str, timeout_s)
    local body_path = nil
    if body_str ~= nil then
        body_path = fs.temp_filepath("minerator_body", "json")
        if not fs.write_atomic(body_path, body_str) then
            return { status = 0, body = "", err = "Falha ao gravar body temporario", curl_exit = -1, offline = false, timeout = false }
        end
    end

    local cfg_path = fs.temp_filepath("minerator_curl", "cfg")
    local cfg_text = M.build_curl_config(url, headers, body_path, timeout_s)
    if not fs.write_atomic(cfg_path, cfg_text) then
        if body_path then os.remove(body_path) end
        return { status = 0, body = "", err = "Falha ao gravar config temporaria do curl", curl_exit = -1, offline = false, timeout = false }
    end

    local res = proc.await_subprocess({ "curl.exe", "-K", cfg_path }, timeout_s)
    os.remove(cfg_path)
    if body_path then os.remove(body_path) end

    if not res or res.status ~= 0 then
        local exit_code = (res and tonumber(res.status)) or -1
        local err_msg = (res and (non_empty(res.stderr) or non_empty(res.error_string)))
            or string.format("Falha HTTP/curl (exit %s)", tostring(exit_code))
        local is_offline = (exit_code == 6 or exit_code == 7)
        local is_timeout = (exit_code == 28 or err_msg:find("timeout", 1, true) ~= nil)
        msg.debug("HTTP curl falha: " .. tostring(err_msg))
        return {
            status = 0, body = "", err = err_msg,
            curl_exit = exit_code, offline = is_offline, timeout = is_timeout
        }
    end

    local http_code, resp_body = M.parse_http_response(res.stdout)
    return { status = http_code, body = resp_body, err = nil, curl_exit = 0, offline = false, timeout = false }
end

function M.post_json(url, payload_tbl, opts)
    opts = opts or {}
    local body_str = type(payload_tbl) == "string" and payload_tbl or utils.format_json(payload_tbl or {})
    if not body_str then
        return { status = 0, body = "", err = "Falha ao serializar JSON", curl_exit = -1, offline = false, timeout = false }
    end
    return execute_curl(url, opts.headers, body_str, opts.timeout or 15)
end

function M.get(url, opts)
    opts = opts or {}
    return execute_curl(url, opts.headers, nil, opts.timeout or 10)
end

return M
