-- main.lua
-- AnkiMinerator para mpv (Windows)
-- Mineracao de vocabulario com legenda colorida, seletor de termos e IA Gemini

local mp = require("mp")
local utils = require("mp.utils")
local options = require("mp.options")

local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
package.path = script_dir .. "/?.lua;" .. package.path

local cleaner = require("minerator_cleaner")
local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local media = require("minerator_media")
local gemini = require("minerator_gemini")
local selector = require("minerator_selector")
local analyzer = require("minerator_analyzer")
local matcher = require("minerator_matcher")
local migration = require("minerator_migration")

local opts = {
    anki_url = "http://127.0.0.1:8765", deck_name = "CIMV", model_name = "Basic",
    front_field = "Front", back_field = "Back",
    tsv_fallback_path = "C:\\Dev\\anki-minerator\\CIMV.txt", cache_path = "",
    auto_sync_daily = true, auto_sync_days_back = 7, color_enabled = true,
    font_size = 28, audio_padding_start = 0.15, audio_padding_end = 0.20,
    ffmpeg_path = "", gemini_api_key = "", gemini_model = "gemini-3.5-flash-lite"
}
options.read_options(opts, "anki_minerator")

local function load_local_conf(conf_path)
    local f = io.open(conf_path, "r")
    if not f then return end
    for line in f:lines() do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k and v and not line:match("^#") then
            if v == "yes" or v == "true" then opts[k] = true
            elseif v == "no" or v == "false" then opts[k] = false
            else opts[k] = tonumber(v) or v end
        end
    end
    f:close()
end
load_local_conf(utils.join_path(script_dir, "anki_minerator.conf"))

anki.anki_url = opts.anki_url
media.ffmpeg_path, analyzer.ffmpeg_path = opts.ffmpeg_path, opts.ffmpeg_path
media.audio_padding_start, media.audio_padding_end = opts.audio_padding_start, opts.audio_padding_end

local default_cache = utils.join_path(script_dir, "vocab_cache.json")
local cache_file = (opts.cache_path ~= "") and opts.cache_path or default_cache
local manual_cache_file = utils.join_path(script_dir, "manual_known_cache.json")
local sync_meta_file = utils.join_path(script_dir, "sync_meta.json")
local senses_cache_file = utils.join_path(script_dir, "senses_cache.json")

local overlay = mp.create_osd_overlay("ass-events")
local last_cue = nil
local needs_full_sync = migration.run_if_needed(script_dir, cache_file, senses_cache_file, sync_meta_file)

local function init_vocabulary()
    classifier.load_manual_cache(manual_cache_file)
    classifier.known_senses = anki.load_senses_cache(senses_cache_file) or {}
    anki.known_senses = classifier.known_senses
    local cached_words = anki.load_cache(cache_file)
    if cached_words then classifier.known_words = cached_words; return end

    if opts.tsv_fallback_path and opts.tsv_fallback_path ~= "" then
        local tsv_words = anki.load_from_tsv(opts.tsv_fallback_path)
        if tsv_words then classifier.known_words = tsv_words; anki.save_cache(cache_file, tsv_words) end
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

local function update_vocab_after_mine(target_term, canonical_term, sense, kind, back_html)
    if kind == "sentence" then return end
    local norm = cleaner.normalize_item(target_term)
    if norm ~= "" then classifier.known_words[norm] = true end
    if canonical_term and canonical_term ~= target_term then
        local cnorm = cleaner.normalize_item(canonical_term)
        if cnorm ~= "" then classifier.known_words[cnorm] = true end
    end
    anki.save_cache(cache_file, classifier.known_words)

    local s_txt = sense or matcher.extract_meaning_from_back(back_html)
    if s_txt and s_txt ~= "" then
        local k = cleaner.normalize_item(canonical_term or target_term)
        if anki.add_sense(classifier.known_senses, k, s_txt) then
            anki.save_senses_cache(senses_cache_file, classifier.known_senses)
        end
    end
end

