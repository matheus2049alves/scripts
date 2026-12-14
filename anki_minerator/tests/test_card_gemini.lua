-- tests/test_card_gemini.lua
-- Testes de montagem de cards e parsing/fallback estruturado do Gemini

local utils = require("mp.utils")
local card = require("minerator_card")
local gemini = require("minerator_gemini")
local proc = require("minerator_proc")

return function(T)
    T.test("card: build_minerator_fields populates structured fields and highlights target", function()
        local job = {
            cue = { text = "He looked it up <quickly>." },
            target = "look up", canonical = "look up", kind = "phrasal_verb",
            title = "Movie & Co", time_pos = "00:12"
        }
        local ai = {
            ipa = "/lʊk ʌp/", meaning = "search for information",
            synonyms = { "research", "check" }, context_meaning = "searched info",
            nuance = "neutral", culture = "common", sense = "search info",
            other_expressions = {}
        }
        local fields = card.build_minerator_fields(job, ai)
        T.eq(fields.Target, "look up")
        T.eq(fields.TargetInContext, "looked it up")
        T.contains(fields.Sentence, '<span class="target">looked it up</span>')
        T.contains(fields.Sentence, "&lt;quickly&gt;")
        T.eq(fields.Synonyms, "research, check")
        T.eq(fields.Sense, "search info")
        T.eq(fields.Source, "Movie &amp; Co")
    end)

    T.test("gemini: parse_structured_response handles fenced JSON and normalizes fields", function()
        local raw = "```json\n" .. utils.format_json({
            ipa = "/tɪptəʊd/", meaning = "walked quietly",
            synonyms = { "crept", "prowled" }, context_meaning = "tiptoed out",
            nuance = "narrative", culture = "common", sense = "walk quietly",
            other_expressions = {}
        }) .. "\n```"
        local parsed, err = gemini.parse_structured_response(raw)
        T.eq(err, nil)
        T.eq(parsed.ipa, "/tɪptəʊd/")
        T.eq(parsed.synonyms[2], "prowled")
        T.eq(parsed.sense, "walk quietly")
    end)

    T.test("gemini: 401 aborts immediately without trying fallback models", function()
        local tried = {}
        proc.set_runner(function(args)
            local cfg = io.open(args[3], "r"):read("*all")
            local mod = cfg:match("models/([^:]+):generateContent")
            table.insert(tried, mod)
            return { status = 0, stdout = '{"error":{"code":401,"message":"bad key"}}\n401' }
        end)
        local res, err = gemini.generate_card_structured("tiptoe", "She tiptoed.", "KEY123", {
            gemini_model = "m1", gemini_fallback_models = "m2,m3"
        })
        proc.set_runner(nil)
        T.eq(res, nil)
        T.contains(err, "bad key")
        T.eq(#tried, 1)
    end)

    T.test("gemini: 429 triggers fallback to next model and 400 thinking retries without it", function()
        local calls = 0
        proc.set_runner(function()
            calls = calls + 1
            if calls == 1 then
                return { status = 0, stdout = '{"error":{"code":429,"message":"quota"}}\n429' }
            elseif calls == 2 then
                return { status = 0, stdout = '{"error":{"code":400,"message":"thinkingConfig unsupported"}}\n400' }
            end
            local ok_body = utils.format_json({
                candidates = { { content = { parts = { { text = '{"ipa":"/a/","meaning":"ok","sense":"ok"}' } } } } }
            })
            return { status = 0, stdout = ok_body .. "\n200" }
        end)
        local res, err, used = gemini.generate_card_structured("tiptoe", "She tiptoed.", "KEY123", {
            gemini_model = "m1", gemini_fallback_models = "m2", gemini_thinking_level = "minimal"
        })
        proc.set_runner(nil)
        T.eq(err, nil)
        T.eq(used, "m2")
        T.eq(res.meaning, "ok")
        T.eq(calls, 3)
    end)

    T.test("gemini: curl timeout (exit 28, empty stderr) advances to fallback model with clear error", function()
        local tried = {}
        proc.set_runner(function(args)
            local cfg = io.open(args[3], "r"):read("*all")
            local mod = cfg:match("models/([^:]+):generateContent")
            table.insert(tried, mod)
            if #tried == 1 then
                return { status = 28, stdout = "", stderr = "" }
            end
            local ok_body = utils.format_json({
                candidates = { { content = { parts = { { text = '{"ipa":"/d/","meaning":"deter","sense":"prevent action"}' } } } } }
            })
            return { status = 0, stdout = ok_body .. "\n200" }
        end)
        local res, err, used = gemini.generate_card_structured("deterrent", "It's an ethical deterrent.", "KEY123", {
            gemini_model = "gemini-3.5-flash", gemini_fallback_models = "gemini-flash-latest"
        })
        proc.set_runner(nil)
        T.eq(err, nil)
        T.eq(used, "gemini-flash-latest")
        T.eq(res.meaning, "deter")
        T.eq(#tried, 2)
    end)

    T.test("gemini: offline curl (exit 6) aborts without empty error message", function()
        local tried = 0
        proc.set_runner(function()
            tried = tried + 1
            return { status = 6, stdout = "", stderr = "" }
        end)
        local res, err = gemini.generate_card_structured("deterrent", "It's an ethical deterrent.", "KEY123", {
            gemini_model = "m1", gemini_fallback_models = "m2"
        })
        proc.set_runner(nil)
        T.eq(res, nil)
        T.eq(tried, 1)
        T.contains(err, "exit 6")
    end)
end
