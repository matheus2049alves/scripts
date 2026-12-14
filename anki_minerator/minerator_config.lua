-- minerator_config.lua
-- Configuracao tipada, parser de anki_minerator.conf e registro de atalhos

local mp = require("mp")
local utils = require("mp.utils")
local options = require("mp.options")
local msg = require("mp.msg")

local M = {}

M.DEFAULTS = {
    anki_url = "http://127.0.0.1:8765",
    deck_name = "CIMV",
    model_name = "Basic",
    front_field = "Front",
    back_field = "Back",
    tsv_fallback_path = "C:\\Dev\\anki-minerator\\CIMV.txt",
    cache_path = "",
    auto_sync_daily = true,
    auto_sync_days_back = 7,
    color_enabled = true,
    font_size = 28,
    audio_padding_start = 0.15,
    audio_padding_end = 0.20,
    ffmpeg_path = "",
    gemini_api_key = "",
    gemini_model = "gemini-3.5-flash-lite",
    gemini_fallback_models = "gemini-3.5-flash,gemini-flash-latest",
    gemini_thinking_level = "minimal",
    note_format = "minerator",
    minerator_model_name = "AnkiMinerator",
    context_words_as_known = true,
    strict_cue_matching = true,
    audio_format = "mp3",
    audio_normalize = false,
    image_max_height = 480,
    image_quality = 80,
    lemmatize = true,
    gemini_embedding_model = "gemini-embedding-001",
    sense_similarity_threshold = 0.88,
    preview_before_add = true,
    -- Atalhos configuraveis
    key_mine = "m",
    key_mine_direct = "Ctrl+m",
    key_analyze = "Alt+a",
    key_toggle_color = "c",
    key_reload_vocab = "Ctrl+Shift+r",
    key_mark_known = "Ctrl+Shift+k",
    key_postpone = "Ctrl+Shift+p",
    key_undo = "Ctrl+z"
}

function M.copy_defaults()
    local copy = {}
    for k, v in pairs(M.DEFAULTS) do copy[k] = v end
    return copy
end

-- Remove comentario inline (# precedido de espaco, preservando cores hex sem espaco antes)
local function strip_inline_comment(val)
    local clean = val:gsub("%s+#.*$", "")
    return clean:match("^%s*(.-)%s*$") or ""
end

local function coerce_value(key, raw_val, default_val)
    local expected = type(default_val)
    if expected == "boolean" then
        local low = raw_val:lower()
        if low == "yes" or low == "true" or low == "1" then return true end
        if low == "no" or low == "false" or low == "0" then return false end
        msg.warn(string.format("Config '%s': booleano invalido '%s' (mantido padrao)", key, raw_val))
        return default_val
    elseif expected == "number" then
        local n = tonumber(raw_val)
        if n then return n end
        msg.warn(string.format("Config '%s': numero invalido '%s' (mantido padrao)", key, raw_val))
        return default_val
    end
    return raw_val
end

function M.parse_conf_text(text, target_opts)
    local opts = target_opts or M.copy_defaults()
    if not text or text == "" then return opts end
    for line in text:gmatch("[^\r\n]+") do
        local trimmed = line:match("^%s*(.-)%s*$") or ""
        if trimmed ~= "" and not trimmed:match("^#") then
            local k, v = trimmed:match("^([%w_]+)%s*=%s*(.-)$")
            if k and v then
                local clean_v = strip_inline_comment(v)
                if M.DEFAULTS[k] ~= nil then
                    opts[k] = coerce_value(k, clean_v, M.DEFAULTS[k])
                else
                    msg.warn("Config desconhecida ignorada: " .. tostring(k))
                end
            end
        end
    end
    return opts
end

function M.load(script_dir)
    local opts = M.copy_defaults()
    local conf_path = utils.join_path(script_dir, "anki_minerator.conf")
    local f = io.open(conf_path, "r")
    if f then
        local content = f:read("*all")
        f:close()
        M.parse_conf_text(content, opts)
    end
    options.read_options(opts, "anki_minerator")
    return opts
end

local BIND_MAP = {
    { opt = "key_mine",         name = "minerator-open-menu" },
    { opt = "key_mine_direct",  name = "minerator-mine-direct" },
    { opt = "key_analyze",      name = "minerator-analyze-subtitles" },
    { opt = "key_toggle_color", name = "minerator-toggle-color" },
    { opt = "key_reload_vocab", name = "minerator-reload-vocab" },
    { opt = "key_mark_known",   name = "minerator-mark-known" },
    { opt = "key_postpone",     name = "minerator-mark-postponed" },
    { opt = "key_undo",         name = "minerator-undo-last" }
}

function M.bind_keys(opts, handlers)
    for _, item in ipairs(BIND_MAP) do
        local key = opts[item.opt]
        local fn = handlers[item.opt]
        if fn and key and key ~= "" and key:lower() ~= "none" then
            mp.add_key_binding(key, item.name, fn)
        end
    end
end

return M
