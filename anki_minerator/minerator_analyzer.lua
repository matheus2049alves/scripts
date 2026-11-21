-- minerator_analyzer.lua
-- Analisador previo de expressoes e phrasal verbs na legenda com IA Gemini (assincrono)

local mp = require("mp")
local utils = require("mp.utils")
local msg = require("mp.msg")
local gemini = require("minerator_gemini")
local cleaner = require("minerator_cleaner")
local matcher = require("minerator_matcher")
local media = require("minerator_media")
local proc = require("minerator_proc")
local http = require("minerator_http")
local fs = require("minerator_fs")

local M = {}

M.active_expressions = {}
M.is_analyzing = false
M.ffmpeg_path = ""

function M.get_cache_filepath(video_path)
    if not video_path then return nil end
    return (video_path:gsub("%.[^.]+$", "")) .. "_expressions.json"
end

function M.load_cached_expressions(video_path)
    local data = fs.read_json(M.get_cache_filepath(video_path))
    if data then M.active_expressions = data; return data end
    return {}
end

function M.save_cached_expressions(video_path, expressions_list)
    local cache_file = M.get_cache_filepath(video_path)
    if not cache_file or not expressions_list then return false end
    return fs.write_json(cache_file, expressions_list)
end

function M.find_ffmpeg()
    if M.ffmpeg_path and M.ffmpeg_path ~= "" and media.ffmpeg_path == "" then
        media.ffmpeg_path = M.ffmpeg_path
    end
    return media.find_ffmpeg()
end

function M.get_selected_sub_index()
    local tracks = mp.get_property_native("track-list") or {}
    local sub_counter = 0
    for _, track in ipairs(tracks) do
        if track.type == "sub" then
            if track.selected then return sub_counter end
            sub_counter = sub_counter + 1
        end
    end
    return 0
end

function M.extract_embedded_sub(video_path)
    local ffmpeg_bin = M.find_ffmpeg()
    if not ffmpeg_bin then return nil, "ffmpeg_missing" end

    local temp_srt = fs.temp_filepath("minerator_extracted", "srt")
    local res = proc.await_subprocess({
        ffmpeg_bin, "-y", "-i", video_path,
        "-map", "0:s:" .. tostring(M.get_selected_sub_index()),
        "-c:s", "srt", temp_srt
    }, 30)

    if not res or res.status ~= 0 then
        return nil, "Falha na extracao da trilha com FFmpeg: " .. tostring(res and (res.stderr or res.error_string))
    end
    local content = fs.read_text(temp_srt)
    if content and #content > 20 then return temp_srt, nil end
    return nil, "A trilha extraida esta vazia (pode ser legenda de imagem PGS/VobSub)"
end

function M.find_subtitle_source(video_path)
    local tracks = mp.get_property_native("track-list") or {}
    for _, track in ipairs(tracks) do
        if track.type == "sub" and track["external-filename"] then
            local f = io.open(track["external-filename"], "r")
            if f then f:close(); return track["external-filename"] end
        end
    end
    if video_path then
        local base = video_path:gsub("%.[^.]+$", "")
        for _, ext in ipairs({ ".srt", ".en.srt", ".eng.srt", ".default.srt", ".pt.srt", ".vtt" }) do
            local cand = base .. ext
            local f = io.open(cand, "r")
            if f then f:close(); return cand end
        end
    end
    for _, track in ipairs(tracks) do
        if track.type == "sub" and not track["external-filename"] then
            return M.extract_embedded_sub(video_path)
        end
    end
    return nil, "not_found"
end

function M.read_subtitles_from_file(srt_path)
    local f = io.open(srt_path, "r")
    if not f then return {} end
    local cues = {}
    for line in f:lines() do
        if not line:match("^%d+$") and not line:match("%-%->") and not line:match("^WEBVTT") and line:match("%S") then
            local clean = cleaner.clean_cue_text(line)
            if clean ~= "" and #clean > 3 and not cues[clean] then
                cues[clean] = true
                table.insert(cues, clean)
            end
        end
    end
    f:close()
    return cues
end

local function build_batch_prompt(lines_chunk)
    local formatted = {}
    for i, line in ipairs(lines_chunk) do table.insert(formatted, string.format("[%d] %s", i, line)) end
    return string.format([[You are an expert English linguist specialized in SLA.
Analyze transcript lines and identify Phrasal Verbs, Idioms, and Collocations.
Lines:
%s
OUTPUT: Return ONLY a valid JSON array of objects (no markdown).
Format: [{"canonical": "base form (e.g. 'look up')", "matchedText": "exact verbatim inflected text (e.g. 'looked up')", "sense": "concise meaning in 2-4 English words (e.g. 'search for info')", "type": "phrasal_verb|idiom|collocation", "line": 1}]. No single words.
CRITICAL: matchedText MUST be the exact verbatim string from the line, preserving past tense (-ed), gerund (-ing), or separated pronouns.]], table.concat(formatted, "\n"))
end

