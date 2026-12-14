-- tests/test_cleaner.lua
-- Testes de limpeza de legendas e extracao limpa de vocabulario

local cleaner = require("minerator_cleaner")

return function(T)
    T.test("cleaner: normalize curly apostrophe don’t", function()
        local words = cleaner.extract_words("I don’t think it’s fair.")
        T.list_contains(words, "don't")
        T.list_contains(words, "it's")
        T.list_not_contains(words, "don")
        T.list_not_contains(words, "t")
    end)

    T.test("cleaner: remove media refs and hex hashes", function()
        local clean = cleaner.remove_media_refs('Hello [sound:ElevenLabs_2026-10-29T15_32_33_Jessica.mp3] img_aa3b5dc8.jpg')
        local words = cleaner.extract_words(clean .. " aa3b5dc8 29t15")
        T.list_contains(words, "hello")
        T.list_not_contains(words, "jessica")
        T.list_not_contains(words, "sound")
        T.list_not_contains(words, "mp3")
        T.list_not_contains(words, "aa3b5dc8")
        T.list_not_contains(words, "29t15")
    end)

    T.test("cleaner: preserve lowercase colon clauses, strip uppercase speakers", function()
        T.eq(cleaner.clean_cue_text("JOHN: We need to go."), "We need to go.")
        T.eq(cleaner.clean_cue_text("MAN 2: Hold on!"), "Hold on!")
        T.eq(cleaner.clean_cue_text("The thing is: we lost."), "The thing is: we lost.")
    end)

    T.test("cleaner: preserve valid single-letter words a/i only", function()
        local words = cleaner.extract_words("I saw a b c cat")
        T.list_contains(words, "i")
        T.list_contains(words, "a")
        T.list_not_contains(words, "b")
        T.list_not_contains(words, "c")
    end)

    T.test("cleaner: preserves words across inline tags, strips lowercase SDH and music lines", function()
        T.eq(cleaner.clean_cue_text("un<i>freaking</i>believable and {\\i1}Wait{\\i0}ing"), "unfreakingbelievable and Waiting")
        T.eq(cleaner.clean_cue_text("<i>foo</i> &mdash; bar"), "foo - bar")
        T.eq(cleaner.clean_cue_text("(sighs) Stop it. (in Spanish)"), "Stop it.")
        T.eq(cleaner.clean_cue_text("♪ We are the champions ♪"), "")
        T.eq(cleaner.clean_cue_text("English - SDH"), "")
        T.eq(cleaner.clean_cue_text("JOHN: Hi!\nMARY: Hold on!"), "Hi! Hold on!")
    end)
end
