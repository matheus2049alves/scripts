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
end
