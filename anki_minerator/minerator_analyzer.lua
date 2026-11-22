-- minerator_analyzer.lua
-- Analisador previo por cue (SRT/VTT/ASS) com concorrencia 2, cancelamento e cache em cache/

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")
local gemini = require("minerator_gemini")
local matcher = require("minerator_matcher")
local media = require("minerator_media")
local proc = require("minerator_proc")
local http = require("minerator_http")
local fs = require("minerator_fs")
local subparser = require("minerator_subparser")

local M = {}

M.active_expressions = {}
M.active_cues = {}
M.known_multiwords = {}
M.is_analyzing = false
M.cancel_requested = false
M.ffmpeg_path = ""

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
    if M.is_analyzing then
        M.cancel_requested = true
        return true
    end
    return false
end

local function get_selected_sub_track()
    local tracks = mp.get_property_native("track-list") or {}
    local internal_idx = 0
    for _, tr in ipairs(tracks) do
        if tr.type == "sub" then
            if tr.selected then
                tr._internal_idx = internal_idx
                return tr
            end
            if not tr.external then internal_idx = internal_idx + 1 end
        end
    end
    return nil
end

function M.get_cache_filepath(video_path, track)
    if not video_path or video_path == "" then return nil end
    local script_dir = mp.get_script_directory() or "c:/mpv/portable_config/scripts/anki_minerator"
    local expr_dir = utils.join_path(fs.get_cache_dir(script_dir), "expressions")
    fs.ensure_dir(expr_dir)
    local tr = track or get_selected_sub_track() or {}
    local key = string.format("%s|%s|%s", video_path, tostring(tr.id or 0), tostring(tr.lang or ""))
    return utils.join_path(expr_dir, fs.fnv1a_hash(key) .. ".json")
end

function M.load_cached_expressions(video_path)
    local data = fs.read_json(M.get_cache_filepath(video_path))
    if data then
        M.active_expressions = data
        return data
    end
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

function M.extract_embedded_sub(video_path, track)
    local ffmpeg_bin = M.find_ffmpeg()
    if not ffmpeg_bin then return nil, "ffmpeg_missing" end

    local is_ass = track and (track.codec == "ass" or track.codec == "ssa")
    local ext = is_ass and "ass" or "srt"
    local codec = is_ass and "ass" or "srt"
    local map_spec = (track and track["ff-index"] ~= nil)
        and ("0:" .. tostring(track["ff-index"]))
        or ("0:s:" .. tostring((track and track._internal_idx) or 0))

    local temp_sub = fs.temp_filepath("minerator_sub", ext)
    local res = proc.await_subprocess({
        ffmpeg_bin, "-y", "-i", video_path, "-map", map_spec, "-c:s", codec, temp_sub
    }, 30)

    if not res or res.status ~= 0 then
        return nil, "Falha na extracao da trilha com FFmpeg: " .. tostring(res and (res.stderr or res.error_string))
    end
    local content = fs.read_text(temp_sub)
    if content and #content > 20 then return temp_sub, nil, true end
    os.remove(temp_sub)
    return nil, "A trilha extraida esta vazia (pode ser legenda de imagem PGS/VobSub)"
end

function M.find_subtitle_source(video_path)
    local sel = get_selected_sub_track()
    if sel then
        if sel["external-filename"] and fs.read_text(sel["external-filename"]) then
            return sel["external-filename"], nil, false, sel
        end
        if not sel.external then
            local ex, err, is_tmp = M.extract_embedded_sub(video_path, sel)
            return ex, err, is_tmp, sel
        end
    end

    if video_path then
        local base = video_path:gsub("%.[^.]+$", "")
        for _, ext in ipairs({ ".srt", ".en.srt", ".eng.srt", ".ass", ".en.ass", ".vtt" }) do
            local cand = base .. ext
            if fs.read_text(cand) then return cand, nil, false, sel end
        end
    end
    return nil, "not_found", false, sel
end

