-- tests/test_embeddings.lua
-- Testes de embeddings semanticos, similaridade de cosseno e fallback de polissemia

local utils = require("mp.utils")
local embeddings = require("minerator_embeddings")
local proc = require("minerator_proc")

return function(T)
    T.test("embeddings: normalize_vector and cosine_similarity behave accurately", function()
        local v1 = embeddings.normalize_vector({ 3, 4 })
        local v2 = embeddings.normalize_vector({ 4, -3 })
        T.truthy(math.abs(embeddings.cosine_similarity(v1, v1) - 1.0) < 0.0001)
        T.truthy(math.abs(embeddings.cosine_similarity(v1, v2) - 0.0) < 0.0001)
    end)

    T.test("embeddings: annotate_polysemy marks new sense when similarity < threshold", function()
        local cache = {}
        local exprs = {
            { canonical = "hold up", matchedText = "held up", sense = "rob a bank with a gun" },
            { canonical = "look up", matchedText = "looked up", sense = "search in a dictionary" }
        }
        local senses = {
            ["hold up"] = { "cope with difficulty" },
            ["look up"] = { "search for information" }
        }
        local known = { ["hold up"] = true, ["look up"] = true }

        proc.set_runner(function()
            local body = utils.format_json({
                embeddings = {
                    { values = { 0.0, 1.0, 0.0 } }, -- rob a bank
                    { values = { 1.0, 0.0, 0.0 } }, -- cope with difficulty
                    { values = { 0.0, 0.0, 1.0 } }, -- search in dictionary
                    { values = { 0.0, 0.0, 0.99 } } -- search for info
                }
            })
            return { status = 0, stdout = body .. "\n200" }
        end)

        local n = embeddings.annotate_polysemy(exprs, senses, known, "KEY", {
            cache = cache, sense_similarity_threshold = 0.78
        })
        proc.set_runner(nil)

        T.eq(n, 2)
        T.eq(exprs[1].is_new_sense, true)
        T.eq(exprs[2].is_new_sense, false)
    end)

    T.test("embeddings: leaves is_new_sense nil for heuristic fallback when offline", function()
        local exprs = { { canonical = "hold up", sense = "rob a bank" } }
        local n = embeddings.annotate_polysemy(exprs, { ["hold up"] = { "delay" } }, { ["hold up"] = true }, "", { cache = {} })
        T.eq(n, 0)
        T.eq(exprs[1].is_new_sense, nil)
    end)

    T.test("embeddings: LLM polysemy judge handles cross-lingual EN/PT senses", function()
        local exprs = {
            { canonical = "pick up", matchedText = "pick up", sense = "answer a call", cue_text = "Pick up the phone." },
            { canonical = "get off", matchedText = "got off", sense = "finish work for the day", cue_text = "I got off at five." }
        }
        local senses = {
            ["pick up"] = { "Adquirir ou levantar algo fisicamente." },
            ["get off"] = { "Terminar o expediente de trabalho." }
        }
        local known = { ["pick up"] = true, ["get off"] = true }
        proc.set_runner(function()
            local body = utils.format_json({
                candidates = { { content = { parts = { {
                    text = '{"decisions":[{"index":1,"is_new_sense":true},{"index":2,"is_new_sense":false}]}'
                } } } } }
            })
            return { status = 0, stdout = body .. "\n200" }
        end)
        local n = embeddings.annotate_polysemy(exprs, senses, known, "KEY", { cache = {} })
        proc.set_runner(nil)
        T.eq(n, 2)
        T.eq(exprs[1].is_new_sense, true)
        T.eq(exprs[2].is_new_sense, false)
    end)
end
