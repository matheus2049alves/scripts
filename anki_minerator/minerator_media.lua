-- minerator_media.lua
-- Modulo de captura de audio e imagem para mineracao (baseado na abordagem do mpvacious)

local utils = require("mp.utils")

local M = {}

M.ffmpeg_path = ""
M.audio_padding_start = 0.15 -- 150ms antes do inicio da fala
M.audio_padding_end = 0.20   -- 200ms apos o termino da fala
M.mpv_path = ""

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

-- Localiza executavel do FFmpeg (configurado -> pasta do mpv -> PATH)
function M.find_ffmpeg()
    if file_exists(M.ffmpeg_path) then return M.ffmpeg_path end
    local exe_cand = expand_mpv_path("~~exe_dir/ffmpeg.exe")
    if file_exists(exe_cand) then return exe_cand end
    if file_exists("C:\\mpv\\ffmpeg.exe") then return "C:\\mpv\\ffmpeg.exe" end

    local res = mp.command_native({
        name = "subprocess", playback_only = false, capture_stdout = true,
        args = { "ffmpeg.exe", "-version" }
    })
    return (res and res.status == 0) and "ffmpeg.exe" or nil
end

-- Localiza executavel do mpv para fallback sem carregar scripts do usuario
function M.find_mpv()
    if file_exists(M.mpv_path) then return M.mpv_path end
    local exe_cand = expand_mpv_path("~~exe_dir/mpv.exe")
    if file_exists(exe_cand) then return exe_cand end
    if file_exists("C:\\mpv\\mpv.exe") then return "C:\\mpv\\mpv.exe" end
    return "mpv.exe"
end

-- Detecta qual executavel usar para extracao de audio
function M.get_encoder()
    local ff = M.find_ffmpeg()
    if ff then return "ffmpeg", ff end
    return "mpv", M.find_mpv()
end

-- Gera um caminho temporario unico no Windows
function M.get_temp_filepath(extension)
    local temp_dir = os.getenv("TEMP") or "C:\\Windows\\Temp"
    local filename = string.format("minerator_%d_%d.%s", os.time(), math.random(1000, 9999), extension)
    return utils.join_path(temp_dir, filename), filename
end

-- Captura screenshot do instante atual do video (sem OSD/legendas)
function M.take_screenshot(output_path)
    if not output_path then output_path = M.get_temp_filepath("jpg") end
    local success = mp.commandv("screenshot-to-file", output_path, "video")
    return success ~= false, output_path
end

-- Monta argumentos para extracao de audio (isolado para facilitar testes)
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

-- Recorta o trecho de audio exato da legenda
function M.extract_audio(video_path, start_time, end_time, output_path)
    if not video_path or not start_time or not end_time then
        return false, "Parametros invalidos para extracao de audio"
    end

    local safe_start = math.max(0, start_time - M.audio_padding_start)
    local safe_end = end_time + M.audio_padding_end
    if (safe_end - safe_start) <= 0 then safe_end = safe_start + 2.0 end

    local encoder_type, encoder_bin = M.get_encoder()
    local cmd_args = M.build_audio_args(encoder_type, encoder_bin, video_path, safe_start, safe_end, output_path)

    local res = mp.command_native({
        name = "subprocess", playback_only = false,
        capture_stdout = true, capture_stderr = true, args = cmd_args
    })
    if res.status ~= 0 then
        return false, res.stderr or res.error_string or "Erro desconhecido ao gerar audio"
    end
    return true, output_path
end

return M
