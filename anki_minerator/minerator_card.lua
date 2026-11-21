-- minerator_card.lua
-- Montagem estruturada de cards (AnkiMinerator) e fallback legado (Basic)

local selector = require("minerator_selector")
local gemini = require("minerator_gemini")
local fs = require("minerator_fs")
local matcher = require("minerator_matcher")

local M = {}

local function highlight_for_notetype(sentence, target, kind)
    if kind == "sentence" then return fs.html_escape(sentence) end
    local esc_sentence = fs.html_escape(sentence)
    local s, e, matched = matcher.find_expression_in_text(sentence, target)
    if s and e and matched then
        return fs.html_escape(sentence:sub(1, s - 1))
            .. '<span class="target">' .. fs.html_escape(matched) .. '</span>'
            .. fs.html_escape(sentence:sub(e + 1))
    end
    return selector.highlight_term(esc_sentence, fs.html_escape(target))
        :gsub('<span style="[^"]+">', '<span class="target">')
end

local function extract_matched_fragment(sentence, target, kind)
    if kind == "sentence" then return sentence end
    local _, _, m = matcher.find_expression_in_text(sentence, target)
    return m or target
end

local function join_list(val)
    if type(val) == "table" then
        local clean = {}
        for _, item in ipairs(val) do
            local s = tostring(item or ""):match("^%s*(.-)%s*$")
            if s and s ~= "" then table.insert(clean, s) end
        end
        return table.concat(clean, ", ")
    end
    return tostring(val or "")
end

function M.build_minerator_fields(job, ai_data)
    local d = ai_data or {}
    local target = (job.kind == "sentence") and job.cue.text or (job.canonical or job.target)
    local in_ctx = extract_matched_fragment(job.cue.text, job.target, job.kind)
    local meaning = (d.meaning and d.meaning ~= "") and fs.html_escape(d.meaning) or "[Enter definition]"

    return {
        Target = fs.html_escape(target),
        Sentence = highlight_for_notetype(job.cue.text, job.target, job.kind),
        TargetInContext = fs.html_escape(in_ctx),
        Kind = fs.html_escape(job.kind or "word"),
        Audio = "",
        Image = "",
        IPA = fs.html_escape(d.ipa or ""),
        Meaning = meaning,
        Synonyms = fs.html_escape(join_list(d.synonyms)),
        ContextMeaning = fs.html_escape(d.context_meaning or ""),
        Nuance = fs.html_escape(d.nuance or ""),
        Culture = fs.html_escape(d.culture or ""),
        OtherExpressions = fs.html_escape(join_list(d.other_expressions)),
        Sense = fs.html_escape(d.sense or job.sense or ""),
        Source = fs.html_escape(job.title or "Local Video"),
        Timestamp = fs.html_escape(job.time_pos or "00:00")
    }
end

function M.build_basic_fields(job, ai_data, opts, audio_filename, snap_filename)
    local hl_sentence = (job.kind == "sentence")
        and fs.html_escape(job.cue.text)
        or selector.highlight_term(fs.html_escape(job.cue.text), job.target)
    local front_html = string.format(
        '<div style="font-size: 22px; line-height: 1.4; margin-bottom: 8px;">%s</div><br>[sound:%s]<br><img src="%s">',
        hl_sentence, audio_filename, snap_filename
    )
    local plain = ai_data and gemini.structured_to_plain_text(ai_data, job.label) or nil
    local back_html = plain and gemini.format_back_html(plain, job.title, job.time_pos)
        or gemini.get_blank_template(job.label, job.cue.text, job.title, job.time_pos)
    return {
        [opts.front_field] = front_html,
        [opts.back_field] = back_html
    }, back_html
end

return M
