-- tests/test_lemma.lua
-- Testes do lematizador por candidatos (positivos, falsos positivos e classifier)

local lemma = require("minerator_lemma")
local classifier = require("minerator_classifier")

return function(T)
    T.test("lemma: positive inflection pairs match base form", function()
        local pairs_pos = {
            {"tiptoed","tiptoe"}, {"studies","study"}, {"studied","study"}, {"trying","try"},
            {"ran","run"}, {"went","go"}, {"gone","go"}, {"bought","buy"}, {"taught","teach"},
            {"brought","bring"}, {"caught","catch"}, {"thought","think"}, {"wrote","write"},
            {"written","write"}, {"spoken","speak"}, {"broken","break"}, {"driven","drive"},
            {"fallen","fall"}, {"chosen","choose"}, {"stolen","steal"}, {"frozen","freeze"},
            {"swam","swim"}, {"swum","swim"}, {"drank","drink"}, {"drunk","drink"},
            {"sang","sing"}, {"sung","sing"}, {"begun","begin"}, {"began","begin"},
            {"stopped","stop"}, {"stopping","stop"}, {"running","run"}, {"bigger","big"},
            {"biggest","big"}, {"happier","happy"}, {"happiest","happy"}, {"watches","watch"},
            {"boxes","box"}, {"dishes","dish"}, {"walked","walk"}, {"walking","walk"},
            {"liked","like"}, {"liking","like"}, {"children","child"}, {"feet","foot"},
            {"mice","mouse"}, {"teeth","tooth"}, {"knives","knife"}, {"leaves","leaf"},
            {"wives","wife"}, {"lives","life"}, {"wolves","wolf"}, {"geese","goose"},
            {"men","man"}, {"women","woman"}, {"people","person"}, {"shaken","shake"},
            {"shook","shake"}, {"hid","hide"}, {"hidden","hide"}, {"bit","bite"},
            {"bitten","bite"}, {"flew","fly"}, {"flown","fly"}, {"kept","keep"},
            {"slept","sleep"}, {"swept","sweep"}, {"felt","feel"}, {"left","leave"},
            {"meant","mean"}, {"built","build"}, {"sent","send"}, {"spent","spend"},
            {"held","hold"}, {"told","tell"}, {"sold","sell"}, {"heard","hear"},
            {"found","find"}, {"won","win"}, {"lost","lose"}, {"paid","pay"},
            {"said","say"}, {"made","make"}, {"saw","see"}, {"seen","see"},
            {"knew","know"}, {"known","know"}, {"grew","grow"}, {"grown","grow"},
            {"threw","throw"}, {"thrown","throw"}, {"drew","draw"}, {"drawn","draw"},
            {"blew","blow"}, {"blown","blow"}, {"wore","wear"}, {"worn","wear"},
            {"tore","tear"}, {"torn","tear"}, {"swore","swear"}, {"sworn","swear"},
            {"forgot","forget"}, {"forgotten","forget"}, {"forgave","forgive"}, {"forgiven","forgive"},
            {"rose","rise"}, {"risen","rise"}, {"rode","ride"}, {"ridden","ride"},
            {"ate","eat"}, {"eaten","eat"}, {"gave","give"}, {"given","give"},
            {"took","take"}, {"taken","take"}, {"came","come"}, {"got","get"},
            {"gotten","get"}, {"stood","stand"}, {"understood","understand"}
        }
        for _, pair in ipairs(pairs_pos) do
            local inflected, base = pair[1], pair[2]
            T.truthy(lemma.is_known(inflected, { [base] = true }), inflected .. " -> " .. base)
            local idx = lemma.build_index({ [inflected] = true })
            T.truthy(lemma.is_known(base, { [inflected] = true }, idx), base .. " <- " .. inflected)
        end
    end)

    T.test("lemma: rejects false positive short-stem reductions", function()
        local neg = {
            {"need","ne"}, {"feed","fe"}, {"red","r"}, {"bed","b"},
            {"glass","glas"}, {"pass","pas"}, {"bus","bu"}, {"his","hi"},
            {"ring","r"}, {"sing","s"}, {"king","k"}, {"wing","w"},
            {"hoping","hop"}, {"scaring","scar"}, {"staring","star"},
            {"pining","pin"}, {"taping","tap"}, {"singing","singe"},
            {"matter","mat"}, {"manner","man"}, {"summer","sum"}, {"butter","but"}
        }
        for _, pair in ipairs(neg) do
            local w, bad = pair[1], pair[2]
            T.falsy(lemma.is_known(w, { [bad] = true }), w .. " must not match " .. bad)
            local idx = lemma.build_index({ [bad] = true })
            T.falsy(lemma.is_known(w, { [bad] = true }, idx), w .. " must not match index " .. bad)
        end
        T.truthy(lemma.is_known("hoping", { hope = true }))
        T.truthy(lemma.is_known("scaring", { scare = true }))
    end)

    T.test("classifier: classify_word recognizes inflections when lemmatize=true", function()
        classifier.known_words = { tiptoe = true }
        classifier.manual_known = {}
        classifier.postponed = {}
        classifier.lemmatize = true
        classifier.rebuild_lemma_index()
        local _, st1 = classifier.classify_word("tiptoed")
        T.eq(st1, "known")
        classifier.lemmatize = false
        local _, st2 = classifier.classify_word("tiptoed")
        T.eq(st2, "new")
        classifier.lemmatize = true
    end)
end