-- Minera o termo escolhido para o Anki
local function mine_target(target_term, canonical_term, sense, kind)
    if not last_cue or not last_cue.text or last_cue.text == "" then
        mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa para minerar", 2.5); return
    end
    local video_path = mp.get_property("path")
    if not video_path then mp.osd_message("[AnkiMinerator] Nenhum video aberto", 2.5); return end

    mp.osd_message("[AnkiMinerator] 1/3: Capturando audio e screenshot...", 1.5)
    local temp_snap, snap_filename = media.get_temp_filepath("jpg")
    media.take_screenshot(temp_snap)
    local temp_audio, audio_filename = media.get_temp_filepath("mp3")
    local audio_ok, audio_err = media.extract_audio(video_path, last_cue.start, last_cue.finish, temp_audio)
    if not audio_ok then
        os.remove(temp_snap); mp.osd_message("[AnkiMinerator] Erro ao extrair audio: " .. tostring(audio_err), 4); return
    end

    local title = mp.get_property("media-title") or "Video"
    local time_pos = mp.get_property_osd("time-pos") or "00:00"
    local label_osd = (kind == "sentence") and "Frase inteira" or target_term
    mp.osd_message(string.format("[AnkiMinerator] 2/3: Consultando Gemini IA para '%s'...", label_osd), 10)

    local api_key = gemini.resolve_api_key(opts.gemini_api_key)
    local ai_text, ai_err = gemini.generate_card_back(target_term, last_cue.text, api_key, opts.gemini_model, kind)
    local back_html = ai_text and gemini.format_back_html(ai_text, title, time_pos)
        or gemini.get_blank_template(label_osd, last_cue.text, title, time_pos)

    anki.store_media(audio_filename, temp_audio)
    anki.store_media(snap_filename, temp_snap)
    local hl_sentence = (kind == "sentence") and last_cue.text or selector.highlight_term(last_cue.text, target_term)
    local front_html = string.format('<div style="font-size: 22px; line-height: 1.4; margin-bottom: 8px;">%s</div><br>[sound:%s]<br><img src="%s">', hl_sentence, audio_filename, snap_filename)
    local note_id, anki_err = anki.add_card(opts.deck_name, opts.model_name, { [opts.front_field] = front_html, [opts.back_field] = back_html }, { "anki-minerator", "mpv-mining" })
    os.remove(temp_audio); os.remove(temp_snap)

    if not note_id then mp.osd_message("[AnkiMinerator] Erro Anki: " .. tostring(anki_err), 5); return end
    update_vocab_after_mine(target_term, canonical_term, sense, kind, back_html)

    if ai_text then
        mp.osd_message(string.format("[AnkiMinerator] Card #%s criado com Gemini [%s]!", tostring(note_id), label_osd), 3.5)
    else
        mp.osd_message(string.format("[AnkiMinerator] Card #%s criado, MAS IA FALHOU:\n%s", tostring(note_id), tostring(ai_err)), 7)
    end
    update_sub_overlay(last_cue.text)
end

