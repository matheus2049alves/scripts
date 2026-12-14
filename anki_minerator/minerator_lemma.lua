-- minerator_lemma.lua
-- Lematizador por candidatos para palavras simples + tabela compartilhada de irregulares

local M = {}

M.IRREGULAR_FORMS = {
    ["be"]={"am","is","are","was","were","been","being"}, ["have"]={"has","had","having"},
    ["do"]={"does","did","done","doing"}, ["say"]={"says","said","saying"},
    ["go"]={"goes","went","gone","going"}, ["get"]={"gets","got","gotten","getting"},
    ["make"]={"makes","made","making"}, ["know"]={"knows","knew","known","knowing"},
    ["think"]={"thinks","thought","thinking"}, ["take"]={"takes","took","taken","taking"},
    ["see"]={"sees","saw","seen","seeing"}, ["come"]={"comes","came","coming"},
    ["want"]={"wants","wanted","wanting"}, ["give"]={"gives","gave","given","giving"},
    ["find"]={"finds","found","finding"}, ["tell"]={"tells","told","telling"},
    ["become"]={"becomes","became","becoming"}, ["leave"]={"leaves","left","leaving"},
    ["feel"]={"feels","felt","feeling"}, ["put"]={"puts","putting"},
    ["bring"]={"brings","brought","bringing"}, ["begin"]={"begins","began","begun","beginning"},
    ["keep"]={"keeps","kept","keeping"}, ["hold"]={"holds","held","holding"},
    ["write"]={"writes","wrote","written","writing"}, ["stand"]={"stands","stood","standing"},
    ["hear"]={"hears","heard","hearing"}, ["let"]={"lets","letting"},
    ["mean"]={"means","meant","meaning"}, ["set"]={"sets","setting"},
    ["meet"]={"meets","met","meeting"}, ["run"]={"runs","ran","running"},
    ["pay"]={"pays","paid","paying"}, ["sit"]={"sits","sat","sitting"},
    ["speak"]={"speaks","spoke","spoken","speaking"}, ["lie"]={"lies","lay","lain","lying"},
    ["lead"]={"leads","led","leading"}, ["read"]={"reads","reading"},
    ["grow"]={"grows","grew","grown","growing"}, ["lose"]={"loses","lost","losing"},
    ["fall"]={"falls","fell","fallen","falling"}, ["send"]={"sends","sent","sending"},
    ["build"]={"builds","built","building"}, ["understand"]={"understands","understood","understanding"},
    ["draw"]={"draws","drew","drawn","drawing"}, ["break"]={"breaks","broke","broken","breaking"},
    ["spend"]={"spends","spent","spending"}, ["cut"]={"cuts","cutting"},
    ["rise"]={"rises","rose","risen","rising"}, ["drive"]={"drives","drove","driven","driving"},
    ["buy"]={"buys","bought","buying"}, ["wear"]={"wears","wore","worn","wearing"},
    ["choose"]={"chooses","chose","chosen","choosing"}, ["seek"]={"seeks","sought","seeking"},
    ["throw"]={"throws","threw","thrown","throwing"}, ["catch"]={"catches","caught","catching"},
    ["deal"]={"deals","dealt","dealing"}, ["win"]={"wins","won","winning"},
    ["forget"]={"forgets","forgot","forgotten","forgetting"}, ["sell"]={"sells","sold","selling"},
    ["fight"]={"fights","fought","fighting"}, ["bear"]={"bears","bore","borne","born","bearing"},
    ["teach"]={"teaches","taught","teaching"}, ["eat"]={"eats","ate","eaten","eating"},
    ["sing"]={"sings","sang","sung","singing"}, ["strike"]={"strikes","struck","stricken","striking"},
    ["hang"]={"hangs","hung","hanging"}, ["shake"]={"shakes","shook","shaken","shaking"},
    ["ride"]={"rides","rode","ridden","riding"}, ["shoot"]={"shoots","shot","shooting"},
    ["blow"]={"blows","blew","blown","blowing"}, ["wake"]={"wakes","woke","woken","waking"},
    ["tear"]={"tears","tore","torn","tearing"}, ["stick"]={"sticks","stuck","sticking"},
    ["shut"]={"shuts","shutting"}, ["wind"]={"winds","wound","winding"},
    ["light"]={"lights","lit","lighted","lighting"}, ["show"]={"shows","showed","shown","showing"},
    ["sleep"]={"sleeps","slept","sleeping"}, ["sweep"]={"sweeps","swept","sweeping"},
    ["swim"]={"swims","swam","swum","swimming"}, ["drink"]={"drinks","drank","drunk","drinking"},
    ["fly"]={"flies","flew","flown","flying"}, ["hide"]={"hides","hid","hidden","hiding"},
    ["bite"]={"bites","bit","bitten","biting"}, ["steal"]={"steals","stole","stolen","stealing"},
    ["freeze"]={"freezes","froze","frozen","freezing"}, ["ring"]={"rings","rang","rung","ringing"},
    ["sink"]={"sinks","sank","sunk","sinking"}, ["swear"]={"swears","swore","sworn","swearing"},
    ["dig"]={"digs","dug","digging"}, ["bend"]={"bends","bent","bending"},
    ["burn"]={"burns","burnt","burned","burning"}, ["dream"]={"dreams","dreamt","dreamed","dreaming"},
    ["feed"]={"feeds","fed","feeding"}, ["flee"]={"flees","fled","fleeing"},
    ["forgive"]={"forgives","forgave","forgiven","forgiving"}, ["hurt"]={"hurts","hurting"},
    ["lend"]={"lends","lent","lending"}, ["shine"]={"shines","shone","shining"},
    ["slide"]={"slides","slid","sliding"}, ["split"]={"splits","splitting"},
    ["spread"]={"spreads","spreading"}, ["swing"]={"swings","swung","swinging"},
    ["throw"]={"throws","threw","thrown","throwing"}, ["wake"]={"wakes","woke","woken","waking"},
    -- Substantivos irregulares comuns
    ["child"]={"children"}, ["foot"]={"feet"}, ["tooth"]={"teeth"}, ["mouse"]={"mice"},
    ["man"]={"men"}, ["woman"]={"women"}, ["goose"]={"geese"}, ["person"]={"people"},
    ["knife"]={"knives"}, ["wife"]={"wives"}, ["life"]={"lives"}, ["leaf"]={"leaves"},
    ["wolf"]={"wolves"}, ["thief"]={"thieves"}, ["shelf"]={"shelves"}
}
M.IRREGULAR_FORMS["forget"] = {"forgets","forgot","forgotten","forgetting"}