local function build_batch_prompt(cues_chunk)
    local formatted = {}
    for i, c in ipairs(cues_chunk) do
        table.insert(formatted, string.format("[%d] %s", i, c.text))
    end
    return string.format([[You are an expert English linguist specialized in SLA.
Analyze transcript lines and identify Phrasal Verbs, Idioms, and Collocations.
Lines:
%s
OUTPUT: Return ONLY a valid JSON array of objects (no markdown).
Format: [{"canonical": "base form (e.g. 'look up')", "matchedText": "exact verbatim inflected text (e.g. 'looked up')", "sense": "concise meaning in 2-4 English words (e.g. 'search for info')", "type": "phrasal_verb|idiom|collocation", "line": 1}]. No single words.
CRITICAL: matchedText MUST be the exact verbatim string from the line, preserving past tense (-ed), gerund (-ing), or separated pronouns.]], table.concat(formatted, "\n"))
end

local function analyze_chunk(cues_chunk, api_key, model_name)
    local json_body = utils.format_json({
        contents = { { parts = { { text = build_batch_prompt(cues_chunk) } } } },
        generationConfig = { temperature = 0.1, responseMimeType = "application/json" }
    })
    local models = { model_name or "gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-flash-latest" }
    local last_err = nil

    for _, mod in ipairs(models) do
        local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent", mod)
        local resp = http.post_json(url, json_body, { headers = { ["x-goog-api-key"] = api_key }, timeout = 20 })
        if resp.status == 200 and resp.body ~= "" then
            local data = utils.parse_json(resp.body)
            local text = data and data.candidates and #data.candidates > 0
                and data.candidates[1].content and data.candidates[1].content.parts
                and data.candidates[1].content.parts[1].text
            if text then
                gemini.save_debug_log("analyzer", json_body, resp.body, nil, api_key)
                local clean_json = text:gsub("^```[a-z]*\r?\n", ""):gsub("\r?\n```$", "")
                local items = utils.parse_json(clean_json) or {}
                for _, item in ipairs(items) do
                    local cue = cues_chunk[tonumber(item.line) or 0]
                    if cue then item.cue_start = cue.start; item.cue_finish = cue.finish end
                end
                return items, nil
            end
        else
            last_err = resp.err or ("HTTP " .. tostring(resp.status))
            if resp.status == 400 or resp.status == 401 or resp.status == 403 then break end
        end
    end
    return nil, last_err or "Falha no lote"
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

local function process_chunks_concurrent(chunks, resolved_key, model_name, on_progress)
    local all_detected, error_count, next_idx, completed, active_workers = {}, 0, 1, 0, 0
    local co_parent = coroutine.running()

    local function run_worker()
        active_workers = active_workers + 1
        while not M.cancel_requested and next_idx <= #chunks do
            local idx = next_idx; next_idx = next_idx + 1
            if on_progress then on_progress(completed, #chunks, #all_detected) end
            local det = analyze_chunk(chunks[idx], resolved_key, model_name)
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

function M.analyze_video_subtitles(video_path, srt_path, api_key, model_name, on_progress, on_complete)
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
    local all_detected, error_count = process_chunks_concurrent(build_cue_chunks(cues, 40), resolved_key, model_name, on_progress)

    M.is_analyzing = false
    if not M.cancel_requested then
        M.active_expressions = all_detected
        M.save_cached_expressions(video_path, all_detected, sel_track)
    end
    if on_complete then on_complete(#all_detected, error_count, M.cancel_requested) end
    return true, nil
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
                local key = (expr.canonical or m):lower()
                if not seen[key] then
                    seen[key] = true
                    table.insert(found, { canonical = expr.canonical or m, matchedText = m, type = expr.type or "expression", sense = expr.sense, start_pos = s, end_pos = e })
                end
            end
        end
    end

    if #M.known_multiwords == 0 and (known_words or manual_known) then
        M.rebuild_multiwords(known_words, manual_known)
    end
    for _, term in ipairs(M.known_multiwords) do
        if not seen[term:lower()] then
            local s, e, m = matcher.find_expression_in_text(sentence, term)
            if s and e and m then
                seen[term:lower()] = true
                table.insert(found, { canonical = term, matchedText = m, type = "expression", start_pos = s, end_pos = e })
            end
        end
    end
    return found
end

return M
