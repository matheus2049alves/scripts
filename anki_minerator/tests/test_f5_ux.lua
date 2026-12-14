-- tests/test_f5_ux.lua
-- Testes de historico, desfazer em 2 toques, paginacao e previa do card

local history = require("minerator_history")
local selector = require("minerator_selector")
local preview = require("minerator_preview")
local vocab = require("minerator_vocab")
local classifier = require("minerator_classifier")
local fs = require("minerator_fs")
local miner = require("minerator_miner")
local proc = require("minerator_proc")
local notetype = require("minerator_notetype")
local utils = require("mp.utils")

return function(T)
    T.test("history: cue ring stores up to 20 cues and finds previous cue", function()
        history.clear()
        for i = 1, 25 do
            history.push_cue({ text = "Cue " .. i, start = i * 2, finish = i * 2 + 1 })
        end
        T.eq(#history.cues, 20)
        local prev = history.get_prev_cue(50)
        T.eq(prev.text, "Cue 24")
    end)

    T.test("history: undo_last requires confirmation then deletes note and reverts vocab", function()
        history.clear()
        vocab.reset(); vocab.senses = {}
        vocab.add_target("tiptoe"); vocab.add_sense("tiptoe", "walk quietly")
        history.push_mined({ note_id = 999, target = "tiptoe", canonical = "tiptoe", kind = "word", label = "tiptoe" })

        local deleted_id = nil
        local mock_anki = { request = function(act, p) if act == "deleteNotes" then deleted_id = p.notes[1] end; return {} end }
        local vp, sp = fs.temp_filepath("uv", "json"), fs.temp_filepath("us", "json")
        local paths = { vocab_v2 = vp, senses_v2 = sp }
        local opts = { key_undo = "Ctrl+z", context_words_as_known = true }

        local ok1, st1 = history.undo_last(mock_anki, vocab, classifier, paths, opts)
        T.falsy(ok1); T.eq(st1, "confirm"); T.eq(deleted_id, nil)

        local ok2, err2 = history.undo_last(mock_anki, vocab, classifier, paths, opts)
        os.remove(vp); os.remove(sp)
        T.truthy(ok2); T.eq(err2, nil); T.eq(deleted_id, 999)
        T.falsy(vocab.targets["tiptoe"])
        T.eq(vocab.senses["tiptoe"], nil)
    end)

    T.test("selector: paginate splits items into pages of 9", function()
        local items = {}
        for i = 1, 20 do table.insert(items, { text = "w" .. i }) end
        local p1, cur1, tot1 = selector.paginate(items, 1, 9)
        local p3, cur3, tot3 = selector.paginate(items, 3, 9)
        T.eq(tot1, 3); T.eq(cur1, 1); T.eq(#p1, 9); T.eq(p1[1].text, "w1")
        T.eq(tot3, 3); T.eq(cur3, 3); T.eq(#p3, 2); T.eq(p3[2].text, "w20")
    end)

    T.test("preview: format_ass renders target, meaning, sense and action shortcuts", function()
        local ass = preview.format_ass({ kind = "word", target = "tiptoe", cue = { text = "She tiptoed." } },
            { meaning = "walk quietly", context_meaning = "tiptoed out", sense = "walk stealthily" })
        T.contains(ass, "PREVIA DO CARD")
        T.contains(ass, "tiptoe")
        T.contains(ass, "walk quietly")
        T.contains(ass, "[Enter]")
        T.contains(ass, "[r]")
    end)

    T.test("miner: preview state machine handles extend_prev, edit_term and edit_anki", function()
        history.clear()
        history.push_cue({ text = "Wait.", start = 8.0, finish = 9.0 })
        notetype.ensured_models["AnkiMinerator"] = true
        local actions_seen, step = {}, 0
        preview.set_mock_handler(function(job)
            step = step + 1
            if step == 1 then return { action = "extend_prev" } end
            if step == 2 then return { action = "edit_term", new_target = "dash" } end
            return { action = "edit_anki" }
        end)
        proc.set_runner(function(args)
            if args[1] == "curl.exe" then
                local cfg = io.open(args[3], "r"):read("*all")
                if cfg:find("generateContent") then
                    local ok_b = utils.format_json({ candidates = { { content = { parts = { { text = '{"ipa":"/d/","meaning":"run fast","sense":"run fast"}' } } } } } })
                    return { status = 0, stdout = ok_b .. "\n200" }
                end
                local bp = cfg:match('data%-binary = "@([^"]+)"')
                local req = bp and fs.read_json(bp)
                if req then table.insert(actions_seen, req.action) end
                if req and req.action == "canAddNotesWithErrorDetail" then return { status = 0, stdout = '{"result":[{"canAdd":true}],"error":null}\n200' } end
                if req and req.action == "addNote" then return { status = 0, stdout = '{"result":555,"error":null}\n200' } end
                return { status = 0, stdout = '{"result":true,"error":null}\n200' }
            end
            return { status = 0, stdout = "" }
        end)

        local snap = fs.temp_filepath("sn", "jpg"); fs.write_atomic(snap, "x")
        local vp, sp = fs.temp_filepath("mv", "json"), fs.temp_filepath("ms", "json")
        local job = {
            video_path = "v.mkv", title = "V", time_pos = "00:10",
            cue = { text = "He dashed.", start = 10.0, finish = 12.0 },
            target = "dashed", canonical = "dashed", kind = "word", label = "dashed",
            temp_snap = snap, snap_filename = "s.jpg"
        }
        local ok = miner.run_job(job, 0, {
            deck_name = "CIMV", note_format = "minerator", minerator_model_name = "AnkiMinerator",
            gemini_api_key = "KEY", gemini_model = "m1", preview_before_add = true, image_max_height = 0
        }, { vocab_v2 = vp, senses_v2 = sp })
        preview.set_mock_handler(nil); proc.set_runner(nil); os.remove(vp); os.remove(sp)

        T.truthy(ok)
        T.eq(job.cue.text, "Wait. He dashed.")
        T.eq(job.cue.start, 8.0)
        T.eq(job.target, "dash")
        T.list_contains(actions_seen, "guiEditNote")
        T.eq(history.peek_mined().note_id, 555)
    end)

    T.test("miner & card: edit_term from sentence switches kind and highlights inflected lemma", function()
        local card = require("minerator_card")
        local fields = card.build_minerator_fields({
            cue = { text = "It's why she tiptoed out." },
            target = "tiptoe", canonical = "tiptoe", kind = "word", title = "V", time_pos = "00:01"
        }, { meaning = "walk quietly", sense = "walk quietly" })
        T.contains(fields.Sentence, '<span class="target">tiptoed</span>')
        T.contains(fields.Sentence, "It&#39;s")
        T.eq(fields.TargetInContext, "tiptoed")

        history.clear()
        notetype.ensured_models["AnkiMinerator"] = true
        local step, sent_fields = 0, nil
        preview.set_mock_handler(function()
            step = step + 1
            if step == 1 then return { action = "edit_term", new_target = "figure out" } end
            return { action = "submit" }
        end)
        proc.set_runner(function(args)
            if args[1] == "curl.exe" then
                local cfg = io.open(args[3], "r"):read("*all")
                if cfg:find("generateContent") then
                    local ok_b = utils.format_json({ candidates = { { content = { parts = { { text = '{"ipa":"/f/","meaning":"solve","sense":"solve problem"}' } } } } } })
                    return { status = 0, stdout = ok_b .. "\n200" }
                end
                local bp = cfg:match('data%-binary = "@([^"]+)"')
                local req = bp and fs.read_json(bp)
                if req and req.action == "canAddNotesWithErrorDetail" then return { status = 0, stdout = '{"result":[{"canAdd":true}],"error":null}\n200' } end
                if req and req.action == "addNote" then sent_fields = req.params.note.fields; return { status = 0, stdout = '{"result":777,"error":null}\n200' } end
            end
            return { status = 0, stdout = "" }
        end)
        local snap = fs.temp_filepath("sn2", "jpg"); fs.write_atomic(snap, "x")
        local vp, sp = fs.temp_filepath("mv2", "json"), fs.temp_filepath("ms2", "json")
        local job = {
            video_path = "v.mkv", title = "V", time_pos = "00:10",
            cue = { text = "We need to figure it out.", start = 10.0, finish = 12.0 },
            target = "We need to figure it out.", canonical = "We need to figure it out.", kind = "sentence", label = "Frase inteira",
            temp_snap = snap, snap_filename = "s.jpg"
        }
        local ok = miner.run_job(job, 0, {
            deck_name = "CIMV", note_format = "minerator", minerator_model_name = "AnkiMinerator",
            gemini_api_key = "KEY", gemini_model = "m1", preview_before_add = true, image_max_height = 0
        }, { vocab_v2 = vp, senses_v2 = sp })
        preview.set_mock_handler(nil); proc.set_runner(nil); os.remove(vp); os.remove(sp)

        T.truthy(ok)
        T.eq(job.kind, "expression")
        T.eq(sent_fields.Target, "figure out")
        T.eq(sent_fields.TargetInContext, "figure it out")
        T.truthy(vocab.targets["figure out"])
    end)
end
