-- minerator_proc.lua
-- Execucao assincrona de subprocessos via coroutines no mpv (evita congelar o player)

local mp = require("mp")
local msg = require("mp.msg")

local M = {}

M._mock_runner = nil

function M.set_runner(fn)
    M._mock_runner = fn
end

function M.is_in_coroutine()
    return coroutine.running() ~= nil
end

local function abort_cmd(req_id)
    if req_id ~= nil and type(mp.abort_async_command) == "function" then
        pcall(mp.abort_async_command, req_id)
    end
end

local function await_async_in_coroutine(co, opts, timeout_s)
    local finished, yielded, sync_res, timer, req_id = false, false, nil, nil, nil
    local function finish(payload)
        if finished then return end
        finished = true
        if timer then timer:kill(); timer = nil end
        if not yielded then sync_res = payload; return end
        local ok_res, res_err = coroutine.resume(co, payload)
        if not ok_res then msg.error("Falha ao retomar coroutine: " .. tostring(res_err)) end
    end

    req_id = mp.command_native_async(opts, function(success, result, err)
        local payload = (success and result) or { status = -1, error_string = err or "async_error" }
        finish(payload)
    end)
    if req_id == nil then return { status = -1, error_string = "command_native_async falhou" } end
    if finished then return sync_res end

    local limit = (tonumber(timeout_s) or 20) + 3
    if type(mp.add_timeout) == "function" then
        timer = mp.add_timeout(limit, function()
            abort_cmd(req_id)
            finish({ status = -1, stderr = "", error_string = "subprocess_timeout" })
        end)
    end
    yielded = true
    return coroutine.yield()
end

-- Executa subprocesso sem bloquear quando dentro de coroutine (com fallback sincrono)
function M.await_subprocess(args, timeout_s)
    if M._mock_runner then
        return M._mock_runner(args, timeout_s)
    end
    local opts = {
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = args
    }
    local co = coroutine.running()
    if not co then
        msg.debug("Subprocesso sincrono (fora de coroutine): " .. tostring(args and args[1]))
        return mp.command_native(opts)
    end
    return await_async_in_coroutine(co, opts, timeout_s)
end

-- Pausa assincrona via mp.add_timeout (no-op em mocks unitarios)
function M.sleep(seconds)
    if M._mock_runner ~= nil then return end
    local sec = tonumber(seconds)
    local co = coroutine.running()
    if not sec or sec <= 0 or not co or type(mp.add_timeout) ~= "function" then return end
    mp.add_timeout(sec, function()
        local ok, err = coroutine.resume(co)
        if not ok then msg.error("Falha ao retomar sleep: " .. tostring(err)) end
    end)
    coroutine.yield()
end

-- Agenda fn para rodar em coroutine isolada com tratamento de erro
function M.spawn(fn, ...)
    local packed_args = { ... }
    local co = coroutine.create(function()
        local ok, err = xpcall(function()
            fn(unpack(packed_args))
        end, debug.traceback)
        if not ok then
            msg.error("Erro em tarefa assincrona:\n" .. tostring(err))
            mp.osd_message("[AnkiMinerator] Erro interno (ver console/log)", 4)
        end
    end)
    local ok, err = coroutine.resume(co)
    if not ok then
        msg.error("Falha ao iniciar coroutine: " .. tostring(err))
    end
    return co
end

return M
