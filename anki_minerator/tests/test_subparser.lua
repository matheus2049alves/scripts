-- tests/test_subparser.lua
-- Testes de parsing SRT/VTT/ASS por cue e strict cue matching no analyzer

local subparser = require("minerator_subparser")
local analyzer = require("minerator_analyzer")
local classifier = require("minerator_classifier")
local selector = require("minerator_selector")
local proc = require("minerator_proc")
local fs = require("minerator_fs")
local utils = require("mp.utils")

return function(T)
    T.test("subparser: parses SRT multiline cues with timestamps", function()
        local srt = [[
1
00:00:01,500 --> 00:00:04,000
<i>JOHN:</i> She looked
it up fast.

2
00:00:05,000 --> 00:00:07,250
[DOOR SLAMS]
Second cue!
]]
        local cues = subparser.parse(srt, ".srt")
        T.eq(#cues, 2)
        T.eq(cues[1].start, 1.5)
        T.eq(cues[1].finish, 4.0)
        T.eq(cues[1].text, "She looked it up fast.")
        T.eq(cues[2].text, "Second cue!")
    end)

    T.test("subparser: parses VTT ignoring header", function()
        local vtt = "WEBVTT\n\n00:10.500 --> 00:12.000\nHold on there.\n"
        local cues = subparser.parse(vtt, ".vtt")
        T.eq(#cues, 1)
        T.eq(cues[1].start, 10.5)
        T.eq(cues[1].text, "Hold on there.")
    end)

    T.test("subparser: parses ASS Events, joins \\N and skips drawing lines", function()
        local ass = [[
[Script Info]
Title: Test

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:02.50,0:00:05.00,Default,,0,0,0,,{\i1}Line one\NLine two{\i0}
Dialogue: 0,0:00:06.00,0:00:07.00,Signs,,0,0,0,,{\p1}m 0 0 l 100 0 100 100
]]
        local cues = subparser.parse(ass, ".ass")
        T.eq(#cues, 1)
        T.eq(cues[1].start, 2.5)
        T.eq(cues[1].text, "Line one Line two")
    end)

    T.test("analyzer: strict_cue_matching restricts expression to matching cue window", function()
        analyzer.active_expressions = {
            { canonical = "look up", matchedText = "looked up", type = "phrasal_verb", cue_start = 10.0 }
        }
        analyzer.known_multiwords = {}
        local hit = analyzer.find_expressions_in_sentence("He looked up the number.", {}, {}, 10.2, true)
        T.eq(#hit, 1)
        local miss = analyzer.find_expressions_in_sentence("He looked up at the sky.", {}, {}, 55.0, true)
        T.eq(#miss, 0)
        local lax = analyzer.find_expressions_in_sentence("He looked up at the sky.", {}, {}, 55.0, false)
        T.eq(#lax, 1)
        analyzer.active_expressions = {}
    end)

    T.test("analyzer: analyze_video_subtitles binds cue_start and caches under cache/expressions", function()
        local srt_p = fs.temp_filepath("sub_f4", "srt")
        fs.write_atomic(srt_p, "1\n00:00:12,000 --> 00:00:14,500\nShe called it off.\n")
        proc.set_runner(function()
            local resp = utils.format_json({
                candidates = { { content = { parts = { { text = '[{"canonical":"call off","matchedText":"called it off","sense":"cancel","type":"phrasal_verb","line":1}]' } } } } }
            })
            return { status = 0, stdout = resp .. "\n200" }
        end)
        local done_tot = nil
        local vid_fake = fs.temp_filepath("fake_vid", "mkv")
        local ok, err = analyzer.analyze_video_subtitles(vid_fake, srt_p, "KEY123", "m1", nil, function(tot) done_tot = tot end)
        proc.set_runner(nil)
        os.remove(srt_p)
        local cpath = analyzer.get_cache_filepath(vid_fake)
        if cpath then os.remove(cpath) end

        T.truthy(ok, tostring(err))
        T.eq(done_tot, 1)
        T.eq(analyzer.active_expressions[1].cue_start, 12.0)
        T.contains(cpath:gsub("\\", "/"), "cache/expressions/")
        analyzer.active_expressions = {}
    end)

    T.test("polysemy e2e: is_new_sense flows from analyzer to violet ASS and selector candidate", function()
        classifier.known_words = { ["pick"] = true, ["up"] = true, ["pick up"] = true, ["phone"] = true }
        classifier.manual_known = {}
        classifier.postponed = {}
        classifier.known_senses = { ["pick up"] = { "lift from surface" } }
        analyzer.known_multiwords = {}
        analyzer.active_expressions = {
            { canonical = "pick up", matchedText = "Pick up", type = "phrasal_verb", sense = "answer phone", is_new_sense = true, cue_start = 20.0 }
        }
        local exprs = analyzer.find_expressions_in_sentence("Pick up the phone.", classifier.known_words, {}, 20.1, true)
        T.eq(#exprs, 1)
        T.eq(exprs[1].is_new_sense, true)

        local ass = classifier.format_ass_line("Pick up the phone.", 28, exprs)
        T.contains(ass, "&HFF88B3&")

        local cands = selector.extract_candidates("Pick up the phone.", classifier.known_words, exprs)
        T.eq(cands[1].canonical, "pick up")
        T.eq(cands[1].type, "new_sense")
        analyzer.active_expressions = {}
    end)

    T.test("analyzer: filters single-word and trivial A1 expressions from AI output", function()
        local srt_p = fs.temp_filepath("sub_flt", "srt")
        fs.write_atomic(srt_p, "1\n00:00:02,000 --> 00:00:04,000\nTell me to extract and calm down.\n")
        proc.set_runner(function()
            local resp = utils.format_json({
                candidates = { { content = { parts = { {
                    text = '[{"canonical":"extract","matchedText":"extract","sense":"remove","type":"collocation","line":1},{"canonical":"tell me","matchedText":"Tell me","sense":"inform","type":"collocation","line":1},{"canonical":"calm down","matchedText":"calm down","sense":"relax","type":"phrasal_verb","line":1}]'
                } } } } }
            })
            return { status = 0, stdout = resp .. "\n200" }
        end)
        local vid_fake = fs.temp_filepath("fake_vid_flt", "mkv")
        local ok = analyzer.analyze_video_subtitles(vid_fake, srt_p, "KEY123", "m1")
        proc.set_runner(nil)
        os.remove(srt_p)
        local cpath = analyzer.get_cache_filepath(vid_fake)
        if cpath then os.remove(cpath) end
        T.truthy(ok)
        T.eq(#analyzer.active_expressions, 1)
        T.eq(analyzer.active_expressions[1].canonical, "calm down")
        analyzer.active_expressions = {}
    end)

    T.test("subparser: deduplicates adjacent identical ASS typesetting cues and cleans 2nd line speaker", function()
        local ass = [[
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.00,0:00:01.50,Sign,,0,0,0,,Warning Sign
Dialogue: 0,0:00:01.50,0:00:02.00,Sign,,0,0,0,,Warning Sign
Dialogue: 0,0:00:03.00,0:00:05.00,Default,,0,0,0,,JOHN: Hi!\NMARY: Hold on!
]]
        local cues = subparser.parse(ass, ".ass")
        T.eq(#cues, 2)
        T.eq(cues[1].text, "Warning Sign")
        T.eq(cues[1].finish, 2.0)
        T.eq(cues[2].text, "Hi! Hold on!")
    end)
end