local function analyze_chunk(lines_chunk, api_key, model_name)
    local json_body = utils.format_json({
        contents = { { parts = { { text = build_batch_prompt(lines_chunk) } } } },
        generationConfig = { temperature = 0.1, responseMimeType = "application/json" }
    })
    local models = { model_name or "gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-flash-latest" }
    local last_err = nil

    for _, mod in ipairs(models) do
        local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent", mod)
        local resp = http.post_json(url, json_body, { headers = { ["x-goog-api-key"] = api_key }, timeout = 20 })
        if resp.status ~= 0 and resp.body ~= "" then
            local data = utils.parse_json(resp.body)
            local text = data and data.candidates and #data.candidates > 0
                and data.candidates[1].content and data.candidates[1].content.parts
                and data.candidates[1].content.parts[1].text
            if text then
                gemini.save_debug_log("analyzer", json_body, resp.body, nil, api_key)
                local clean_json = text:gsub("^```[a-z]*\r?\n", ""):gsub("\r?\n```$", "")
                return utils.parse_json(clean_json) or {}, nil
            end
            last_err = (data and data.error)
                and string.format("Gemini %s: %s", tostring(data.error.code), tostring(data.error.message))
                or "Resposta inesperada"
            gemini.save_debug_log("analyzer", json_body, resp.body, last_err, api_key)
        else
            last_err = resp.err or "Sem resposta de rede"
        end
    end
    return nil, last_err or "Falha em todos os modelos"
end

function M.analyze_video_subtitles(video_path, srt_path, api_key, model_name, on_progress, on_complete)
    if M.is_analyzing then return false, "Analise ja em andamento" end
    local resolved_key = gemini.resolve_api_key(api_key)
    if resolved_key == "" then return false, "Chave Gemini ausente" end

    local target_srt, err_type = (srt_path and srt_path ~= "") and srt_path or M.find_subtitle_source(video_path)
    if not target_srt then
        if err_type == "ffmpeg_missing" then return false, "Legenda embutida, mas FFmpeg nao encontrado!" end
        return false, err_type or "Nenhum arquivo de legenda encontrado"
    end

    local cues = M.read_subtitles_from_file(target_srt)
    if #cues == 0 then return false, "Nenhuma linha legivel na legenda: " .. tostring(target_srt) end

    M.is_analyzing = true
    local chunk_size = 50
    local total_chunks = math.ceil(#cues / chunk_size)
    local all_detected, error_count = {}, 0

    for chunk_idx = 1, total_chunks do
        local chunk = {}
        for i = (chunk_idx - 1) * chunk_size + 1, math.min(chunk_idx * chunk_size, #cues) do
            table.insert(chunk, cues[i])
        end
        if on_progress then on_progress(chunk_idx, total_chunks, #all_detected) end
        local detected, cerr = analyze_chunk(chunk, resolved_key, model_name)
        if detected then
            for _, item in ipairs(detected) do table.insert(all_detected, item) end
        else
            error_count = error_count + 1
            msg.warn(string.format("Chunk %d/%d falhou: %s", chunk_idx, total_chunks, tostring(cerr)))
        end
    end

    M.active_expressions = all_detected
    M.save_cached_expressions(video_path, all_detected)
    M.is_analyzing = false
    if on_complete then on_complete(#all_detected, error_count) end
    return true, nil
end

function M.find_expressions_in_sentence(sentence, known_words, manual_known)
    local found = {}
    if not sentence or sentence == "" then return found end
    local seen = {}

    if M.active_expressions and #M.active_expressions > 0 then
        for _, expr in ipairs(M.active_expressions) do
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

    local function scan_tbl(tbl)
        if not tbl then return end
        for term, _ in pairs(tbl) do
            if term:find("%s") and not seen[term:lower()] then
                local s, e, m = matcher.find_expression_in_text(sentence, term)
                if s and e and m then
                    seen[term:lower()] = true
                    table.insert(found, { canonical = term, matchedText = m, type = "expression", start_pos = s, end_pos = e })
                end
            end
        end
    end
    scan_tbl(manual_known); scan_tbl(known_words)
    return found
end

return M
