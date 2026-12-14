-- minerator_overlay.lua
-- Gerenciamento do overlay ASS (sub-pos, sub-scale, PGS, frescor de cue e tecla v)

local mp = require("mp")
local cleaner = require("minerator_cleaner")
local classifier = require("minerator_classifier")
local history = require("minerator_history")

local M = {}

M.overlay = mp.create_osd_overlay("ass-events")
M.overlay.res_x = 1280
M.overlay.res_y = 720
M.user_hidden = false
M.suppress_vis_count = 0
M.last_cue = nil

function M.compute_pos_and_scale(sub_pos, sub_scale, base_font_size)
    local pos = tonumber(sub_pos) or 100
    if pos < 0 then pos = 0 elseif pos > 100 then pos = 100 end
    local scale = tonumber(sub_scale) or 1.0
    if scale <= 0 then scale = 1.0 end
    local y = math.floor(48 + (pos / 100) * 648)
    local fs = math.max(10, math.floor((base_font_size or 28) * scale + 0.5))
    return 640, y, fs
end

local function set_native_sub_vis(visible)
    local cur = mp.get_property_bool("sub-visibility")
    if cur == visible then return end
    M.suppress_vis_count = M.suppress_vis_count + 1
    mp.set_property_bool("sub-visibility", visible)
end

local function is_bitmap_sub_selected()
    local tracks = mp.get_property_native("track-list") or {}
    for _, tr in ipairs(tracks) do
        if tr.type == "sub" and tr.selected then
            local c = tostring(tr.codec or ""):lower()
            return c:find("pgs", 1, true) ~= nil or c:find("dvd_subtitle", 1, true) ~= nil
                or c:find("dvb_subtitle", 1, true) ~= nil or c:find("xsub", 1, true) ~= nil
        end
    end
    return false
end

function M.on_sub_visibility_change(visible)
    if M.suppress_vis_count > 0 then
        M.suppress_vis_count = M.suppress_vis_count - 1
        return
    end
    M.user_hidden = (visible == false)
    if M.user_hidden then
        M.overlay:remove()
    elseif M.last_cue and M.last_cue.ended_at == nil then
        M.render_cue(M.last_cue, M._last_opts, M._last_analyzer)
    end
end

function M.render_cue(cue, opts, analyzer)
    if not cue or not cue.text or cue.text == "" or is_bitmap_sub_selected() then
        M.overlay:remove()
        if not M.user_hidden then set_native_sub_vis(true) end
        return
    end
    M._last_opts, M._last_analyzer = opts, analyzer

    if not opts.color_enabled or M.user_hidden then
        M.overlay:remove()
        if not opts.color_enabled and not M.user_hidden then set_native_sub_vis(true) end
        return
    end

    set_native_sub_vis(false)
    local exprs = analyzer.find_expressions_in_sentence(
        cue.text, classifier.known_words, classifier.manual_known, cue.start, opts.strict_cue_matching
    )
    local x, y, fs = M.compute_pos_and_scale(
        mp.get_property_number("sub-pos"), mp.get_property_number("sub-scale"), opts.font_size
    )
    local ass = classifier.format_ass_line(cue.text, fs, exprs)
    M.overlay.data = ass:gsub("^{\\an2\\fs%d+", string.format("{\\an2\\pos(%d,%d)\\fs%d", x, y, fs))
    M.overlay:update()
end

function M.update(raw_sub, opts, analyzer)
    local cur_time = mp.get_property_number("time-pos") or 0
    if not raw_sub or raw_sub == "" then
        M.overlay:remove()
        if M.last_cue and M.last_cue.ended_at == nil then M.last_cue.ended_at = cur_time end
        if (not opts.color_enabled or is_bitmap_sub_selected()) and not M.user_hidden then
            set_native_sub_vis(true)
        end
        return
    end

    local clean_text = cleaner.clean_cue_text(raw_sub)
    if clean_text == "" then M.overlay:remove(); return end

    M.last_cue = {
        text = clean_text,
        start = mp.get_property_number("sub-start") or math.max(0, cur_time - 1.5),
        finish = mp.get_property_number("sub-end") or (cur_time + 1.5),
        sub_delay = mp.get_property_number("sub-delay") or 0,
        time = cur_time,
        ended_at = nil
    }
    history.push_cue(M.last_cue)
    M.render_cue(M.last_cue, opts, analyzer)
end

function M.get_fresh_cue(max_stale_s)
    if not M.last_cue or not M.last_cue.text then return nil end
    if M.last_cue.ended_at == nil then return M.last_cue end
    local cur = mp.get_property_number("time-pos") or 0
    if math.abs(cur - M.last_cue.ended_at) <= (max_stale_s or 8.0) then
        return M.last_cue
    end
    return nil
end

function M.refresh(opts, analyzer)
    if M.last_cue and M.last_cue.ended_at == nil then M.render_cue(M.last_cue, opts, analyzer) end
end

function M.on_shutdown()
    if not M.user_hidden then set_native_sub_vis(true) end
end

return M
