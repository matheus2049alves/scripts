-- minerator_miner.lua
-- Orquestracao assincrona de mineração (dedupe -> midia -> Gemini -> previa -> Anki -> historico)

local mp = require("mp")
local msg = require("mp.msg")
local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local media = require("minerator_media")
local gemini = require("minerator_gemini")
local notetype = require("minerator_notetype")
local card = require("minerator_card")
local vocab = require("minerator_vocab")
local preview = require("minerator_preview")
local history = require("minerator_history")

local M = {}

local function commit_vocab_after_mine(job, ai_data, opts, paths, analyzer_mod)
    if job.kind == "sentence" then return nil end
    local added_t = vocab.add_target(job.target)
    local added_c = false
    if job.canonical and job.canonical ~= job.target then added_c = vocab.add_target(job.canonical) end
    local s_txt = (ai_data and ai_data.sense ~= "" and ai_data.sense) or job.sense or (ai_data and ai_data.meaning)
    local added_s = false
    if s_txt and s_txt ~= "" and vocab.add_sense(job.canonical or job.target, s_txt) then
        added_s = s_txt
    end
    vocab.save(paths.vocab_v2, paths.senses_v2)
    vocab.sync_to_classifier(classifier, opts.context_words_as_known)
    if analyzer_mod then
        analyzer_mod.rebuild_multiwords(classifier.known_words, classifier.manual_known)
        if ai_data and analyzer_mod.mark_expression_mined then
            analyzer_mod.mark_expression_mined(job.canonical or job.target, s_txt, job.video_path)
        end
    end
    return { added_target = added_t, added_canonical = added_c, added_sense = added_s }
end

