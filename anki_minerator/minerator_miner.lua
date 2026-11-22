-- minerator_miner.lua
-- Orquestracao assincrona de um job de mineracao (dedupe -> audio -> Gemini -> Anki)

local mp = require("mp")
local msg = require("mp.msg")
local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local media = require("minerator_media")
local gemini = require("minerator_gemini")
local notetype = require("minerator_notetype")
local card = require("minerator_card")
local vocab = require("minerator_vocab")

local M = {}

local function commit_vocab_after_mine(job, ai_data, opts, paths, analyzer_mod)
    if job.kind ~= "sentence" then
        vocab.add_target(job.target)
        if job.canonical and job.canonical ~= job.target then vocab.add_target(job.canonical) end
        local s_txt = (ai_data and ai_data.sense ~= "" and ai_data.sense) or job.sense or (ai_data and ai_data.meaning)
        if s_txt and s_txt ~= "" then
            vocab.add_sense(job.canonical or job.target, s_txt)
        end
        vocab.save(paths.vocab_v2, paths.senses_v2)
        vocab.sync_to_classifier(classifier, opts.context_words_as_known)
        if analyzer_mod then analyzer_mod.rebuild_multiwords(classifier.known_words, classifier.manual_known) end
    end
end

local function submit_note(job, ai_data, temp_audio, audio_filename, opts)
    local is_minerator = (opts.note_format ~= "basic")
    local allow_dup = (job.kind == "new_sense")
    local tags = { "anki-minerator", "mpv-mining", "kind:" .. tostring(job.kind or "word") }

    if is_minerator then
        local model_name = opts.minerator_model_name or notetype.MODEL_NAME
        local ok_m, merr = notetype.ensure_model(anki, model_name)
        if not ok_m then return nil, merr end
        local fields = card.build_minerator_fields(job, ai_data)
        return anki.add_note_with_media(
            opts.deck_name, model_name, fields, tags,
            { path = temp_audio, filename = audio_filename, fields = { "Audio" } },
            { path = job.temp_snap, filename = job.snap_filename, fields = { "Image" } },
            allow_dup
        )
    end

    anki.store_media(audio_filename, temp_audio)
    anki.store_media(job.snap_filename, job.temp_snap)
    local fields = card.build_basic_fields(job, ai_data, opts, audio_filename, job.snap_filename)
    return anki.add_note_with_media(opts.deck_name, opts.model_name, fields, tags, nil, nil, allow_dup)
end

local function check_before_media(job, opts)
    local is_minerator = (opts.note_format ~= "basic")
    local model_name = is_minerator and (opts.minerator_model_name or notetype.MODEL_NAME) or opts.model_name
    if is_minerator then
        local ok_m, merr = notetype.ensure_model(anki, model_name)
        if not ok_m then return true, merr end
    end
    return anki.check_duplicate(opts.deck_name, model_name, job.canonical or job.target, job.kind, is_minerator)
end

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

function M.run_job(job, pending_after, opts, paths, on_vocab_updated, analyzer_mod)
    local is_dup, dup_msg = check_before_media(job, opts)
    if is_dup then
        os.remove(job.temp_snap)
        mp.osd_message("[AnkiMinerator] " .. tostring(dup_msg), 3.5)
        return false
    end

    local q_sfx = (pending_after and pending_after > 0) and string.format(" (%d na fila)", pending_after) or ""
    mp.osd_message(string.format("[AnkiMinerator] Minerando '%s'...%s", job.label, q_sfx), 2.5)

    local ext = (opts.audio_format == "opus") and "opus" or "mp3"
    local temp_audio, audio_filename = media.get_temp_filepath(ext)
    local audio_ok, audio_err = media.extract_audio(job.video_path, job.cue.start, job.cue.finish, temp_audio, {
        audio_format = opts.audio_format, audio_normalize = opts.audio_normalize
    })
    if not audio_ok then
        os.remove(job.temp_snap)
        mp.osd_message("[AnkiMinerator] Erro ao extrair audio: " .. tostring(audio_err), 4)
        return false
    end
    job.temp_snap = media.resize_screenshot(job.temp_snap, opts.image_max_height, opts.image_quality)

    local api_key = gemini.resolve_api_key(opts.gemini_api_key)
    local ai_data, ai_err = gemini.generate_card_structured(job.target, job.cue.text, api_key, {
        kind = job.kind, gemini_model = opts.gemini_model,
        gemini_fallback_models = opts.gemini_fallback_models, gemini_thinking_level = opts.gemini_thinking_level
    })

    local note_id, anki_err = submit_note(job, ai_data, temp_audio, audio_filename, opts)
    os.remove(temp_audio); os.remove(job.temp_snap)
    if not note_id then
        msg.error("Erro AnkiConnect addNote: " .. tostring(anki_err))
        mp.osd_message("[AnkiMinerator] Erro Anki: " .. tostring(anki_err), 5)
        return false
    end

    commit_vocab_after_mine(job, ai_data, opts, paths, analyzer_mod)
    local msg_ok = ai_data and string.format("[AnkiMinerator] Card #%s criado [%s]!", tostring(note_id), job.label)
        or string.format("[AnkiMinerator] Card #%s criado (IA falhou: %s)", tostring(note_id), tostring(ai_err))
    mp.osd_message(msg_ok, ai_data and 3.5 or 6)
    if on_vocab_updated then on_vocab_updated(job) end
    return true
end

return M
