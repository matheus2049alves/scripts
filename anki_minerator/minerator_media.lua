-- minerator_media.lua
-- Modulo de captura de audio e imagem para mineracao (assincrono via coroutine)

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

function M.build_audio_args(encoder_type, encoder_bin, video_path, safe_start, safe_end, output_path)
    if encoder_type == "ffmpeg" then
        return {
            encoder_bin, "-y",
            "-ss", string.format("%.3f", safe_start),
            "-to", string.format("%.3f", safe_end),
            "-i", video_path,
            "-vn", "-ac", "2", "-c:a", "libmp3lame", "-q:a", "2",
            output_path
        }
    end
    return {
        encoder_bin, "--no-config", video_path,
        string.format("--start=%.3f", safe_start),
        string.format("--end=%.3f", safe_end),
        "--no-video", "--audio-channels=stereo",
        "--o=" .. output_path
    }
end

function M.extract_audio(video_path, start_time, end_time, output_path)
    if not video_path or not start_time or not end_time then
        return false, "Parametros invalidos para extracao de audio"
    end

    local safe_start = math.max(0, start_time - M.audio_padding_start)
    local safe_end = end_time + M.audio_padding_end
    if (safe_end - safe_start) <= 0 then safe_end = safe_start + 2.0 end

    local encoder_type, encoder_bin = M.get_encoder()
    local cmd_args = M.build_audio_args(encoder_type, encoder_bin, video_path, safe_start, safe_end, output_path)
    msg.debug("Extraindo audio com " .. tostring(encoder_type))

    local res = proc.await_subprocess(cmd_args, 20)
    if not res or res.status ~= 0 then
        local err_msg = (res and (res.stderr or res.error_string)) or "Erro desconhecido ao gerar audio"
        msg.warn("Falha ao extrair audio: " .. tostring(err_msg))
        return false, err_msg
    end
    return true, output_path
end

return M