M.REVERSE_IRREGULAR = {}
for base, forms in pairs(M.IRREGULAR_FORMS) do
    for _, form in ipairs(forms) do M.REVERSE_IRREGULAR[form] = base end
end

function M.get_verb_forms(verb)
    if not verb or verb == "" then return {} end
    local v = verb:lower()
    local set = { [v] = true }
    if M.IRREGULAR_FORMS[v] then
        for _, f in ipairs(M.IRREGULAR_FORMS[v]) do set[f] = true end
    elseif M.REVERSE_IRREGULAR[v] then
        local base = M.REVERSE_IRREGULAR[v]
        set[base] = true
        for _, f in ipairs(M.IRREGULAR_FORMS[base] or {}) do set[f] = true end
    else
        if v:match("e$") then
            local stem = v:sub(1, -2)
            set[v .. "s"] = true; set[v .. "d"] = true; set[stem .. "ing"] = true
        elseif v:match("[^aeiou]y$") then
            local stem = v:sub(1, -2)
            set[stem .. "ies"] = true; set[stem .. "ied"] = true; set[v .. "ing"] = true
        elseif v:match("ed$") and #v > 4 then
            local stem = v:sub(1, -3)
            set[stem] = true; set[stem .. "s"] = true; set[stem .. "ing"] = true; set[stem .. "e"] = true
        elseif v:match("ing$") and #v > 5 then
            local stem = v:sub(1, -4)
            set[stem] = true; set[stem .. "s"] = true; set[stem .. "ed"] = true; set[stem .. "e"] = true
        else
            set[v .. "s"] = true; set[v .. "es"] = true; set[v .. "ed"] = true; set[v .. "ing"] = true
            if v:match("[aeiou][b-df-hj-np-tv-z]$") and #v <= 5 then
                local last = v:sub(-1)
                set[v .. last .. "ed"] = true; set[v .. last .. "ing"] = true
            end
        end
    end
    local list = {}
    for f, _ in pairs(set) do table.insert(list, f) end
    return list
end

