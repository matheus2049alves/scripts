-- minerator_notetype.lua
-- Definicao e criacao automatica do modelo de nota dedicado 'AnkiMinerator'

local msg = require("mp.msg")
local mp = require("mp")

local M = {}

M.MODEL_NAME = "AnkiMinerator"

M.FIELDS = {
    "Target",
    "Sentence",
    "TargetInContext",
    "Kind",
    "Audio",
    "Image",
    "IPA",
    "Meaning",
    "Synonyms",
    "ContextMeaning",
    "Nuance",
    "Culture",
    "OtherExpressions",
    "Sense",
    "Source",
    "Timestamp"
}

M.ensured_models = {}

M.CSS = [[
.card { font-family: "Segoe UI", Arial, sans-serif; font-size: 18px; line-height: 1.55; text-align: center; color: #edf1ef; background: #181a1f; padding: 18px; }
.sentence { font-size: 24px; line-height: 1.45; margin-bottom: 14px; }
.target { font-weight: 700; color: #e6ba79; }
.kind-expression .target, .kind-phrasal_verb .target, .kind-idiom .target, .kind-collocation .target { color: #8bd4c8; text-decoration: underline; }
.kind-new_sense .target { color: #b388ff; text-decoration: underline; }
.media-img img { max-width: 100%; max-height: 360px; border-radius: 8px; margin-top: 10px; }
.back-box { text-align: left; max-width: 720px; margin: 0 auto; font-size: 16px; }
.head-row { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap; margin-bottom: 8px; }
.head-term { font-size: 22px; font-weight: 700; color: #e6ba79; }
.kind-expression .head-term, .kind-phrasal_verb .head-term, .kind-idiom .head-term, .kind-collocation .head-term { color: #8bd4c8; }
.kind-new_sense .head-term { color: #b388ff; }
.ipa { color: #bdccc8; font-size: 15px; }
.lbl { font-weight: 700; color: #e6ba79; }
.section { margin: 8px 0; }
.breakdown { background: rgba(255,255,255,0.04); border-left: 3px solid #8bd4c8; padding: 10px 14px; border-radius: 4px; margin-top: 10px; }
.source { margin-top: 14px; font-size: 13px; color: #8a9592; }
]]

M.FRONT_TEMPLATE = [[
<div class="kind-{{Kind}}">
  <div class="sentence">{{Sentence}}</div>
  {{#Audio}}<div class="media-audio">{{Audio}}</div>{{/Audio}}
  {{#Image}}<div class="media-img">{{Image}}</div>{{/Image}}
</div>
]]

M.BACK_TEMPLATE = [[
{{FrontSide}}
<hr id="answer">
<div class="back-box kind-{{Kind}}">
  <div class="head-row">
    <span class="head-term">{{Target}}</span>
    {{#IPA}}<span class="ipa">{{IPA}}</span>{{/IPA}}
  </div>
  {{#Meaning}}<div class="section"><span class="lbl">Meaning:</span> {{Meaning}}</div>{{/Meaning}}
  {{#Synonyms}}<div class="section"><span class="lbl">Synonyms:</span> {{Synonyms}}</div>{{/Synonyms}}
  <div class="breakdown">
    {{#ContextMeaning}}<div class="section"><span class="lbl">Meaning in Context:</span> {{ContextMeaning}}</div>{{/ContextMeaning}}
    {{#Nuance}}<div class="section"><span class="lbl">Nuance:</span> {{Nuance}}</div>{{/Nuance}}
    {{#Culture}}<div class="section"><span class="lbl">Cultural Context:</span> {{Culture}}</div>{{/Culture}}
    {{#OtherExpressions}}<div class="section"><span class="lbl">Other Expressions:</span> {{OtherExpressions}}</div>{{/OtherExpressions}}
  </div>
  {{#Source}}<div class="source">Source: {{Source}}{{#Timestamp}} @ {{Timestamp}}{{/Timestamp}}</div>{{/Source}}
</div>
]]

function M.build_create_model_params(model_name)
    return {
        modelName = model_name or M.MODEL_NAME,
        inOrderFields = M.FIELDS,
        css = M.CSS,
        isCloze = false,
        cardTemplates = {
            { Name = "Recognition", Front = M.FRONT_TEMPLATE, Back = M.BACK_TEMPLATE }
        }
    }
end

function M.find_missing_fields(existing_fields)
    local have = {}
    for _, name in ipairs(existing_fields or {}) do have[name] = true end
    local missing = {}
    for _, req in ipairs(M.FIELDS) do
        if not have[req] then table.insert(missing, req) end
    end
    return missing
end

-- Garante que o note type exista; se ja existir, apenas valida e avisa sem alterar o esquema
function M.ensure_model(anki_mod, model_name)
    local target_name = (model_name and model_name ~= "") and model_name or M.MODEL_NAME
    if M.ensured_models[target_name] then return true, nil end

    local models, err = anki_mod.request("modelNames", {}, 8)
    if not models then return false, err or "Falha ao listar modelos no Anki" end

    local exists = false
    for _, m in ipairs(models) do
        if m == target_name then exists = true; break end
    end

    if not exists then
        local _, cerr = anki_mod.request("createModel", M.build_create_model_params(target_name), 10)
        if cerr then return false, "createModel falhou: " .. tostring(cerr) end
        msg.info("Modelo criado no Anki: " .. target_name)
        M.ensured_models[target_name] = true
        return true, "created"
    end

    local existing = anki_mod.get_model_fields(target_name)
    local missing = M.find_missing_fields(existing)
    if #missing > 0 then
        local warn_msg = string.format("Modelo '%s' sem campos: %s", target_name, table.concat(missing, ", "))
        msg.warn(warn_msg)
        mp.osd_message("[AnkiMinerator] Aviso: " .. warn_msg, 5)
    end
    M.ensured_models[target_name] = true
    return true, nil
end

return M
