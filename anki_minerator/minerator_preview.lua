-- minerator_preview.lua
-- OSD de previa/edicao antes de enviar o card ao Anki (Enter/t/r/[/]/e/Esc)

local mp = require("mp")
local msg = require("mp.msg")
local cleaner = require("minerator_cleaner")

local M = {}

M.active = false
M.overlay = mp.create_osd_overlay("ass-events")
M._mock_handler = nil

local PREVIEW_KEYS = {
    { key = "ENTER", name = "minerator-prev-enter", action = "submit" },
    { key = "e",     name = "minerator-prev-edit-anki", action = "edit_anki" },
    { key = "r",     name = "minerator-prev-regen", action = "regenerate" },
    { key = "[",     name = "minerator-prev-ext-prev", action = "extend_prev" },
    { key = "]",     name = "minerator-prev-ext-next", action = "extend_next" },
    { key = "t",     name = "minerator-prev-target", action = "edit_term" },
    { key = "ESC",   name = "minerator-prev-esc", action = "cancel" },
    { key = "q",     name = "minerator-prev-q", action = "cancel" }
}

function M.set_mock_handler(fn)
    M._mock_handler = fn
end

function M.close()
    M.active = false
    M.overlay:remove()
    for _, k in ipairs(PREVIEW_KEYS) do
        mp.remove_key_binding(k.name)
    end
end

local function trunc(str, max_len)
    local s = cleaner.ass_escape(str or "")
    if #s <= max_len then return s end
    return s:sub(1, max_len - 3) .. "..."
end

function M.format_ass(job, ai_data, ai_err)
    local d = ai_data or {}
    local meaning_txt = (d.meaning and d.meaning ~= "") and d.meaning
        or (ai_err and ("[IA falhou: " .. tostring(ai_err) .. "]") or "[IA indisponivel]")
    local lines = {
        "{\\an5\\fs20\\b1\\bord2\\3c&H000000&\\shad1\\1c&HFFFFFF&}",
        "{\\1c&H8BD4C8&}════════════════════════════════════════════════════{\\1c&HFFFFFF&}\\N",
        string.format("  {\\1c&H79BAE6&}PREVIA DO CARD{\\1c&HFFFFFF&}  [%s]  {\\1c&HE6BA79&}%s{\\1c&HFFFFFF&}\\N",
            trunc(job.kind or "word", 20), trunc(job.target, 45)),
        "{\\1c&H8BD4C8&}────────────────────────────────────────────────────{\\1c&HFFFFFF&}\\N",
        string.format("  {\\1c&HBDCCC8&}Frase:{\\1c&HFFFFFF&} %s\\N", trunc(job.cue.text, 85)),
        string.format("  {\\1c&HBDCCC8&}Meaning:{\\1c&HFFFFFF&} %s\\N", trunc(meaning_txt, 85)),
        string.format("  {\\1c&HBDCCC8&}Context:{\\1c&HFFFFFF&} %s\\N", trunc(d.context_meaning, 85)),
        string.format("  {\\1c&HBDCCC8&}Sense:{\\1c&HFF88B3&} %s{\\1c&HFFFFFF&}\\N", trunc(d.sense, 50)),
        "{\\1c&H8BD4C8&}────────────────────────────────────────────────────{\\1c&HFFFFFF&}\\N",
        "  {\\1c&H79BAE6&}[Enter]{\\1c&HFFFFFF&} Enviar  {\\1c&H79BAE6&}[t]{\\1c&HFFFFFF&} Termo  {\\1c&H79BAE6&}[r]{\\1c&HFFFFFF&} Regenerar  {\\1c&H79BAE6&}[[ / ]]{\\1c&HFFFFFF&} +/-1 leg  {\\1c&H79BAE6&}[e]{\\1c&HFFFFFF&} Anki  {\\1c&HAFA39C&}[Esc]{\\1c&HFFFFFF&} Cancelar\\N",
        "{\\1c&H8BD4C8&}════════════════════════════════════════════════════{\\1c&HFFFFFF&}"
    }
    return table.concat(lines, "")
end

local function prompt_new_target(current_target, done_cb)
    local ok, inp = pcall(require, "mp.input")
    if not ok or type(inp.get) ~= "function" then
        done_cb({ action = "submit" }); return
    end
    inp.get({
        prompt = "Novo termo alvo: ",
        default_text = current_target or "",
        submit = function(text)
            inp.terminate()
            local trimmed = (text or ""):match("^%s*(.-)%s*$")
            done_cb({ action = "edit_term", new_target = trimmed })
        end,
        closed = function() done_cb({ action = "noop" }) end
    })
end

function M.await_decision(job, ai_data, ai_err)
    if M._mock_handler then return M._mock_handler(job, ai_data, ai_err) end
    local co = assert(coroutine.running(), "preview.await_decision requer coroutine")
    if M.active then M.close() end
    local was_paused = mp.get_property_bool("pause")
    mp.set_property_bool("pause", true)

    M.active = true
    M.overlay.data = M.format_ass(job, ai_data, ai_err)
    M.overlay:update()

    local resolved = false
    local function finish(decision)
        if resolved then return end
        resolved = true
        M.close()
        mp.set_property_bool("pause", was_paused == true)
        local ok_r, err = coroutine.resume(co, decision)
        if not ok_r then msg.error("preview resume: " .. tostring(err)) end
    end

    for _, k in ipairs(PREVIEW_KEYS) do
        mp.add_forced_key_binding(k.key, k.name, function()
            if k.action == "edit_term" then
                M.close()
                prompt_new_target(job.target, finish)
            else
                finish({ action = k.action })
            end
        end)
    end
    return coroutine.yield()
end

return M
