-- minerator_jobs.lua
-- Fila serializada de jobs assincronos de mineracao

local mp = require("mp")
local msg = require("mp.msg")
local proc = require("minerator_proc")

local M = {}

M.queue = {}
M.running = false

function M.pending_count()
    return #M.queue
end

function M.is_busy()
    return M.running or #M.queue > 0
end

local function run_next(worker_fn)
    if #M.queue == 0 then
        M.running = false
        return
    end

    M.running = true
    local job = table.remove(M.queue, 1)
    proc.spawn(function()
        local ok, err = xpcall(function()
            worker_fn(job, #M.queue)
        end, debug.traceback)
        if not ok then
            msg.error(string.format("Job '%s' falhou:\n%s", tostring(job.label), tostring(err)))
            mp.osd_message("[AnkiMinerator] Falha na mineracao (ver console/log)", 4)
        end
        run_next(worker_fn)
    end)
end

-- Enfileira um job (com snapshot do cue/screenshot) e dispara o worker se ocioso
function M.enqueue(job, worker_fn)
    table.insert(M.queue, job)
    if M.running then
        mp.osd_message(string.format("[AnkiMinerator] '%s' na fila (%d pendente%s)",
            tostring(job.label or "termo"), #M.queue, #M.queue > 1 and "s" or ""), 2.5)
        return #M.queue
    end
    run_next(worker_fn)
    return 0
end

function M.clear()
    M.queue = {}
    M.running = false
end

return M
