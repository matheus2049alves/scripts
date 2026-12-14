-- minerator_subparser.lua
-- Parser unificado de legendas SRT, VTT e ASS agrupado por cue (com consolidacao)

local mp = require("mp")
local cleaner = require("minerator_cleaner")
local media = require("minerator_media")
local proc = require("minerator_proc")
local fs = require("minerator_fs")

local M = {}

function M.parse_time(ts)
    if not ts or ts == "" then return nil end
    local s = ts:match("^%s*(.-)%s*$"):gsub(",", ".")
    local h, m, sec = s:match("^(%d+):(%d+):([%d%.]+)$")
    if h then return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(sec) end
    m, sec = s:match("^(%d+):([%d%.]+)$")
    if m then return tonumber(m) * 60 + tonumber(sec) end
    return nil
end

local function is_ass_drawing(text)
    return text and text:match("\\p[1-9]") ~= nil
end

local function split_ass_fields(line, count)
    local fields, pos = {}, 1
    for _ = 1, count - 1 do
        local comma = line:find(",", pos, true)
        if not comma then break end
        table.insert(fields, line:sub(pos, comma - 1))
        pos = comma + 1
    end
    table.insert(fields, line:sub(pos))
    return fields
end

local function parse_ass_format(fmt_line)
    local cols, list, idx = {}, fmt_line:gsub("^Format:%s*", ""), 0
    for col in list:gmatch("[^,]+") do
        idx = idx + 1
        cols[col:match("^%s*(.-)%s*$"):lower()] = idx
    end
    return cols, idx
end

-- Consolida cues identicos adjacentes (typesetting) e falas simultaneas distintas
local function consolidate_cues(cues)
    table.sort(cues, function(a, b) return a.start < b.start end)
    local out = {}
    for _, c in ipairs(cues) do
        local prev = out[#out]
        if prev and prev.text == c.text and c.start <= prev.finish + 0.25 then
            prev.finish = math.max(prev.finish, c.finish)
        elseif prev and math.abs(c.start - prev.start) < 0.05 and math.abs(c.finish - prev.finish) < 0.15 then
            if not prev.text:find(c.text, 1, true) then
                prev.text = prev.text .. " " .. c.text
            end
        else
            table.insert(out, c)
        end
    end
    return out
end

function M.parse_ass(content)
    local cues, cols, col_count = {}, { start = 2, ["end"] = 3, text = 10 }, 10
    local in_events = false

    for raw_line in (content or ""):gmatch("[^\r\n]+") do
        local line = raw_line:gsub("^\239\187\191", "")
        if line:match("^%[Events%]") then
            in_events = true
        elseif line:match("^%[") and in_events then
            break
        elseif in_events and line:match("^Format:") then
            cols, col_count = parse_ass_format(line)
        elseif in_events and line:match("^Dialogue:") then
            local parts = split_ass_fields(line:gsub("^Dialogue:%s*", ""), col_count)
            local raw_text = parts[cols.text or col_count] or ""
            if not is_ass_drawing(raw_text) then
                local start_t = M.parse_time(parts[cols.start or 2])
                local end_t = M.parse_time(parts[cols["end"] or 3])
                local txt = cleaner.clean_cue_text(raw_text:gsub("\\[Nn]", "\n"):gsub("\\h", " "))
                if start_t and txt ~= "" and #txt > 1 then
                    table.insert(cues, { start = start_t, finish = end_t or (start_t + 2.0), text = txt })
                end
            end
        end
    end
    return consolidate_cues(cues)
end

local function flush_srt_block(cues, start_t, end_t, lines)
    if not start_t or #lines == 0 then return end
    local clean = cleaner.clean_cue_text(table.concat(lines, "\n"))
    if clean ~= "" and #clean > 1 then
        table.insert(cues, { start = start_t, finish = end_t or (start_t + 2.0), text = clean })
    end
end

function M.parse_srt_vtt(content)
    local cues, lines = {}, {}
    local cur_start, cur_end = nil, nil
    local normalized = (content or ""):gsub("^\239\187\191", ""):gsub("\r\n", "\n") .. "\n"

    for line in normalized:gmatch("([^\n]*)\n") do
        local trimmed = line:match("^%s*(.-)%s*$") or ""
        if trimmed == "" then
            flush_srt_block(cues, cur_start, cur_end, lines)
            cur_start, cur_end, lines = nil, nil, {}
        elseif not cur_start and trimmed:find("-->", 1, true) then
            local s_str, e_str = trimmed:match("^([%d:,%.]+)%s*%-%->%s*([%d:,%.]+)")
            cur_start, cur_end = M.parse_time(s_str), M.parse_time(e_str)
        elseif cur_start then
            table.insert(lines, trimmed)
        end
    end
    return consolidate_cues(cues)
end

function M.parse(content, ext_hint)
    if not content or content == "" then return {} end
    local ext = (ext_hint or ""):lower()
    if ext:match("%.ass$") or ext:match("%.ssa$") or content:find("%[Events%]") or content:find("\nDialogue:") then
        return M.parse_ass(content)
    end
    return M.parse_srt_vtt(content)
end

function M.get_selected_sub_track()
    local tracks = mp.get_property_native("track-list") or {}
    local internal_idx = 0
    for _, tr in ipairs(tracks) do
        if tr.type == "sub" then
            if tr.selected then tr._internal_idx = internal_idx; return tr end
            if not tr.external then internal_idx = internal_idx + 1 end
        end
    end
    return nil
end

function M.extract_embedded_sub(video_path, track)
    local ffmpeg_bin = media.find_ffmpeg()
    if not ffmpeg_bin then return nil, "ffmpeg_missing" end

    local is_ass = track and (track.codec == "ass" or track.codec == "ssa")
    local ext = is_ass and "ass" or "srt"
    local map_spec = (track and track["ff-index"] ~= nil)
        and ("0:" .. tostring(track["ff-index"]))
        or ("0:s:" .. tostring((track and track._internal_idx) or 0))

    local temp_sub = fs.temp_filepath("minerator_sub", ext)
    local res = proc.await_subprocess({
        ffmpeg_bin, "-y", "-i", video_path, "-map", map_spec, "-c:s", ext, temp_sub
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
    local sel = M.get_selected_sub_track()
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

return M
