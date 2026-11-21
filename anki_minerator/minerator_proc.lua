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

    local done, sync_res = false, nil
    local ok_call = mp.command_native_async(opts, function(success, result, err)
        local payload = (success and result) or { status = -1, error_string = err or "async_error" }
        if not done then
            -- Callback disparou antes do yield
            sync_res = payload
            done = true
            return
        end
        local ok_res, res_err = coroutine.resume(co, payload)
        if not ok_res then
            msg.error("Falha ao retomar coroutine: " .. tostring(res_err))
        end
    end)

    if ok_call == nil then
        -- Em ambientes de teste ou erro imediato
        return { status = -1, error_string = "command_native_async falhou" }
    end

    if done then return sync_res end
    done = true
    return coroutine.yield()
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
