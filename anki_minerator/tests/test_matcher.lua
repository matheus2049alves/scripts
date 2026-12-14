-- tests/test_matcher.lua
-- Testes de extracao de significado e match de expressoes

local matcher = require("minerator_matcher")

return function(T)
    T.test("matcher: extract_meaning_from_back cuts at Synonyms/Breakdown", function()
        local back = '<div style="font-size:16px"><b>disclose</b><br><b>IPA:</b> /d/<br><b>Meaning:</b> to make secret info known<br><b>Synonyms:</b> reveal, divulge<br><b>Expression Breakdown:</b><br>• Meaning in Context: foo</div>'
        T.eq(matcher.extract_meaning_from_back(back), "to make secret info known")
    end)

    T.test("matcher: extract_meaning_from_back returns empty without Meaning label", function()
        local legacy = "/streɪn/<br>noun<br>👉 strain = emotional pressure"
        T.eq(matcher.extract_meaning_from_back(legacy), "")
    end)

    T.test("matcher: find_expression_in_text matches separable phrasal verb", function()
        local s, e, m = matcher.find_expression_in_text("She looked it up yesterday.", "look up")
        T.truthy(s and e)
        T.eq(m, "looked it up")
    end)

    T.test("matcher: matches 3-word phrasal-prepositional verbs and trailing apostrophes", function()
        local s1, _, m1 = matcher.find_expression_in_text("She talked him out of it.", "talk out of")
        T.truthy(s1)
        T.eq(m1, "talked him out of")

        local s2, _, m2 = matcher.find_expression_in_text("We're gettin' around it.", "gettin' around it")
        T.truthy(s2)
        T.eq(m2, "gettin' around it")

        local s3, _, m3 = matcher.find_single_word_in_text("She tiptoed silently.", "tiptoe")
        T.truthy(s3)
        T.eq(m3, "tiptoed")
    end)
end
