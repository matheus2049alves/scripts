-- main.lua
-- AnkiMinerator para mpv (Windows)
-- Bootstrap, eventos de legenda e registro de atalhos

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")

local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
package.path = script_dir .. "/?.lua;" .. package.path

local config = require("minerator_config")
local cleaner = require("minerator_cleaner")
local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local media = require("minerator_media")
local selector = require("minerator_selector")
local analyzer = require("minerator_analyzer")
local migration = require("minerator_migration")
local proc = require("minerator_proc")
local jobs = require("minerator_jobs")
local miner = require("minerator_miner")

local opts = config.load(script_dir)
anki.anki_url = opts.anki_url
media.ffmpeg_path, analyzer.ffmpeg_path = opts.ffmpeg_path, opts.ffmpeg_path
media.audio_padding_start, media.audio_padding_end = opts.audio_padding_start, opts.audio_padding_end

local paths = {
    vocab_cache = (opts.cache_path ~= "") and opts.cache_path or utils.join_path(script_dir, "vocab_cache.json"),
    manual_cache = utils.join_path(script_dir, "manual_known_cache.json"),
    sync_meta = utils.join_path(script_dir, "sync_meta.json"),
    senses_cache = utils.join_path(script_dir, "senses_cache.json")
}

local overlay = mp.create_osd_overlay("ass-events")
local last_cue = nil
local needs_full_sync = migration.run_if_needed(script_dir, paths.vocab_cache, paths.senses_cache, paths.sync_meta)

local function init_vocabulary()
    classifier.load_manual_cache(paths.manual_cache)
    classifier.known_senses = anki.load_senses_cache(paths.senses_cache) or {}
    anki.known_senses = classifier.known_senses
    local cached = anki.load_cache(paths.vocab_cache)
    if cached then classifier.known_words = cached; return end

    if opts.tsv_fallback_path and opts.tsv_fallback_path ~= "" then
        local tsv_words = anki.load_from_tsv(opts.tsv_fallback_path)
        if tsv_words then classifier.known_words = tsv_words; anki.save_cache(paths.vocab_cache, tsv_words) end
    end
end

local function update_sub_overlay(raw_sub)
    if not opts.color_enabled or not raw_sub or raw_sub == "" then
        overlay:remove()
        if not opts.color_enabled then mp.set_property_bool("sub-visibility", true) end
        return
    end
    local clean_text = cleaner.clean_cue_text(raw_sub)
    if clean_text == "" then overlay:remove(); return end

    local cur_time = mp.get_property_number("time-pos") or 0
    last_cue = {
        text = clean_text,
        start = mp.get_property_number("sub-start") or math.max(0, cur_time - 1.5),
        finish = mp.get_property_number("sub-end") or (cur_time + 1.5),
        time = cur_time
    }
    mp.set_property_bool("sub-visibility", false)
    local exprs = analyzer.find_expressions_in_sentence(clean_text, classifier.known_words, classifier.manual_known)
    overlay.data = classifier.format_ass_line(clean_text, opts.font_size, exprs)
    overlay:update()
end

local function enqueue_mining(cue, candidate)
    local job, err = miner.create_job(cue, candidate)
    if not job then mp.osd_message("[AnkiMinerator] " .. tostring(err), 2.5); return end
    jobs.enqueue(job, function(j, pending)
        miner.run_job(j, pending, opts, paths, function()
            if last_cue then update_sub_overlay(last_cue.text) end
        end)
    end)
end

