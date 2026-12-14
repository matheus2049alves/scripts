-- main.lua
-- AnkiMinerator para mpv (Windows)
-- Bootstrap, eventos de legenda e registro de atalhos

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")

local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
package.path = script_dir .. "/?.lua;" .. package.path

local config = require("minerator_config")
local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local media = require("minerator_media")
local selector = require("minerator_selector")
local analyzer = require("minerator_analyzer")
local migration = require("minerator_migration")
local proc = require("minerator_proc")
local jobs = require("minerator_jobs")
local miner = require("minerator_miner")
local vocab = require("minerator_vocab")
local overlay_mod = require("minerator_overlay")
local preview = require("minerator_preview")
local history = require("minerator_history")
local fs = require("minerator_fs")

local opts = config.load(script_dir)
anki.anki_url = opts.anki_url
classifier.lemmatize = opts.lemmatize
media.ffmpeg_path, analyzer.ffmpeg_path = opts.ffmpeg_path, opts.ffmpeg_path
media.audio_padding_start, media.audio_padding_end = opts.audio_padding_start, opts.audio_padding_end

local vocab_v2, senses_v2 = vocab.get_v2_paths(script_dir)
local paths = {
    vocab_legacy = (opts.cache_path ~= "") and opts.cache_path or utils.join_path(script_dir, "vocab_cache.json"),
    senses_legacy = utils.join_path(script_dir, "senses_cache.json"),
    vocab_v2 = vocab_v2,
    senses_v2 = senses_v2,
    manual_cache = utils.join_path(fs.get_cache_dir(script_dir), "manual_known.json"),
    manual_legacy = utils.join_path(script_dir, "manual_known_cache.json"),
    sync_meta = utils.join_path(script_dir, "sync_meta.json")
}

local needs_full_sync = migration.run_if_needed(script_dir, paths.vocab_legacy, paths.senses_legacy, paths.sync_meta, {
    vocab_v2 = paths.vocab_v2, senses_v2 = paths.senses_v2,
    manual_new = paths.manual_cache, manual_legacy = paths.manual_legacy
})

local function sync_vocab_state()
    vocab.sync_to_classifier(classifier, opts.context_words_as_known)
    analyzer.rebuild_multiwords(classifier.known_words, classifier.manual_known)
end

local function init_vocabulary()
    classifier.load_manual_cache(paths.manual_cache, paths.manual_legacy)
    local loaded = vocab.load(paths.vocab_v2, paths.vocab_legacy, paths.senses_v2, paths.senses_legacy)
    if loaded then sync_vocab_state(); return end
    if opts.tsv_fallback_path and opts.tsv_fallback_path ~= "" and anki.load_from_tsv(opts.tsv_fallback_path) then
        vocab.save(paths.vocab_v2, paths.senses_v2)
        sync_vocab_state()
    end
end

local function refresh_overlay()
    overlay_mod.refresh(opts, analyzer)
end

local function enqueue_mining(cue, candidate)
    local job, err = miner.create_job(cue, candidate)
    if not job then mp.osd_message("[AnkiMinerator] " .. tostring(err), 2.5); return end
    jobs.enqueue(job, function(j, pending)
        miner.run_job(j, pending, opts, paths, refresh_overlay, analyzer)
    end)
end

