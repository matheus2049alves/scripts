-- minerator_subparser.lua
-- Parser unificado de legendas SRT, VTT e ASS agrupado por cue (com timestamps)

local cleaner = require("minerator_cleaner")

local M = {}

-- Converte timestamp SRT (00:01:23,450), VTT (01:23.450) ou ASS (0:01:23.45) em segundos
function M.parse_time(ts)
    if not ts or ts == "" then return nil end
    local s = ts:match("^%s*(.-)%s*$"):gsub(",", ".")
    local h, m, sec = s:match("^(%d+):(%d+):([%d%.]+)$")
    if h then
        return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(sec)
    end
    m, sec = s:match("^(%d+):([%d%.]+)$")
    if m then
        return tonumber(m) * 60 + tonumber(sec)
    end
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
    local cols = {}
    local list = fmt_line:gsub("^Format:%s*", "")
    local idx = 0
    for col in list:gmatch("[^,]+") do
        idx = idx + 1
        local name = col:match("^%s*(.-)%s*$"):lower()
        cols[name] = idx
    end
    return cols, idx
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
            local body = line:gsub("^Dialogue:%s*", "")
            local parts = split_ass_fields(body, col_count)
            local raw_text = parts[cols.text or col_count] or ""
            if not is_ass_drawing(raw_text) then
                local start_t = M.parse_time(parts[cols.start or 2])
                local end_t = M.parse_time(parts[cols["end"] or 3])
                local txt = cleaner.clean_cue_text(raw_text:gsub("\\[Nn]", " "):gsub("\\h", " "))
                if start_t and txt ~= "" and #txt > 1 then
                    table.insert(cues, { start = start_t, finish = end_t or (start_t + 2.0), text = txt })
                end
            end
        end
    end
    table.sort(cues, function(a, b) return a.start < b.start end)
    return cues
end

local function flush_srt_block(cues, start_t, end_t, lines)
    if not start_t or #lines == 0 then return end
    local clean = cleaner.clean_cue_text(table.concat(lines, " "))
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
    table.sort(cues, function(a, b) return a.start < b.start end)
    return cues
end

function M.parse(content, ext_hint)
    if not content or content == "" then return {} end
    local ext = (ext_hint or ""):lower()
    if ext:match("%.ass$") or ext:match("%.ssa$") or content:find("%[Events%]") or content:find("\nDialogue:") then
        return M.parse_ass(content)
    end
    return M.parse_srt_vtt(content)
end

return M