local function open_mining_selector(direct)
    if not last_cue or not last_cue.text then mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa", 2); return end
    local cue_snap = { text = last_cue.text, start = last_cue.start, finish = last_cue.finish }
    local exprs = analyzer.find_expressions_in_sentence(cue_snap.text, classifier.known_words, classifier.manual_known)
    local candidates = selector.extract_candidates(cue_snap.text, classifier.known_words, exprs)

    if direct or (#candidates == 2 and candidates[1].type ~= "sentence") then
        enqueue_mining(cue_snap, candidates[1]); return
    end

    mp.set_property_bool("pause", true)
    selector.open_menu(candidates, function(sel)
        mp.set_property_bool("pause", false); enqueue_mining(cue_snap, sel)
    end, function() mp.set_property_bool("pause", false) end)
end

local function reload_vocabulary(silent)
    proc.spawn(function()
        if not silent then mp.osd_message("[AnkiMinerator] Sincronizando com AnkiConnect...", 1.5) end
        local words = anki.fetch_deck_vocabulary(opts.deck_name, opts.front_field, opts.back_field)
        if words then
            classifier.known_words = words; classifier.known_senses = anki.known_senses
            anki.save_cache(paths.vocab_cache, words); anki.save_senses_cache(paths.senses_cache, anki.known_senses)
            migration.clear_full_sync_flag(paths.sync_meta); needs_full_sync = false
            local count = 0; for _ in pairs(words) do count = count + 1 end
            mp.osd_message(string.format("[AnkiMinerator] Vocabulario atualizado: %d palavras!", count), 3)
        else
            init_vocabulary()
            if not silent then mp.osd_message("[AnkiMinerator] Anki offline. Vocabulario local recarregado", 3) end
        end
        if last_cue then update_sub_overlay(last_cue.text) end
    end)
end

local function try_daily_sync()
    proc.spawn(function()
        if needs_full_sync and anki.check_status() then
            mp.osd_message("[AnkiMinerator] Reconstruindo vocabulario limpo do Anki...", 2.5)
            local words = anki.fetch_deck_vocabulary(opts.deck_name, opts.front_field, opts.back_field)
            if words then
                classifier.known_words = words; classifier.known_senses = anki.known_senses
                anki.save_cache(paths.vocab_cache, words); anki.save_senses_cache(paths.senses_cache, anki.known_senses)
                migration.clear_full_sync_flag(paths.sync_meta); needs_full_sync = false
                if last_cue then update_sub_overlay(last_cue.text) end
            end
            return
        end
        if not opts.auto_sync_daily then return end
        local count = anki.sync_daily(opts.deck_name, opts.auto_sync_days_back, paths.sync_meta,
            classifier.known_words, paths.vocab_cache, opts.front_field, paths.senses_cache, opts.back_field)
        if count and count > 0 then
            classifier.known_senses = anki.known_senses
            mp.osd_message(string.format("[AnkiMinerator] Sync diario: +%d novos termos!", count), 3.5)
            if last_cue then update_sub_overlay(last_cue.text) end
        end
    end)
end

local function trigger_expression_analysis()
    local vp = mp.get_property("path")
    if not vp then mp.osd_message("[AnkiMinerator] Nenhum video aberto", 3); return end
    proc.spawn(function()
        mp.osd_message("[AnkiMinerator] Localizando legenda do video...", 2)
        local ok, err = analyzer.analyze_video_subtitles(vp, nil, opts.gemini_api_key, opts.gemini_model,
            function(c, t, f) mp.osd_message(string.format("[AnkiMinerator] Analisando: %d/%d (%d)...", c, t, f or 0), 15) end,
            function(tot, errs)
                local m = (tot > 0) and string.format("[AnkiMinerator] Analise concluida! %d expressoes.", tot)
                    or string.format("[AnkiMinerator] Analise finalizada. 0 expressoes (Erros: %d)", errs or 0)
                mp.osd_message(m, 5)
                if last_cue then update_sub_overlay(last_cue.text) end
            end)
        if not ok then mp.osd_message("[AnkiMinerator] Falha: " .. tostring(err), 6) end
    end)
end

init_vocabulary(); try_daily_sync()
mp.register_event("file-loaded", function()
    local vp = mp.get_property("path"); if vp then analyzer.load_cached_expressions(vp) end
    try_daily_sync()
end)
mp.observe_property("sub-text", "string", function(_, val) update_sub_overlay(val) end)

config.bind_keys(opts, {
    key_mine = function() try_daily_sync(); open_mining_selector(false) end,
    key_mine_direct = function() try_daily_sync(); open_mining_selector(true) end,
    key_analyze = trigger_expression_analysis,
    key_toggle_color = function()
        opts.color_enabled = not opts.color_enabled
        mp.osd_message("[AnkiMinerator] Legenda Colorida: " .. (opts.color_enabled and "Ativada" or "Desativada"), 2)
        update_sub_overlay(mp.get_property("sub-text"))
    end,
    key_reload_vocab = function() reload_vocabulary(false) end,
    key_mark_known = function()
        if not last_cue or not last_cue.text then mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa", 2); return end
        selector.open_known_menu(last_cue.text, classifier, analyzer, paths.manual_cache, function() update_sub_overlay(last_cue.text) end)
    end,
    key_postpone = function()
        if last_cue then classifier.mark_sentence_as_postponed(last_cue.text); update_sub_overlay(last_cue.text) end
    end
})
msg.info("AnkiMinerator carregado")