local function open_mining_selector(direct)
    if selector.active or preview.active then
        mp.osd_message("[AnkiMinerator] Conclua ou cancele o menu/previa aberto", 2); return
    end
    local last_cue = overlay_mod.get_fresh_cue(8.0)
    if not last_cue or not last_cue.text then mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa", 2); return end
    local cue_snap = { text = last_cue.text, start = last_cue.start, finish = last_cue.finish, sub_delay = last_cue.sub_delay or 0 }
    local exprs = analyzer.find_expressions_in_sentence(
        cue_snap.text, classifier.known_words, classifier.manual_known, cue_snap.start, opts.strict_cue_matching
    )
    local candidates = selector.extract_candidates(
        cue_snap.text, classifier.known_words, exprs, nil, classifier.is_word_known
    )

    if direct or (#candidates == 2 and candidates[1].type ~= "sentence") then
        enqueue_mining(cue_snap, candidates[1]); return
    end
    local was_paused = mp.get_property_bool("pause")
    mp.set_property_bool("pause", true)
    selector.open_menu(candidates, function(sel)
        mp.set_property_bool("pause", was_paused == true); enqueue_mining(cue_snap, sel)
    end, function() mp.set_property_bool("pause", was_paused == true) end)
end

local function perform_full_reload(silent)
    if not silent then mp.osd_message("[AnkiMinerator] Sincronizando com AnkiConnect...", 1.5) end
    local res = anki.fetch_deck_vocabulary(opts.deck_name, opts.front_field, opts.back_field)
    if not res then
        init_vocabulary()
        if not silent then mp.osd_message("[AnkiMinerator] Anki offline. Vocabulario local mantido", 3) end
        return
    end
    if res.partial then
        init_vocabulary()
        mp.osd_message(string.format("[AnkiMinerator] Sync parcial (%d lotes falharam). Cache mantido!", res.failed_batches), 4.5)
        return
    end
    vocab.save(paths.vocab_v2, paths.senses_v2)
    sync_vocab_state()
    migration.clear_full_sync_flag(paths.sync_meta); needs_full_sync = false
    mp.osd_message(string.format("[AnkiMinerator] Vocabulario atualizado: %d termos!", vocab.count_known(opts.context_words_as_known)), 3)
    refresh_overlay()
end

local function try_daily_sync()
    proc.spawn(function()
        if needs_full_sync and anki.check_status() then
            mp.osd_message("[AnkiMinerator] Reconstruindo vocabulario limpo do Anki...", 2.5)
            perform_full_reload(true); return
        end
        if not opts.auto_sync_daily then return end
        local count, serr = anki.sync_daily(opts.deck_name, opts.auto_sync_days_back, paths.sync_meta,
            paths.vocab_v2, paths.senses_v2, opts.front_field, opts.back_field, fs)
        if count and count > 0 then
            sync_vocab_state()
            mp.osd_message(string.format("[AnkiMinerator] Sync diario: +%d novos termos!", count), 3.5)
            refresh_overlay()
        elseif serr and serr:match("^partial_sync:") then
            mp.osd_message("[AnkiMinerator] Sync diario parcial; cache anterior mantido", 4)
        end
    end)
end

local function trigger_expression_analysis()
    if analyzer.cancel() then
        mp.osd_message("[AnkiMinerator] Cancelando analise de expressoes...", 2.5); return
    end
    local vp = mp.get_property("path")
    if not vp then mp.osd_message("[AnkiMinerator] Nenhum video aberto", 3); return end
    proc.spawn(function()
        mp.osd_message("[AnkiMinerator] Localizando legenda do video...", 2)
        local ok, err = analyzer.analyze_video_subtitles(vp, nil, opts.gemini_api_key, opts.gemini_model,
            function(c, t, f) mp.osd_message(string.format("[AnkiMinerator] Analisando: %d/%d lotes (%d expr)...", c, t, f or 0), 15) end,
            function(tot, errs, cancelled)
                if cancelled then mp.osd_message("[AnkiMinerator] Analise cancelada.", 3); return end
                local m = (tot > 0) and string.format("[AnkiMinerator] Analise concluida! %d expressoes.", tot)
                    or string.format("[AnkiMinerator] Analise finalizada. 0 expressoes (Erros: %d)", errs or 0)
                mp.osd_message(m, 5); refresh_overlay()
            end, opts)
        if not ok then mp.osd_message("[AnkiMinerator] Falha: " .. tostring(err), 6) end
    end)
end

init_vocabulary(); try_daily_sync()
mp.register_event("file-loaded", function()
    history.cues = {}; analyzer.active_cues = {}
    local vp = mp.get_property("path"); if vp then analyzer.load_cached_expressions(vp) end
    try_daily_sync()
end)
mp.register_event("shutdown", function() overlay_mod.on_shutdown() end)
mp.observe_property("sid", "native", function()
    analyzer.active_cues = {}
    local vp = mp.get_property("path")
    if vp then analyzer.load_cached_expressions(vp) end
    refresh_overlay()
end)
mp.observe_property("sub-text", "string", function(_, val) overlay_mod.update(val, opts, analyzer) end)
mp.observe_property("sub-visibility", "bool", function(_, val) overlay_mod.on_sub_visibility_change(val) end)
mp.observe_property("sub-pos", "number", refresh_overlay)
mp.observe_property("sub-scale", "number", refresh_overlay)

config.bind_keys(opts, {
    key_mine = function() try_daily_sync(); open_mining_selector(false) end,
    key_mine_direct = function() try_daily_sync(); open_mining_selector(true) end,
    key_analyze = trigger_expression_analysis,
    key_toggle_color = function()
        opts.color_enabled = not opts.color_enabled
        mp.osd_message("[AnkiMinerator] Legenda Colorida: " .. (opts.color_enabled and "Ativada" or "Desativada"), 2)
        overlay_mod.update(mp.get_property("sub-text"), opts, analyzer)
    end,
    key_reload_vocab = function() proc.spawn(function() perform_full_reload(false) end) end,
    key_mark_known = function()
        if selector.active or preview.active then return end
        local last_cue = overlay_mod.get_fresh_cue(8.0)
        if not last_cue or not last_cue.text then mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa", 2); return end
        selector.open_known_menu(last_cue.text, classifier, analyzer, paths.manual_cache, function()
            analyzer.rebuild_multiwords(classifier.known_words, classifier.manual_known)
            classifier.rebuild_lemma_index()
            refresh_overlay()
        end)
    end,
    key_postpone = function()
        local last_cue = overlay_mod.get_fresh_cue(8.0)
        if last_cue then
            local exprs = analyzer.find_expressions_in_sentence(
                last_cue.text, classifier.known_words, classifier.manual_known, last_cue.start, opts.strict_cue_matching
            )
            classifier.mark_sentence_as_postponed(last_cue.text, exprs)
            refresh_overlay()
        end
    end,
    key_undo = function()
        proc.spawn(function()
            history.undo_last(anki, vocab, classifier, paths, opts, function()
                sync_vocab_state()
                refresh_overlay()
            end)
        end)
    end
})
msg.info("AnkiMinerator carregado")
