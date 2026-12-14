-- tests/test_f4_media_overlay.lua
-- Testes de faixa de audio selecionada, resize, overlay sub-pos/v e separavel <= 2

local media = require("minerator_media")
local overlay = require("minerator_overlay")
local matcher = require("minerator_matcher")

return function(T)
    T.test("media: get_selected_audio_source picks selected track ff-index or external", function()
        local inp1, map1 = media.get_selected_audio_source("movie.mkv", {
            { type = "audio", selected = false, ["ff-index"] = 1 },
            { type = "audio", selected = true,  ["ff-index"] = 2 }
        })
        T.eq(inp1, "movie.mkv")
        T.eq(map1, "0:2")

        local inp2, map2 = media.get_selected_audio_source("movie.mkv", {
            { type = "audio", selected = true, ["external-filename"] = "dub.mka" }
        })
        T.eq(inp2, "dub.mka")
        T.eq(map2, "0:a:0")
    end)

    T.test("media: build_audio_args supports map, opus and loudnorm", function()
        local args = media.build_audio_args("ffmpeg", "ffmpeg.exe", "movie.mkv", 1.0, 3.0, "out.opus", {
            map = "0:2", audio_format = "opus", audio_normalize = true
        })
        local joined = table.concat(args, " ")
        T.contains(joined, "-map 0:2")
        T.contains(joined, "-c:a libopus")
        T.contains(joined, "loudnorm=")
    end)

    T.test("overlay: compute_pos_and_scale respects sub-pos and sub-scale", function()
        local x1, y1, fs1 = overlay.compute_pos_and_scale(100, 1.0, 28)
        local _, y2, fs2 = overlay.compute_pos_and_scale(50, 1.5, 28)
        T.eq(x1, 640)
        T.truthy(y1 > y2, "sub-pos 100 should be lower than 50")
        T.eq(fs1, 28)
        T.eq(fs2, 42)
    end)

    T.test("overlay: ignores internal sub-visibility suppressions and tracks user v toggle", function()
        overlay.user_hidden = false
        overlay.suppress_vis_count = 1
        overlay.on_sub_visibility_change(false)
        T.falsy(overlay.user_hidden, "internal hide should be ignored")

        overlay.on_sub_visibility_change(false)
        T.truthy(overlay.user_hidden, "user v toggle should hide overlay")

        overlay.on_sub_visibility_change(true)
        T.falsy(overlay.user_hidden, "user v toggle back should show overlay")
    end)

    T.test("matcher: separable phrasal verb allows up to 2 words, rejects 3", function()
        local s2 = matcher.find_expression_in_text("Turn the light off.", "turn off")
        T.truthy(s2)
        local s3 = matcher.find_expression_in_text("Turn the big bright light off.", "turn off")
        T.falsy(s3)
    end)

    T.test("media: extract_audio applies sub_delay and builds ffmpeg -t duration", function()
        local proc = require("minerator_proc")
        local captured = nil
        proc.set_runner(function(args) captured = args; return { status = 0, stdout = "" } end)
        media.ffmpeg_path = "ffmpeg.exe"
        media.audio_padding_start = 0.1
        media.audio_padding_end = 0.2
        local ok = media.extract_audio("v.mkv", 10.0, 12.0, "out.mp3", { sub_delay = 1.5 })
        proc.set_runner(nil)
        T.truthy(ok)
        local joined = table.concat(captured, " ")
        T.contains(joined, "-ss 11.400")
        T.contains(joined, "-t 2.300")
    end)
end
