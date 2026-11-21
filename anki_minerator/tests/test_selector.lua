-- tests/test_selector.lua
-- Testes do seletor de candidatos e highlight_term

local selector = require("minerator_selector")

return function(T)
    T.test("selector: highlight_term does not match substring art inside start", function()
        local res = selector.highlight_term("Let us start now", "art")
        T.not_contains(res, 'bold;">art</span>')
        T.contains(res, "[art]")
    end)

    T.test("selector: highlight_term matches case-insensitively at sentence start", function()
        local res = selector.highlight_term("Tiptoed out silently", "tiptoed")
        T.contains(res, 'bold;">Tiptoed</span>')
        T.not_contains(res, "[tiptoed]")
    end)

    T.test("selector: highlight_term highlights inflected separable phrasal verb", function()
        local res = selector.highlight_term("He looked it up fast.", "look up")
        T.contains(res, 'bold;">looked it up</span>')
    end)

    T.test("selector: sentence candidate uses real sentence text and label", function()
        local cands = selector.extract_candidates("Grab the rope.", { grab = true, rope = true }, {})
        local last = cands[#cands]
        T.eq(last.type, "sentence")
        T.eq(last.text, "Grab the rope.")
        T.eq(last.label, "Frase inteira")
    end)
end
