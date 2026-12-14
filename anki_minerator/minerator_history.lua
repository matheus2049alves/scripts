-- minerator_history.lua
-- Historico circular de cues (para estender frase) e pilha de desfazer notas

local mp = require("mp")
local msg = require("mp.msg")
local cleaner = require("minerator_cleaner")

local M = {}

M.MAX_CUES = 20
M.MAX_MINED = 10
M.cues = {}
M.mined_stack = {}
M._pending_undo_at = 0

function M.clear()
    M.cues = {}
    M.mined_stack = {}
    M._pending_undo_at = 0
end

function M.push_cue(cue)
    if not cue or not cue.text or cue.text == "" then return end
    local last = M.cues[#M.cues]
    if last and last.text == cue.text and math.abs((last.start or 0) - (cue.start or 0)) < 0.2 then
        return
    end
    table.insert(M.cues, { text = cue.text, start = cue.start, finish = cue.finish })
    if #M.cues > M.MAX_CUES then table.remove(M.cues, 1) end
end

function M.get_prev_cue(cur_start)
    for i = #M.cues, 1, -1 do
        local c = M.cues[i]
        if (c.start or 0) < (cur_start or 0) - 0.1 then
            return c
        end
    end
    return nil
end

function M.push_mined(entry)
    if not entry or not entry.note_id then return end
    table.insert(M.mined_stack, entry)
    if #M.mined_stack > M.MAX_MINED then table.remove(M.mined_stack, 1) end
end

function M.peek_mined()
    return M.mined_stack[#M.mined_stack]
end

function M.pop_mined()
    return table.remove(M.mined_stack)
end

local function remove_sense_entry(vocab_mod, skey, target_sense)
    local list = (skey ~= "") and vocab_mod.senses[skey] or nil
    if not list or #list == 0 then return end
    if type(target_sense) == "string" and target_sense ~= "" then
        local low = target_sense:lower()
        for i = #list, 1, -1 do
            if tostring(list[i]):lower() == low then table.remove(list, i); break end
        end
    elseif target_sense == nil then
        table.remove(list)
    end
    if #list == 0 then vocab_mod.senses[skey] = nil end
end

-- Desfaz ultimo card com confirmacao em dois toques dentro de 4s
function M.undo_last(anki_mod, vocab_mod, classifier, paths, opts, on_done)
    local top = M.peek_mined()
    if not top then
        mp.osd_message("[AnkiMinerator] Nenhum card recente nesta sessao para desfazer", 2.5)
        return false, "empty"
    end

    local now = os.time()
    if (now - M._pending_undo_at) > 4 then
        M._pending_undo_at = now
        mp.osd_message(string.format("[AnkiMinerator] Pressione %s novamente para apagar card #%s [%s]",
            tostring(opts.key_undo or "Ctrl+z"), tostring(top.note_id), tostring(top.label or top.target)), 4)
        return false, "confirm"
    end

    M._pending_undo_at = 0
    local _, err = anki_mod.request("deleteNotes", { notes = { top.note_id } }, 8)
    if err then
        msg.error("Falha ao apagar nota: " .. tostring(err))
        mp.osd_message("[AnkiMinerator] Erro ao apagar card: " .. tostring(err), 4)
        return false, err
    end

    M.pop_mined()
    if top.kind ~= "sentence" then
        local tnorm = cleaner.normalize_item(top.target or "")
        if tnorm ~= "" and top.kind ~= "new_sense" and top.added_target ~= false then vocab_mod.targets[tnorm] = nil end
        local cnorm = cleaner.normalize_item(top.canonical or "")
        if cnorm ~= "" and top.kind ~= "new_sense" and top.added_canonical ~= false then vocab_mod.targets[cnorm] = nil end
        local skey = (cnorm ~= "" and cnorm) or tnorm
        remove_sense_entry(vocab_mod, skey, top.added_sense)
        vocab_mod.save(paths.vocab_v2, paths.senses_v2)
        vocab_mod.sync_to_classifier(classifier, opts.context_words_as_known)
    end

    mp.osd_message(string.format("[AnkiMinerator] Card #%s [%s] desfeito e removido!", tostring(top.note_id), tostring(top.label)), 3)
    if on_done then on_done() end
    return true, nil
end

return M
