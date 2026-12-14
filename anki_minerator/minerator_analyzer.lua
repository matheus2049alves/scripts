-- minerator_analyzer.lua
-- Analisador previo por cue (SRT/VTT/ASS) com concorrencia 2, cancelamento e cache em cache/

local mp = require("mp")
local utils = require("mp.utils")
local gemini = require("minerator_gemini")
local matcher = require("minerator_matcher")
local media = require("minerator_media")
local proc = require("minerator_proc")
local fs = require("minerator_fs")
local subparser = require("minerator_subparser")
local embeddings = require("minerator_embeddings")
local vocab = require("minerator_vocab")
local prompts = require("minerator_prompts")
local cleaner = require("minerator_cleaner")

local M = {}

M.active_expressions = {}
M.active_cues = {}
M.known_multiwords = {}
M.is_analyzing = false
M.cancel_requested = false
M.ffmpeg_path = ""

local TRIVIAL_EXPRESSIONS = {
    ["tell me"] = true, ["talk to"] = true, ["excuse me"] = true, ["no problem"] = true,
    ["thank you"] = true, ["thanks a lot"] = true, ["good morning"] = true, ["good night"] = true,
    ["good to see you"] = true, ["nice to meet you"] = true, ["shut up"] = true, ["let's go"] = true,
    ["oh my god"] = true, ["what the fuck"] = true, ["have time"] = true, ["decide to"] = true,
    ["wear shoes"] = true, ["sing song"] = true, ["move you"] = true, ["answer question"] = true
}

function M.rebuild_multiwords(known_words, manual_known)
    local seen, list = {}, {}
    local function add_from(tbl)
        for term, _ in pairs(tbl or {}) do
            if term:find("%s") and not seen[term] then
                seen[term] = true
                table.insert(list, term)
            end
        end
    end
    add_from(manual_known)
    add_from(known_words)
    M.known_multiwords = list
end

function M.cancel()
    if M.is_analyzing then M.cancel_requested = true; return true end
    return false
end

M.find_subtitle_source = subparser.find_subtitle_source
M.extract_embedded_sub = subparser.extract_embedded_sub

function M.get_cache_filepath(video_path, track)
    if not video_path or video_path == "" then return nil end
    local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
    local expr_dir = utils.join_path(fs.get_cache_dir(script_dir), "expressions")
    fs.ensure_dir(expr_dir)
    local tr = track or subparser.get_selected_sub_track() or {}
    local key = string.format("%s|%s|%s", video_path, tostring(tr.id or 0), tostring(tr.lang or ""))
    return utils.join_path(expr_dir, fs.fnv1a_hash(key) .. ".json")
end

function M.load_cached_expressions(video_path)
    local data = fs.read_json(M.get_cache_filepath(video_path))
    if data then M.active_expressions = data; return data end
    M.active_expressions = {}
    return {}
end

function M.save_cached_expressions(video_path, expressions_list, track)
    local cache_file = M.get_cache_filepath(video_path, track)
    if not cache_file or not expressions_list then return false end
    return fs.write_json(cache_file, expressions_list)
end

function M.find_ffmpeg()
    if M.ffmpeg_path and M.ffmpeg_path ~= "" and media.ffmpeg_path == "" then
        media.ffmpeg_path = M.ffmpeg_path
    end
    return media.find_ffmpeg()
end

local function is_valid_detected_item(item, cue_text)
    if type(item) ~= "table" then return false end
    local can = tostring(item.canonical or ""):match("^%s*(.-)%s*$")
    local mat = tostring(item.matchedText or ""):match("^%s*(.-)%s*$")
    if can == "" or mat == "" then return false end
    local has_multi = can:find("[%s%-]") or mat:find("[%s%-]")
    if not has_multi then return false end
    if TRIVIAL_EXPRESSIONS[cleaner.normalize_item(can)] then return false end
    if cue_text and not matcher.find_expression_in_text(cue_text, item) then return false end
    return true
end

local function analyze_chunk(cues_chunk, api_key, model_name, opts)
    local prompt = prompts.build_batch_prompt(cues_chunk)
    local items, _, err = gemini.call_generate_json(prompt, prompts.BATCH_SCHEMA, api_key, {
        gemini_model = model_name or "gemini-3.5-flash-lite",
        gemini_fallback_models = opts and opts.gemini_fallback_models or "gemini-3.5-flash,gemini-flash-latest",
        gemini_thinking_level = opts and opts.gemini_thinking_level or "minimal",
        log_action = "analyzer",
        temperature = 0.1,
        timeout = 25
    })
    if not items or type(items) ~= "table" then return nil, err or "Falha no lote" end

    local valid = {}
    for _, item in ipairs(items) do
        local cue = cues_chunk[tonumber(item.line) or 0]
        if cue and is_valid_detected_item(item, cue.text) then
            item.cue_start = cue.start
            item.cue_finish = cue.finish
            item.cue_text = cue.text
            table.insert(valid, item)
        end
    end
    return valid, nil
end

