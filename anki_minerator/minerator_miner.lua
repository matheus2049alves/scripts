-- minerator_miner.lua
-- Orquestracao assincrona de um job de mineracao (snapshot -> audio -> Gemini -> Anki)

local mp = require("mp")
local msg = require("mp.msg")
local cleaner = require("minerator_cleaner")
local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local media = require("minerator_media")
local gemini = require("minerator_gemini")
local selector = require("minerator_selector")
local matcher = require("minerator_matcher")
local fs = require("minerator_fs")

local M = {}

local function commit_vocab_after_mine(job, back_html, paths)
    if job.kind == "sentence" then return end
    local norm = cleaner.normalize_item(job.target)
    if norm ~= "" then classifier.known_words[norm] = true end
    if job.canonical and job.canonical ~= job.target then
        local cnorm = cleaner.normalize_item(job.canonical)
        if cnorm ~= "" then classifier.known_words[cnorm] = true end
    end
    anki.save_cache(paths.vocab_cache, classifier.known_words)

    local s_txt = job.sense or matcher.extract_meaning_from_back(back_html)
    if s_txt and s_txt ~= "" then
        local k = cleaner.normalize_item(job.canonical or job.target)
        if anki.add_sense(classifier.known_senses, k, s_txt) then
            anki.save_senses_cache(paths.senses_cache, classifier.known_senses)
        end
    end
end

local function build_front_html(job, audio_filename, snap_filename)
    local hl_sentence = (job.kind == "sentence")
        and fs.html_escape(job.cue.text)
        or selector.highlight_term(fs.html_escape(job.cue.text), job.target)
    return string.format(
        '<div style="font-size: 22px; line-height: 1.4; margin-bottom: 8px;">%s</div><br>[sound:%s]<br><img src="%s">',
        hl_sentence, audio_filename, snap_filename
    )
end

local function notify_result(note_id, label_osd, ai_text, ai_err)
    if ai_text then
        mp.osd_message(string.format("[AnkiMinerator] Card #%s criado [%s]!", tostring(note_id), label_osd), 3.5)
    else
        mp.osd_message(string.format("[AnkiMinerator] Card #%s criado (IA falhou: %s)", tostring(note_id), tostring(ai_err)), 6)
    end
end

-- Captura screenshot e metadados imediatos antes de enfileirar o job
function M.create_job(cue, candidate)
    local video_path = mp.get_property("path")
    if not video_path or not cue or not cue.text or cue.text == "" then
        return nil, "Nenhuma legenda/video ativo para minerar"
    end
    local temp_snap, snap_filename = media.get_temp_filepath("jpg")
    media.take_screenshot(temp_snap)

    return {
        video_path = video_path,
        title = mp.get_property("media-title") or "Video",
        time_pos = mp.get_property_osd("time-pos") or "00:00",
        cue = { text = cue.text, start = cue.start, finish = cue.finish },
        target = candidate.text,
        canonical = candidate.canonical,
        sense = candidate.sense,
        kind = candidate.type,
        label = (candidate.type == "sentence") and "Frase inteira" or candidate.text,
        temp_snap = temp_snap,
        snap_filename = snap_filename
    }, nil
end

function M.run_job(job, pending_after, opts, paths, on_vocab_updated)
    local queue_suffix = (pending_after and pending_after > 0) and string.format(" (%d na fila)", pending_after) or ""
    mp.osd_message(string.format("[AnkiMinerator] Minerando '%s'...%s", job.label, queue_suffix), 2.5)

    local temp_audio, audio_filename = media.get_temp_filepath("mp3")
    local audio_ok, audio_err = media.extract_audio(job.video_path, job.cue.start, job.cue.finish, temp_audio)
    if not audio_ok then
        os.remove(job.temp_snap)
        msg.error("Extracao de audio falhou: " .. tostring(audio_err))
        mp.osd_message("[AnkiMinerator] Erro ao extrair audio: " .. tostring(audio_err), 4)
        return false
    end

    local api_key = gemini.resolve_api_key(opts.gemini_api_key)
    local ai_text, ai_err = gemini.generate_card_back(job.target, job.cue.text, api_key, opts.gemini_model, job.kind)
    local back_html = ai_text and gemini.format_back_html(ai_text, job.title, job.time_pos)
        or gemini.get_blank_template(job.label, job.cue.text, job.title, job.time_pos)

    anki.store_media(audio_filename, temp_audio)
    anki.store_media(job.snap_filename, job.temp_snap)
    local fields = {
        [opts.front_field] = build_front_html(job, audio_filename, job.snap_filename),
        [opts.back_field] = back_html
    }
    local note_id, anki_err = anki.add_card(opts.deck_name, opts.model_name, fields, { "anki-minerator", "mpv-mining" })
    os.remove(temp_audio); os.remove(job.temp_snap)

    if not note_id then
        msg.error("Erro AnkiConnect addNote: " .. tostring(anki_err))
        mp.osd_message("[AnkiMinerator] Erro Anki: " .. tostring(anki_err), 5)
        return false
    end

    commit_vocab_after_mine(job, back_html, paths)
    notify_result(note_id, job.label, ai_text, ai_err)
    if on_vocab_updated then on_vocab_updated(job) end
    return true
end

return M
