-- tests/test_vocab_anki.lua
-- Testes de vocabulario v2, dedupe antes da IA e sync robusto com retry

local utils = require("mp.utils")
local vocab = require("minerator_vocab")
local anki = require("minerator_anki")
local proc = require("minerator_proc")
local fs = require("minerator_fs")

return function(T)
    T.test("vocab: migrates v1 to v2 and respects context_words_as_known", function()
        local v1 = fs.temp_filepath("v1", "json")
        local v2 = fs.temp_filepath("v2", "json")
        local s2 = fs.temp_filepath("s2", "json")
        fs.write_json(v1, { "tiptoe", "faint" })

        vocab.load(v2, v1, s2, nil)
        vocab.add_context_word("umbrella")
        T.truthy(vocab.build_known_set(true)["umbrella"])
        T.falsy(vocab.build_known_set(false)["umbrella"])
        T.truthy(vocab.build_known_set(false)["tiptoe"])

        vocab.save(v2, s2)
        vocab.reset()
        vocab.load(v2, nil, s2, nil)
        T.truthy(vocab.targets["tiptoe"])
        T.truthy(vocab.context["umbrella"])
        os.remove(v1); os.remove(v2); os.remove(s2)
    end)

    T.test("anki: check_duplicate blocks before AI via canAddNotesWithErrorDetail and allows new_sense", function()
        proc.set_runner(function()
            return { status = 0, stdout = '{"result":[{"canAdd":false,"error":"duplicate"}],"error":null}\n200' }
        end)
        local dup, msg = anki.check_duplicate("CIMV", "AnkiMinerator", "tiptoe", "word", true)
        proc.set_runner(nil)
        T.truthy(dup)
        T.contains(msg, "Ja existe card")

        local dup_sense = anki.check_duplicate("CIMV", "AnkiMinerator", "tiptoe", "new_sense", true)
        T.falsy(dup_sense)
    end)

    T.test("anki: fetch_deck_vocabulary retries failed batch and flags partial sync", function()
        local calls = 0
        proc.set_runner(function(args)
            calls = calls + 1
            local cfg = io.open(args[3], "r"):read("*all")
            local body_path = cfg:match('data%-binary = "@([^"]+)"')
            local req = fs.read_json(body_path)
            if req.action == "findNotes" then
                return { status = 0, stdout = '{"result":[1,2],"error":null}\n200' }
            end
            return { status = 1, stderr = "timeout" }
        end)
        local res, err = anki.fetch_deck_vocabulary("CIMV", "Front", "Back")
        proc.set_runner(nil)
        T.eq(err, nil)
        T.truthy(res.partial)
        T.eq(res.failed_batches, 1)
        T.eq(calls, 3) -- 1 findNotes + 1 notesInfo + 1 retry
    end)

    T.test("anki: request serializes empty params as JSON object {} not []", function()
        local sent_body = nil
        proc.set_runner(function(args)
            local cfg = io.open(args[3], "r"):read("*all")
            local body_path = cfg:match('data%-binary = "@([^"]+)"')
            sent_body = fs.read_text(body_path)
            return { status = 0, stdout = '{"result":6,"error":null}\n200' }
        end)
        local ver = anki.request("version")
        proc.set_runner(nil)
        T.eq(ver, 6)
        T.contains(sent_body, '"params":{}')
        T.not_contains(sent_body, '"params":[]')
    end)

    T.test("anki: extract_note_vocab reads dedicated AnkiMinerator fields", function()
        vocab.reset(); vocab.senses = {}
        anki.extract_note_vocab({
            fields = {
                Target = { value = "look up" },
                Sentence = { value = "She looked up the address." },
                Sense = { value = "search for information" }
            }
        }, "Front", "Back")
        T.truthy(vocab.targets["look up"])
        T.truthy(vocab.context["address"])
        T.eq(vocab.senses["look up"][1], "search for information")
    end)

    T.test("anki: check_duplicate catches Basic targets when online, ignores sentence kind, and merges split spans", function()
        vocab.reset(); vocab.senses = {}
        vocab.add_target("legacyword")
        proc.set_runner(function()
            return { status = 0, stdout = '{"result":[{"canAdd":true}],"error":null}\n200' }
        end)
        local dup = anki.check_duplicate("CIMV", "AnkiMinerator", "legacyword", "word", true)
        proc.set_runner(nil)
        T.truthy(dup)

        anki.extract_note_vocab({
            fields = {
                Target = { value = "This full sentence should not enter targets." },
                Sentence = { value = "This full sentence should not enter targets." },
                Kind = { value = "sentence" }
            }
        }, "Front", "Back")
        T.falsy(vocab.targets["this full sentence should not enter targets"])
        T.truthy(vocab.context["sentence"])

        anki.extract_note_vocab({
            fields = {
                Front = { value = "He <b>backed</b> me <b>up</b> there." },
                Back = { value = "<b>Meaning:</b> supported someone" }
            }
        }, "Front", "Back")
        T.truthy(vocab.targets["backed up"])
        T.falsy(vocab.targets["up"])
    end)

    T.test("anki: partial fetch_deck_vocabulary keeps previous vocab intact in memory", function()
        vocab.reset(); vocab.senses = {}
        vocab.add_target("existing")
        proc.set_runner(function(args)
            local cfg = io.open(args[3], "r"):read("*all")
            local bp = cfg:match('data%-binary = "@([^"]+)"')
            local req = bp and fs.read_json(bp)
            if req and req.action == "findNotes" then
                return { status = 0, stdout = '{"result":[1],"error":null}\n200' }
            end
            return { status = 28, stdout = "", stderr = "" }
        end)
        local res = anki.fetch_deck_vocabulary("CIMV", "Front", "Back")
        proc.set_runner(nil)
        T.truthy(res.partial)
        T.truthy(vocab.targets["existing"])
    end)
end
