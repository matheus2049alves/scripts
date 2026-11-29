-- tests/run.lua
-- Runner headless para executar testes do AnkiMinerator dentro do mpv

local mp = require("mp")
local msg = require("mp.msg")
local utils = require("mp.utils")

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local tests_dir = src:match("^(.*)[/\\][^/\\]+$") or "tests"
local root_dir
if tests_dir == "tests" or tests_dir == "." then
    root_dir = utils.getcwd() or "."
    tests_dir = utils.join_path(root_dir, "tests")
else
    root_dir = tests_dir:gsub("[/\\]tests$", "")
end
package.path = root_dir .. "/?.lua;" .. tests_dir .. "/?.lua;" .. package.path

_G.TEST_ROOT_DIR = root_dir
local T = require("tiny_test")

local suites = {
    "test_syntax",
    "test_quality",
    "test_cleaner",
    "test_matcher",
    "test_selector",
    "test_classifier_cache",
    "test_proc_http",
    "test_config_fs",
    "test_jobs",
    "test_notetype",
    "test_card_gemini",
    "test_vocab_anki",
    "test_subparser",
    "test_f4_media_overlay",
    "test_lemma",
    "test_embeddings",
    "test_f5_ux"
}

for _, name in ipairs(suites) do
    local ok, mod = xpcall(require, debug.traceback, name)
    if ok and type(mod) == "function" then
        mod(T, root_dir)
    elseif not ok then
        T.test("load:" .. name, function() error(mod) end)
    end
end

local lines = {
    string.format("AnkiMinerator Tests: %d passed, %d failed", T.passed, T.failed)
}
for _, f in ipairs(T.failures) do table.insert(lines, f) end

local summary = table.concat(lines, "\n")
local log_f = io.open(tests_dir .. "/last_run.log", "w")
if log_f then log_f:write(summary .. "\n"); log_f:close() end
msg.info("\n" .. summary)

mp.commandv("quit", tostring(T.failed > 0 and 1 or 0))
