-- tests/smoke_f3.lua
-- Smoke test de integracao real (AnkiConnect + Gemini) - nao roda no suite offline

local mp = require("mp")
local msg = require("mp.msg")
local utils = require("mp.utils")

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local tests_dir = src:match("^(.*)[/\\][^/\\]+$") or "tests"
local root_dir = (tests_dir == "tests" or tests_dir == ".") and (utils.getcwd() or ".") or tests_dir:gsub("[/\\]tests$", "")
package.path = root_dir .. "/?.lua;" .. package.path

local config = require("minerator_config")
local proc = require("minerator_proc")
local anki = require("minerator_anki")
local notetype = require("minerator_notetype")
local gemini = require("minerator_gemini")
local card = require("minerator_card")
local fs = require("minerator_fs")
local media = require("minerator_media")

local function create_dummy_media()
    local ff = media.find_ffmpeg()
    if not ff then return nil, nil end
    local mp3 = fs.temp_filepath("smoke", "mp3")
    local jpg = fs.temp_filepath("smoke", "jpg")
    proc.await_subprocess({ ff, "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "0.2", mp3 }, 10)
    proc.await_subprocess({ ff, "-y", "-f", "lavfi", "-i", "color=c=black:s=64x64", "-frames:v", "1", jpg }, 10)
    return mp3, jpg
end

local function run_smoke()
    local opts = config.load(root_dir)
    anki.anki_url = opts.anki_url
    local ok_anki, ver = anki.check_status()
    if not ok_anki then msg.info("SMOKE_SKIP: Anki offline (" .. tostring(ver) .. ")"); mp.commandv("quit", "0"); return end

    local ok_m, merr = notetype.ensure_model(anki, opts.minerator_model_name)
    assert(ok_m, "ensure_model falhou: " .. tostring(merr))

    local ai, ai_err = gemini.generate_card_structured("tiptoe", "She tiptoed out of the room.", opts.gemini_api_key, {
        kind = "word", gemini_model = opts.gemini_model,
        gemini_fallback_models = opts.gemini_fallback_models, gemini_thinking_level = opts.gemini_thinking_level
    })
    assert(ai and ai.meaning ~= "", "Gemini falhou: " .. tostring(ai_err))

    local mp3, jpg = create_dummy_media()
    local job = { cue = { text = "She tiptoed out of the room." }, target = "__smoke_tiptoe__", canonical = "__smoke_tiptoe__", kind = "word", title = "SmokeTest", time_pos = "00:01" }
    local fields = card.build_minerator_fields(job, ai)
    local note_id, aerr = anki.add_note_with_media(opts.deck_name, opts.minerator_model_name, fields, { "minerator-smoke" },
        mp3 and { path = mp3, filename = "smoke_test.mp3", fields = { "Audio" } } or nil,
        jpg and { path = jpg, filename = "smoke_test.jpg", fields = { "Image" } } or nil, false)
    if mp3 then os.remove(mp3) end
    if jpg then os.remove(jpg) end
    assert(note_id, "add_note_with_media falhou: " .. tostring(aerr))

    local info = anki.request("notesInfo", { notes = { note_id } }, 8)
    local dup, dmsg = anki.check_duplicate(opts.deck_name, opts.minerator_model_name, "__smoke_tiptoe__", "word", true)
    anki.request("deleteNotes", { notes = { note_id } }, 8)
    assert(info and info[1] and info[1].fields.Sense.value ~= "", "Sense vazio no Anki")
    assert(dup, "check_duplicate deveria bloquear duplicata: " .. tostring(dmsg))
    msg.info(string.format("SMOKE_OK: note=%s audio=%s sense=%s", tostring(note_id), tostring(info[1].fields.Audio.value ~= ""), info[1].fields.Sense.value))
    mp.commandv("quit", "0")
end

proc.spawn(function()
    local ok, err = xpcall(run_smoke, debug.traceback)
    if not ok then
        msg.error("SMOKE_FAIL: " .. tostring(err))
        mp.commandv("quit", "1")
    end
end)
