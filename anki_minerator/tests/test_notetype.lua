-- tests/test_notetype.lua
-- Testes do note type dedicado AnkiMinerator

local notetype = require("minerator_notetype")

return function(T)
    T.test("notetype: Target is the first field for native Anki dedupe", function()
        local params = notetype.build_create_model_params("AnkiMinerator")
        T.eq(params.modelName, "AnkiMinerator")
        T.eq(params.inOrderFields[1], "Target")
        T.eq(#params.inOrderFields, 16)
        T.eq(#params.cardTemplates, 1)
        T.contains(params.cardTemplates[1].Front, "{{Sentence}}")
        T.contains(params.cardTemplates[1].Back, "{{ContextMeaning}}")
    end)

    T.test("notetype: ensure_model creates model when absent and never mutates existing", function()
        notetype.ensured_models = {}
        local calls = {}
        local mock_anki = {
            request = function(action, params)
                table.insert(calls, action)
                if action == "modelNames" then return { "Basic", "Cloze" } end
                if action == "createModel" then return { id = 1 } end
            end,
            get_model_fields = function() return notetype.FIELDS end
        }
        local ok, status = notetype.ensure_model(mock_anki, "AnkiMinerator")
        T.truthy(ok)
        T.eq(status, "created")
        T.list_contains(calls, "createModel")

        -- Quando ja existe com campo faltando, nao chama createModel nem altera schema
        notetype.ensured_models = {}
        calls = {}
        mock_anki.request = function(action)
            table.insert(calls, action)
            if action == "modelNames" then return { "AnkiMinerator" } end
        end
        mock_anki.get_model_fields = function() return { "Target", "Sentence" } end
        local ok2, status2 = notetype.ensure_model(mock_anki, "AnkiMinerator")
        T.truthy(ok2)
        T.eq(status2, nil)
        T.list_not_contains(calls, "createModel")
    end)
end
