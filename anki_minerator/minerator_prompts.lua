-- minerator_prompts.lua
-- Schemas JSON e construtores de prompts para Gemini API

local M = {}

M.CARD_SCHEMA = {
    type = "OBJECT",
    required = { "ipa", "meaning", "sense" },
    properties = {
        ipa = { type = "STRING" },
        meaning = { type = "STRING" },
        synonyms = { type = "ARRAY", items = { type = "STRING" } },
        context_meaning = { type = "STRING" },
        nuance = { type = "STRING" },
        culture = { type = "STRING" },
        sense = { type = "STRING" },
        other_expressions = { type = "ARRAY", items = { type = "STRING" } }
    }
}

M.BATCH_SCHEMA = {
    type = "ARRAY",
    items = {
        type = "OBJECT",
        required = { "canonical", "matchedText", "sense", "type", "line" },
        properties = {
            canonical = { type = "STRING" },
            matchedText = { type = "STRING" },
            sense = { type = "STRING" },
            type = { type = "STRING" },
            line = { type = "INTEGER" }
        }
    }
}

M.POLYSEMY_SCHEMA = {
    type = "OBJECT",
    required = { "decisions" },
    properties = {
        decisions = {
            type = "ARRAY",
            items = {
                type = "OBJECT",
                required = { "index", "is_new_sense" },
                properties = {
                    index = { type = "INTEGER" },
                    is_new_sense = { type = "BOOLEAN" }
                }
            }
        }
    }
}

local SENTENCE_PROMPT_TPL = [[You are an expert English lexicographer creating high-yield Anki flashcards for an advanced learner.
Explain the FULL SENTENCE below in context.

Original Sentence: "%s"

STRICT REQUIREMENTS:
- Strictly monolingual in English (no Portuguese). Plain text values only (no HTML tags).
- ipa: phonetic rhythm or key phrase IPA.
- meaning: clear explanation of the full sentence in English.
- synonyms: array of 2-3 natural English paraphrases.
- context_meaning: what the speaker implies in this situation.
- nuance: tone and register (informal, colloquial, sarcastic, formal, etc.).
- culture: idiomatic structure or cultural background.
- other_expressions: array of idioms/phrasal verbs present in the sentence (or empty array).
- sense: concise 2-4 word summary of the core idea.]]

local CARD_PROMPT_TPL = [[You are an expert English lexicographer creating high-yield Anki flashcards for an advanced learner.
Analyze the target expression in context.

Target Expression: "%s"
Original Sentence: "%s"

STRICT REQUIREMENTS:
- Strictly monolingual in English (no Portuguese). Plain text values only (no HTML tags).
- ipa: phonetic transcription of the target expression.
- meaning: clear dictionary-style definition in English.
- synonyms: array of 2-4 English synonyms.
- context_meaning: exact meaning in this specific sentence.
- nuance: tone and register (informal, colloquial, formal, literary, etc.).
- culture: origins or real-world usage notes.
- other_expressions: array of other idioms/phrasal verbs in the sentence (or empty array).
- sense: concise 2-4 word core meaning used for polysemy matching.]]

local BATCH_PROMPT_TPL = [[You are an expert English linguist specialized in SLA (B2-C2 level).
Analyze transcript lines and identify ONLY non-trivial Phrasal Verbs, Idioms, and fixed Collocations.
Lines:
%s
RULES:
- NEVER return single words (must be multi-word or hyphenated compound).
- EXCLUDE transparent/literal free combinations (e.g. 'tell me', 'talk to', 'wear shoes', 'sing song', 'move you', 'have time', 'decide to', 'answer question', literal 'look at').
- EXCLUDE basic A1 greetings/fillers (e.g. 'excuse me', 'no problem', 'thank you', 'good morning', 'good night', 'shut up', 'let's go').
- matchedText MUST be the exact verbatim substring from that line, preserving inflections (-ed, -ing) or separated pronouns.
- Return ONLY a JSON array: [{"canonical":"look up","matchedText":"looked it up","sense":"search for info","type":"phrasal_verb","line":1}].]]

local POLYSEMY_PROMPT_TPL = [[You are a bilingual (English/Portuguese) lexicography judge for Anki polysemy detection.
For each numbered item, compare the expression's detected sense (and sentence context) against ALL known definitions already in the user's Anki deck (which may be in English or Portuguese).
Return is_new_sense=true ONLY when the contextual meaning is genuinely distinct from all known senses.
Return is_new_sense=false if the meaning matches or is a slight phrasing variation of any known sense.

Items:
%s]]

function M.build_card_prompt(expression, sentence, kind)
    if kind == "sentence" then
        return string.format(SENTENCE_PROMPT_TPL, tostring(sentence or ""))
    end
    return string.format(CARD_PROMPT_TPL, tostring(expression or ""), tostring(sentence or ""))
end

function M.build_batch_prompt(cues_chunk)
    local formatted = {}
    for i, c in ipairs(cues_chunk or {}) do
        table.insert(formatted, string.format("[%d] %s", i, c.text or ""))
    end
    return string.format(BATCH_PROMPT_TPL, table.concat(formatted, "\n"))
end

function M.build_polysemy_prompt(items)
    local blocks = {}
    for _, it in ipairs(items or {}) do
        local ks = table.concat(it.known_senses or {}, " | ")
        local sent = (it.sentence and it.sentence ~= "") and ('\n  Sentence: "' .. it.sentence .. '"') or ""
        table.insert(blocks, string.format("[%d] Term: %s%s\n  Detected sense: %s\n  Known senses: %s",
            tonumber(it.index) or 1, tostring(it.term or ""), sent, tostring(it.detected_sense or ""), ks))
    end
    return string.format(POLYSEMY_PROMPT_TPL, table.concat(blocks, "\n"))
end

return M