local DOUBLE_COMP = {
    big = true, hot = true, fat = true, thin = true, sad = true,
    wet = true, mad = true, red = true, dim = true, slim = true,
    grim = true, fit = true, flat = true, glad = true, tan = true
}

local function add_cand(seen, list, w)
    if w and #w >= 2 and not seen[w] then seen[w] = true; table.insert(list, w) end
end

local function is_monosyllabic_cvc(stem)
    return stem:match("^[^aeiouy]*[aeiou][b-df-hj-np-tv-z]$") ~= nil
end

local function can_append_silent_e(stem)
    return not stem:match("ng$") and not stem:match("ck$") and not stem:match("[wxy]$") and not stem:match("ss$")
end

local function add_ed_ing_stem(w, stem, seen, list)
    if not is_monosyllabic_cvc(stem) then
        local irr = M.IRREGULAR_FORMS[stem]
        local valid_base = not irr
        if irr then
            for _, f in ipairs(irr) do if f == w then valid_base = true; break end end
        end
        if valid_base then add_cand(seen, list, stem) end
    end
    if can_append_silent_e(stem) then add_cand(seen, list, stem .. "e") end
    if stem:match("^(.*[^aeiou])([^aeiou])$") and stem:sub(-1) == stem:sub(-2, -2) and #stem >= 4 then
        add_cand(seen, list, stem:sub(1, -2))
    end
end

local function add_ed_ing_er_candidates(w, seen, list)
    local stem_ed = w:match("^(.+)ed$")
    if stem_ed and #stem_ed >= 3 then add_ed_ing_stem(w, stem_ed, seen, list) end

    local stem_ing = w:match("^(.+)ing$")
    if stem_ing and #stem_ing >= 3 then add_ed_ing_stem(w, stem_ing, seen, list) end

    local stem_er = w:match("^(.+)er$") or w:match("^(.+)est$")
    if stem_er and #stem_er >= 3 then
        if not is_monosyllabic_cvc(stem_er) then add_cand(seen, list, stem_er) end
        if can_append_silent_e(stem_er) then add_cand(seen, list, stem_er .. "e") end
        if stem_er:match("i$") and #stem_er >= 3 then add_cand(seen, list, stem_er:sub(1, -2) .. "y") end
        if stem_er:sub(-1) == stem_er:sub(-2, -2) and #stem_er >= 4 then
            local base_dbl = stem_er:sub(1, -2)
            if DOUBLE_COMP[base_dbl] then add_cand(seen, list, base_dbl) end
        end
    end
end

-- Gera candidatos de lema para uma palavra normalizada (com guarda de radical >= 3)
function M.candidates(word)
    if not word or word == "" then return {} end
    local w = word:lower()
    local seen, list = { [w] = true }, { w }
    if #w <= 3 then
        if M.REVERSE_IRREGULAR[w] then add_cand(seen, list, M.REVERSE_IRREGULAR[w]) end
        return list
    end
    if M.REVERSE_IRREGULAR[w] then add_cand(seen, list, M.REVERSE_IRREGULAR[w]) end

    local stem_ies = w:match("^(.+)ies$") or w:match("^(.+)ied$")
    if stem_ies and #stem_ies >= 2 then add_cand(seen, list, stem_ies .. "y") end

    local stem_ves = w:match("^(.+)ves$")
    if stem_ves and #stem_ves >= 2 then
        add_cand(seen, list, stem_ves .. "f")
        add_cand(seen, list, stem_ves .. "fe")
    end

    if w:match("[sxz]es$") or w:match("[cs]hes$") then
        add_cand(seen, list, w:sub(1, -3))
    elseif w:match("s$") and not w:match("ss$") and not w:match("us$") and not w:match("is$") and #w >= 4 then
        add_cand(seen, list, w:sub(1, -2))
    end
    add_ed_ing_er_candidates(w, seen, list)
    return list
end

function M.build_index(words_set)
    local idx = {}
    for w, _ in pairs(words_set or {}) do
        if not w:find("%s") then
            for _, c in ipairs(M.candidates(w)) do idx[c] = true end
        end
    end
    return idx
end

function M.is_known(word, known_set, lemma_index)
    if known_set and known_set[word] then return true end
    if lemma_index and lemma_index[word] then return true end
    for _, cand in ipairs(M.candidates(word)) do
        if (known_set and known_set[cand]) or (lemma_index and lemma_index[cand]) then
            return true
        end
    end
    return false
end

return M
