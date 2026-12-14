-- tests/test_classifier_cache.lua
-- Testes de cache manual, deduplicacao de sentidos, migracao e midia

local classifier = require("minerator_classifier")
local anki = require("minerator_anki")
local vocab = require("minerator_vocab")
local migration = require("minerator_migration")
local media = require("minerator_media")

return function(T)
    T.test("classifier: load_manual_cache preserves multi-word expressions", function()
        local p = (os.getenv("TEMP") or ".") .. "\\test_manual_cache.json"
        local f = assert(io.open(p, "w"))
        f:write('["looking forward", "find out"]')
        f:close()
        classifier.manual_known = {}
        T.truthy(classifier.load_manual_cache(p))
        os.remove(p)
        T.truthy(classifier.manual_known["looking forward"], "multiword should keep spaces")
        T.falsy(classifier.manual_known["lookingforward"], "must not squash spaces")
    end)

    T.test("vocab: add_sense deduplicates case-insensitively", function()
        vocab.senses = {}
        T.truthy(vocab.add_sense("Hold Up", "delay something"))
        T.falsy(vocab.add_sense("hold up", "Delay Something"))
        T.eq(#vocab.senses["hold up"], 1)
    end)

    T.test("anki: extract_note_vocab strips media refs and extracts span targets", function()
        vocab.reset(); vocab.senses = {}
        local front = 'I am <span style="color:red">tiptoe</span>ing [sound:ElevenLabs_2026-10_Jessica.mp3]<img src="aa3b5dc8.jpg">'
        local back = '<b>Meaning:</b> walk quietly<br><b>Synonyms:</b> creep'
        anki.extract_note_vocab({ fields = { Front = { value = front }, Back = { value = back } } }, "Front", "Back")
        T.falsy(vocab.context["jessica"])
        T.falsy(vocab.context["aa3b5dc8"])
        T.truthy(vocab.targets["tiptoe"])
        T.eq(vocab.senses["tiptoe"][1], "walk quietly")
    end)

    T.test("migration: sanitize_vocab_list and sanitize_senses_map clean legacy data", function()
        local v = migration.sanitize_vocab_list({ "faint", "aa3b5dc8", "29t15", "Faint", "x" })
        T.eq(#v, 1)
        T.eq(v[1], "faint")

        local sm = migration.sanitize_senses_map({
            disclose = { "reveal info Synonyms: tell Expression Breakdown: stuff", "Reveal Info" },
            up = { "move upward" },
            laurel = { "&quot;Laurel&quot; tem alguns significados:" }
        })
        T.eq(#sm.disclose, 1)
        T.eq(sm.disclose[1], "reveal info")
        T.eq(sm.up, nil)
        T.eq(sm.laurel, nil)
    end)

    T.test("classifier: mark_sentence_as_postponed also postpones expressions", function()
        classifier.postponed = {}
        classifier.mark_sentence_as_postponed("He looked it up.", {
            { canonical = "look up", matchedText = "looked it up" }
        })
        T.truthy(classifier.postponed["look up"])
        T.truthy(classifier.postponed["looked it up"])
        classifier.postponed = {}
    end)

    T.test("media: find_ffmpeg locates ffmpeg and build_audio_args uses --no-config for mpv", function()
        local ff = media.find_ffmpeg()
        T.truthy(ff, "ffmpeg should be found in C:\\mpv")
        local args = media.build_audio_args("mpv", "C:\\mpv\\mpv.exe", "v.mkv", 1.0, 2.0, "out.mp3")
        T.list_contains(args, "--no-config")
    end)
end