local function build_cue_chunks(cues, chunk_size)
    local chunks = {}
    for i = 1, #cues, chunk_size do
        local ch = {}
        for j = i, math.min(i + chunk_size - 1, #cues) do table.insert(ch, cues[j]) end
        table.insert(chunks, ch)
    end
    return chunks
end

local function process_chunks_concurrent(chunks, resolved_key, model_name, on_progress, opts)
    local all_detected, error_count, next_idx, completed, active_workers = {}, 0, 1, 0, 0
    local co_parent = coroutine.running()

    local function run_worker()
        active_workers = active_workers + 1
        while not M.cancel_requested and next_idx <= #chunks do
            local idx = next_idx; next_idx = next_idx + 1
            if on_progress then on_progress(completed, #chunks, #all_detected) end
            local det = analyze_chunk(chunks[idx], resolved_key, model_name, opts)
            if det then
                for _, item in ipairs(det) do table.insert(all_detected, item) end
            else
                error_count = error_count + 1
            end
            completed = completed + 1
            if on_progress then on_progress(completed, #chunks, #all_detected) end
        end
        active_workers = active_workers - 1
        if active_workers == 0 and co_parent and coroutine.status(co_parent) == "suspended" then
            coroutine.resume(co_parent)
        end
    end

    for _ = 1, math.min(2, #chunks) do proc.spawn(run_worker) end
    if active_workers > 0 and co_parent then coroutine.yield() end
    return all_detected, error_count
end

local function ensure_cues_loaded(video_path)
    if (#M.active_cues == 0) and video_path then
        mp.osd_message("[AnkiMinerator] Lendo trilha de legenda...", 2)
        local src, _, is_tmp = M.find_subtitle_source(video_path)
        if src then
            local content = fs.read_text(src)
            if is_tmp then os.remove(src) end
            if content then M.active_cues = subparser.parse(content, src) end
        end
    end
end

function M.get_next_cue(video_path, cur_finish)
    ensure_cues_loaded(video_path)
    for _, c in ipairs(M.active_cues or {}) do
        if (c.start or 0) >= (cur_finish or 0) - 0.1 then return c end
    end
    return nil
end

function M.get_prev_cue(video_path, cur_start)
    ensure_cues_loaded(video_path)
    for i = #(M.active_cues or {}), 1, -1 do
        local c = M.active_cues[i]
        if (c.finish or 0) <= (cur_start or 0) + 0.15 and (c.start or 0) < (cur_start or 0) - 0.05 then
            return c
        end
    end
    return nil
end

function M.analyze_video_subtitles(video_path, srt_path, api_key, model_name, on_progress, on_complete, opts)
    if M.is_analyzing then return false, "Analise ja em andamento" end
    local resolved_key = gemini.resolve_api_key(api_key)
    if resolved_key == "" then return false, "Chave Gemini ausente" end

    local target_sub, err_type, is_tmp, sel_track = M.find_subtitle_source(video_path)
    if srt_path and srt_path ~= "" then target_sub, is_tmp = srt_path, false end
    if not target_sub then
        return false, (err_type == "ffmpeg_missing") and "Legenda embutida, mas FFmpeg nao encontrado!" or (err_type or "Legenda nao encontrada")
    end

    local content = fs.read_text(target_sub)
    if is_tmp then os.remove(target_sub) end
    local cues = subparser.parse(content, target_sub)
    if #cues == 0 then return false, "Nenhum cue legivel na legenda" end

    M.active_cues = cues
    M.is_analyzing, M.cancel_requested = true, false
    local all_detected, error_count = process_chunks_concurrent(build_cue_chunks(cues, 40), resolved_key, model_name, on_progress, opts)

    if not M.cancel_requested then
        table.sort(all_detected, function(a, b) return (a.cue_start or 0) < (b.cue_start or 0) end)
        embeddings.annotate_polysemy(all_detected, vocab.senses, vocab.targets, resolved_key, opts)
        M.active_expressions = all_detected
        M.save_cached_expressions(video_path, all_detected, sel_track)
    end
    M.is_analyzing = false
    if on_complete then on_complete(#all_detected, error_count, M.cancel_requested) end
    return true, nil
end

function M.mark_expression_mined(term, sense, video_path)
    local norm = cleaner.normalize_item(term or "")
    if norm == "" then return end
    local changed = false
    for _, expr in ipairs(M.active_expressions or {}) do
        local can = cleaner.normalize_item(expr.canonical or "")
        local mat = cleaner.normalize_item(expr.matchedText or "")
        if can == norm or mat == norm then
            if not sense or sense == "" or not expr.sense or matcher.is_same_sense(expr.sense, { sense }) then
                expr.is_new_sense = false
                changed = true
            end
        end
    end
    if changed and video_path and video_path ~= "" then
        M.save_cached_expressions(video_path, M.active_expressions)
    end
end

local function matches_cue_window(expr, cue_start, strict_cue)
    if not strict_cue or not expr.cue_start or not cue_start then return true end
    return math.abs(expr.cue_start - cue_start) <= 0.6
end

function M.find_expressions_in_sentence(sentence, known_words, manual_known, cue_start, strict_cue)
    local found, seen = {}, {}
    if not sentence or sentence == "" then return found end

    for _, expr in ipairs(M.active_expressions or {}) do
        if matches_cue_window(expr, cue_start, strict_cue) then
            local s, e, m = matcher.find_expression_in_text(sentence, expr)
            if s and e and m then
                local key = (expr.canonical or m):lower() .. "@" .. tostring(s)
                if not seen[key] then
                    seen[key] = true
                    table.insert(found, {
                        canonical = expr.canonical or m, matchedText = m,
                        type = expr.type or "expression", sense = expr.sense,
                        is_new_sense = expr.is_new_sense, start_pos = s, end_pos = e
                    })
                end
            end
        end
    end

    if #M.known_multiwords == 0 and (known_words or manual_known) then
        M.rebuild_multiwords(known_words, manual_known)
    end
    for _, term in ipairs(M.known_multiwords) do
        local s, e, m = matcher.find_expression_in_text(sentence, term)
        if s and e and m then
            local key = term:lower() .. "@" .. tostring(s)
            if not seen[key] then
                seen[key] = true
                table.insert(found, { canonical = term, matchedText = m, type = "expression", start_pos = s, end_pos = e })
            end
        end
    end
    return found
end

return M
