-- minerator_media.lua
-- Captura de audio (faixa selecionada) e screenshot redimensionado (assincrono)

local mp = require("mp")
local msg = require("mp.msg")
local proc = require("minerator_proc")
local fs = require("minerator_fs")

local M = {}

M.ffmpeg_path = ""
M.audio_padding_start = 0.15
M.audio_padding_end = 0.20
M.mpv_path = ""
M._cached_ffmpeg = nil

local function file_exists(path)
    if not path or path == "" then return false end
    local f = io.open(path, "r")
    if f then f:close(); return true end
    return false
end

local function expand_mpv_path(expr)
    local ok, res = pcall(mp.command_native, { "expand-path", expr })
    if ok and type(res) == "string" and res ~= "" then return res end
    return nil
end

function M.find_ffmpeg()
    if file_exists(M.ffmpeg_path) then return M.ffmpeg_path end
    if M._cached_ffmpeg then return M._cached_ffmpeg end

    local exe_cand = expand_mpv_path("~~exe_dir/ffmpeg.exe")
    if file_exists(exe_cand) then M._cached_ffmpeg = exe_cand; return exe_cand end
    if file_exists("C:\\mpv\\ffmpeg.exe") then M._cached_ffmpeg = "C:\\mpv\\ffmpeg.exe"; return M._cached_ffmpeg end

    local res = proc.await_subprocess({ "ffmpeg.exe", "-version" }, 5)
    if res and res.status == 0 then
        M._cached_ffmpeg = "ffmpeg.exe"
        return M._cached_ffmpeg
    end
    return nil
end

function M.find_mpv()
    if file_exists(M.mpv_path) then return M.mpv_path end
    local exe_cand = expand_mpv_path("~~exe_dir/mpv.exe")
    if file_exists(exe_cand) then return exe_cand end
    if file_exists("C:\\mpv\\mpv.exe") then return "C:\\mpv\\mpv.exe" end
    return "mpv.exe"
end

function M.get_encoder()
    local ff = M.find_ffmpeg()
    if ff then return "ffmpeg", ff end
    return "mpv", M.find_mpv()
end

function M.get_temp_filepath(extension)
    return fs.temp_filepath("minerator", extension)
end

function M.take_screenshot(output_path)
    if not output_path then output_path = M.get_temp_filepath("jpg") end
    local success = mp.commandv("screenshot-to-file", output_path, "video")
    return success ~= false, output_path
end

function M.get_selected_audio_source(video_path, track_list)
    local tracks = track_list or mp.get_property_native("track-list") or {}
    for _, tr in ipairs(tracks) do
        if tr.type == "audio" and tr.selected then
            if tr["external-filename"] and tr["external-filename"] ~= "" then
                return tr["external-filename"], "0:a:0"
            end
            if tr["ff-index"] ~= nil then
                return video_path, "0:" .. tostring(tr["ff-index"])
            end
        end
    end
    return video_path, nil
end

function M.build_audio_args(encoder_type, encoder_bin, input_path, safe_start, safe_end, output_path, audio_opts)
    audio_opts = audio_opts or {}
    if encoder_type == "ffmpeg" then
        local dur = math.max(0.1, safe_end - safe_start)
        local args = {
            encoder_bin, "-y",
            "-ss", string.format("%.3f", safe_start),
            "-i", input_path,
            "-t", string.format("%.3f", dur)
        }
        if audio_opts.map then
            table.insert(args, "-map"); table.insert(args, audio_opts.map)
        end
        table.insert(args, "-vn"); table.insert(args, "-ac"); table.insert(args, "2")
        if audio_opts.audio_normalize then
            table.insert(args, "-af"); table.insert(args, "loudnorm=I=-16:TP=-1.5:LRA=11")
        end
        if audio_opts.audio_format == "opus" then
            table.insert(args, "-c:a"); table.insert(args, "libopus")
            table.insert(args, "-b:a"); table.insert(args, "96k")
        else
            table.insert(args, "-c:a"); table.insert(args, "libmp3lame")
            table.insert(args, "-q:a"); table.insert(args, "2")
        end
        table.insert(args, output_path)
        return args
    end
    return {
        encoder_bin, "--no-config", input_path,
        string.format("--start=%.3f", safe_start),
        string.format("--end=%.3f", safe_end),
        "--no-video", "--audio-channels=stereo",
        "--o=" .. output_path
    }
end

function M.extract_audio(video_path, start_time, end_time, output_path, audio_opts)
    if not video_path or not start_time or not end_time then
        return false, "Parametros invalidos para extracao de audio"
    end
    audio_opts = audio_opts or {}
    local delay = tonumber(audio_opts.sub_delay) or 0
    local safe_start = math.max(0, (start_time + delay) - M.audio_padding_start)
    local safe_end = math.max(safe_start + 0.1, (end_time + delay) + M.audio_padding_end)
    if (safe_end - safe_start) <= 0 then safe_end = safe_start + 2.0 end
    local input_path, map_spec = M.get_selected_audio_source(video_path)
    audio_opts.map = audio_opts.map or map_spec

    local encoder_type, encoder_bin = M.get_encoder()
    local cmd_args = M.build_audio_args(encoder_type, encoder_bin, input_path, safe_start, safe_end, output_path, audio_opts)
    msg.debug("Extraindo audio com " .. tostring(encoder_type) .. " map=" .. tostring(audio_opts.map))

    local res = proc.await_subprocess(cmd_args, 20)
    if not res or res.status ~= 0 then
        return false, (res and (res.stderr or res.error_string)) or "Erro desconhecido ao gerar audio"
    end
    return true, output_path
end

function M.resize_screenshot(src_path, max_height, quality)
    if not max_height or max_height <= 0 then return src_path end
    local ff = M.find_ffmpeg()
    if not ff then return src_path end

    local q = tonumber(quality) or 80
    local qscale = math.max(2, math.min(31, math.floor(31 - (q / 100) * 29)))
    local dst_path = M.get_temp_filepath("jpg")
    local res = proc.await_subprocess({
        ff, "-y", "-i", src_path,
        "-vf", string.format("scale=-2:min(ih\\,%d)", math.floor(max_height)),
        "-q:v", tostring(qscale), dst_path
    }, 10)
    if res and res.status == 0 then
        os.remove(src_path)
        return dst_path
    end
    os.remove(dst_path)
    return src_path
end

return M