local function open_mining_selector(direct)
    if not last_cue or not last_cue.text then mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa para minerar", 2); return end
    local exprs = analyzer.find_expressions_in_sentence(last_cue.text, classifier.known_words, classifier.manual_known)
    local candidates = selector.extract_candidates(last_cue.text, classifier.known_words, exprs)

    if direct or (#candidates == 2 and candidates[1].type ~= "sentence") then
        local first = candidates[1]
        mine_target(first.text, first.canonical, first.sense, first.type); return
    end

    mp.set_property_bool("pause", true)
    selector.open_menu(candidates, function(sel)
        mp.set_property_bool("pause", false); mine_target(sel.text, sel.canonical, sel.sense, sel.type)
    end, function() mp.set_property_bool("pause", false) end)
end

local function open_known_selector()
    if not last_cue or not last_cue.text then mp.osd_message("[AnkiMinerator] Nenhuma legenda ativa", 2); return end
    selector.open_known_menu(last_cue.text, classifier, analyzer, manual_cache_file, function() update_sub_overlay(last_cue.text) end)
end

local function trigger_expression_analysis()
    local video_path = mp.get_property("path")
    if not video_path then mp.osd_message("[AnkiMinerator] Nenhum video aberto", 3); return end
    mp.osd_message("[AnkiMinerator] Localizando legenda do video...", 2)
    local ok, err = analyzer.analyze_video_subtitles(video_path, nil, opts.gemini_api_key, opts.gemini_model,
        function(cur, tot, fnd) mp.osd_message(string.format("[AnkiMinerator] Analisando expressoes: %d/%d (%d)...", cur, tot, fnd or 0), 15) end,
        function(tot, errs)
            local msg = (tot > 0) and string.format("[AnkiMinerator] Analise concluida! %d expressoes.", tot)
                or string.format("[AnkiMinerator] Analise finalizada. 0 expressoes (Erros: %d)", errs or 0)
            mp.osd_message(msg, 5)
            if last_cue then update_sub_overlay(last_cue.text) end
        end)
    if not ok then mp.osd_message(string.format("[AnkiMinerator] Falha: %s", tostring(err)), 6) end
end

local function reload_vocabulary(silent)
    if not silent then mp.osd_message("[AnkiMinerator] Sincronizando com AnkiConnect...", 1.5) end
    local words = anki.fetch_deck_vocabulary(opts.deck_name, opts.front_field, opts.back_field)
    if words then
        classifier.known_words = words; classifier.known_senses = anki.known_senses
        anki.save_cache(cache_file, words); anki.save_senses_cache(senses_cache_file, anki.known_senses)
        migration.clear_full_sync_flag(sync_meta_file); needs_full_sync = false
        local count = 0; for _ in pairs(words) do count = count + 1 end
        mp.osd_message(string.format("[AnkiMinerator] Vocabulario atualizado: %d palavras!", count), 3)
    else
        init_vocabulary()
        if not silent then mp.osd_message("[AnkiMinerator] Anki offline. Vocabulario local recarregado", 3) end
    end
    if last_cue then update_sub_overlay(last_cue.text) end
end

local function try_daily_sync()
    if needs_full_sync and anki.check_status() then
        mp.osd_message("[AnkiMinerator] Reconstruindo vocabulario limpo do Anki...", 2.5)
        reload_vocabulary(true); return
    end
    if not opts.auto_sync_daily then return end
    local count = anki.sync_daily(opts.deck_name, opts.auto_sync_days_back, sync_meta_file, classifier.known_words, cache_file, opts.front_field, senses_cache_file, opts.back_field)
    if count and count > 0 then
        classifier.known_senses = anki.known_senses
        mp.osd_message(string.format("[AnkiMinerator] Sync diario: +%d novos termos!", count), 3.5)
        if last_cue then update_sub_overlay(last_cue.text) end
    end
end

init_vocabulary(); try_daily_sync()
mp.register_event("file-loaded", function()
    local vp = mp.get_property("path"); if vp then analyzer.load_cached_expressions(vp) end
    try_daily_sync()
end)
mp.observe_property("sub-text", "string", function(_, val) update_sub_overlay(val) end)

mp.add_key_binding("m", "minerator-open-menu", function() try_daily_sync(); open_mining_selector(false) end)
mp.add_key_binding("Ctrl+m", "minerator-mine-direct", function() try_daily_sync(); open_mining_selector(true) end)
mp.add_key_binding("Alt+a", "minerator-analyze-subtitles", trigger_expression_analysis)
mp.add_key_binding("c", "minerator-toggle-color", function()
    opts.color_enabled = not opts.color_enabled
    mp.osd_message("[AnkiMinerator] Legenda Colorida: " .. (opts.color_enabled and "Ativada" or "Desativada"), 2)
    update_sub_overlay(mp.get_property("sub-text"))
end)
mp.add_key_binding("Ctrl+Shift+r", "minerator-reload-vocab", function() reload_vocabulary(false) end)
mp.add_key_binding("Ctrl+Shift+k", "minerator-mark-known", open_known_selector)
mp.add_key_binding("Ctrl+Shift+p", "minerator-mark-postponed", function()
    if last_cue then classifier.mark_sentence_as_postponed(last_cue.text); update_sub_overlay(last_cue.text) end
end)