local function submit_note(job, ai_data, temp_audio, audio_filename, opts)
    local is_minerator = (opts.note_format ~= "basic")
    local allow_dup = (job.kind == "new_sense")
    local tags = { "anki-minerator", "mpv-mining", "kind:" .. tostring(job.kind or "word") }
    if not ai_data then table.insert(tags, "minerator-needs-review") end

    if is_minerator then
        local model_name = opts.minerator_model_name or notetype.MODEL_NAME
        local ok_m, merr = notetype.ensure_model(anki, model_name)
        if not ok_m then return nil, merr end
        return anki.add_note_with_media(
            opts.deck_name, model_name, card.build_minerator_fields(job, ai_data), tags,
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

local function extract_job_audio(job, opts)
    local ext = (opts.audio_format == "opus") and "opus" or "mp3"
    local temp_audio, audio_filename = media.get_temp_filepath(ext)
    local ok, err = media.extract_audio(job.video_path, job.cue.start, job.cue.finish, temp_audio, {
        audio_format = opts.audio_format, audio_normalize = opts.audio_normalize, sub_delay = job.cue.sub_delay
    })
    return ok and temp_audio or nil, audio_filename, err
end

local function fetch_ai(job, opts)
    local api_key = gemini.resolve_api_key(opts.gemini_api_key)
    return gemini.generate_card_structured(job.target, job.cue.text, api_key, {
        kind = job.kind, gemini_model = opts.gemini_model,
        gemini_fallback_models = opts.gemini_fallback_models, gemini_thinking_level = opts.gemini_thinking_level
    })
end

local function apply_extension(job, dec, temp_audio, audio_filename, opts, analyzer_mod)
    local changed = false
    if dec.action == "extend_prev" then
        local prev = history.get_prev_cue(job.cue.start)
            or (analyzer_mod and analyzer_mod.get_prev_cue and analyzer_mod.get_prev_cue(job.video_path, job.cue.start))
        if prev and prev.text ~= "" then
            job.cue.text = prev.text .. " " .. job.cue.text
            job.cue.start = prev.start or job.cue.start
            changed = true
        end
    elseif dec.action == "extend_next" and analyzer_mod then
        local nxt = analyzer_mod.get_next_cue(job.video_path, job.cue.finish)
        if nxt and nxt.text ~= "" then
            job.cue.text = job.cue.text .. " " .. nxt.text
            job.cue.finish = nxt.finish or job.cue.finish
            changed = true
        end
    end
    if changed then
        os.remove(temp_audio)
        local new_audio, new_name = extract_job_audio(job, opts)
        if new_audio then return new_audio, new_name, true end
    end
    return temp_audio, audio_filename, changed
end

local function handle_edit_term(job, new_target, opts, model_name, is_min)
    local new_kind = new_target:find("%s") and "expression" or "word"
    if job.kind == "new_sense" then new_kind = "new_sense" end
    local is_dup, dup_msg = anki.check_duplicate(opts.deck_name, model_name, new_target, new_kind, is_min)
    if is_dup then
        mp.osd_message("[AnkiMinerator] Aviso: " .. tostring(dup_msg), 3)
    end
    job.target, job.canonical, job.label, job.kind = new_target, new_target, new_target, new_kind
    mp.osd_message("[AnkiMinerator] Consultando Gemini para '" .. job.target .. "'...", 5)
    return fetch_ai(job, opts)
end

local function run_preview_loop(job, ai_data, ai_err, temp_audio, audio_filename, opts, analyzer_mod, model_name, is_min)
    while true do
        local dec = preview.await_decision(job, ai_data, ai_err) or { action = "cancel" }
        if dec.action == "submit" or dec.action == "edit_anki" then
            return ai_data, ai_err, temp_audio, audio_filename, false, (dec.action == "edit_anki")
        elseif dec.action == "cancel" then
            return nil, nil, temp_audio, audio_filename, true, false
        elseif dec.action == "regenerate" then
            mp.osd_message("[AnkiMinerator] Regenerando com Gemini...", 5)
            ai_data, ai_err = fetch_ai(job, opts)
        elseif dec.action == "edit_term" and dec.new_target and dec.new_target ~= "" then
            ai_data, ai_err = handle_edit_term(job, dec.new_target, opts, model_name, is_min)
        elseif dec.action == "extend_prev" or dec.action == "extend_next" then
            local ext_changed
            temp_audio, audio_filename, ext_changed = apply_extension(job, dec, temp_audio, audio_filename, opts, analyzer_mod)
            if ext_changed and job.kind == "sentence" then
                mp.osd_message("[AnkiMinerator] Atualizando explicacao da frase...", 4)
                ai_data, ai_err = fetch_ai(job, opts)
            end
        end
    end
end

function M.create_job(cue, candidate)
    local video_path = mp.get_property("path")
    if not video_path or not cue or not cue.text or cue.text == "" then
        return nil, "Nenhuma legenda/video ativo para minerar"
    end
    local temp_snap, snap_filename = media.get_temp_filepath("jpg")
    media.take_screenshot(temp_snap)
    return {
        video_path = video_path, title = mp.get_property("media-title") or "Video",
        time_pos = mp.get_property_osd("time-pos") or "00:00",
        cue = { text = cue.text, start = cue.start, finish = cue.finish, sub_delay = cue.sub_delay or 0 },
        target = candidate.text, canonical = candidate.canonical, sense = candidate.sense,
        kind = candidate.type, label = (candidate.type == "sentence") and "Frase inteira" or candidate.text,
        temp_snap = temp_snap, snap_filename = snap_filename
    }, nil
end

function M.run_job(job, pending_after, opts, paths, on_vocab_updated, analyzer_mod)
    local is_min = (opts.note_format ~= "basic")
    local model_name = is_min and (opts.minerator_model_name or notetype.MODEL_NAME) or opts.model_name
    if is_min then
        local ok_m, merr = notetype.ensure_model(anki, model_name)
        if not ok_m then os.remove(job.temp_snap); mp.osd_message("[AnkiMinerator] " .. tostring(merr), 4); return false end
    end
    local is_dup, dup_msg = anki.check_duplicate(opts.deck_name, model_name, job.canonical or job.target, job.kind, is_min)
    if is_dup then os.remove(job.temp_snap); mp.osd_message("[AnkiMinerator] " .. tostring(dup_msg), 3.5); return false end

    local q_sfx = (pending_after and pending_after > 0) and string.format(" (%d na fila)", pending_after) or ""
    mp.osd_message(string.format("[AnkiMinerator] Minerando '%s'...%s", job.label, q_sfx), 2.5)
    local temp_audio, audio_filename, audio_err = extract_job_audio(job, opts)
    if not temp_audio then os.remove(job.temp_snap); mp.osd_message("[AnkiMinerator] Erro audio: " .. tostring(audio_err), 4); return false end
    job.temp_snap = media.resize_screenshot(job.temp_snap, opts.image_max_height, opts.image_quality)

    local ai_data, ai_err = fetch_ai(job, opts)
    local cancelled, open_anki = false, false
    if opts.preview_before_add and not job.skip_preview then
        ai_data, ai_err, temp_audio, audio_filename, cancelled, open_anki =
            run_preview_loop(job, ai_data, ai_err, temp_audio, audio_filename, opts, analyzer_mod, model_name, is_min)
    end
    if cancelled then os.remove(temp_audio); os.remove(job.temp_snap); mp.osd_message("[AnkiMinerator] Cancelado", 2); return false end

    local note_id, anki_err = submit_note(job, ai_data, temp_audio, audio_filename, opts)
    os.remove(temp_audio); os.remove(job.temp_snap)
    if not note_id then msg.error("Erro AnkiConnect: " .. tostring(anki_err)); mp.osd_message("[AnkiMinerator] Erro Anki: " .. tostring(anki_err), 5); return false end

    if open_anki then anki.request("guiEditNote", { note = note_id }, 5) end
    local delta = commit_vocab_after_mine(job, ai_data, opts, paths, analyzer_mod) or {}
    history.push_mined({
        note_id = note_id, target = job.target, canonical = job.canonical, kind = job.kind, label = job.label,
        added_target = delta.added_target, added_canonical = delta.added_canonical, added_sense = delta.added_sense
    })
    mp.osd_message(ai_data and string.format("[AnkiMinerator] Card #%s criado [%s]!", tostring(note_id), job.label)
        or string.format("[AnkiMinerator] Card #%s criado (IA falhou: %s)", tostring(note_id), tostring(ai_err)), ai_data and 3.5 or 6)
    if on_vocab_updated then on_vocab_updated(job) end
    return true
end

return M
