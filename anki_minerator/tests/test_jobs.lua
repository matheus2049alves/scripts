-- tests/test_jobs.lua
-- Testes da fila de jobs e escape HTML no gemini

local jobs = require("minerator_jobs")
local gemini = require("minerator_gemini")

return function(T)
    T.test("jobs: enqueue executes sequentially and clears busy state", function()
        jobs.clear()
        local ran = {}
        local worker = function(job) table.insert(ran, job.label) end
        jobs.enqueue({ label = "first" }, worker)
        jobs.enqueue({ label = "second" }, worker)
        jobs.enqueue({ label = "third" }, worker)

        T.falsy(jobs.is_busy())
        T.eq(#ran, 3)
        T.eq(ran[1], "first")
        T.eq(ran[2], "second")
        T.eq(ran[3], "third")
    end)

    T.test("gemini: format_back_html escapes HTML from title and AI text", function()
        local html = gemini.format_back_html("word\nMeaning: a <test> & more", "Movie <2026>", "01:23")
        T.contains(html, "<b>Meaning:</b> a &lt;test&gt; &amp; more")
        T.contains(html, "Movie &lt;2026&gt;")
        T.not_contains(html, "<test>")
    end)
end
