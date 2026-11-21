-- tests/tiny_test.lua
-- Micro-framework de assercoes para testes headless no LuaJIT do mpv

local M = { passed = 0, failed = 0, failures = {} }

function M.reset()
    M.passed = 0; M.failed = 0; M.failures = {}
end

local function fail(name, msg)
    M.failed = M.failed + 1
    table.insert(M.failures, string.format("[FAIL] %s: %s", name, tostring(msg)))
end

function M.test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
        M.passed = M.passed + 1
    else
        fail(name, err)
    end
end

function M.eq(actual, expected, ctx)
    if actual ~= expected then
        error(string.format("%s esperado=%s, obtido=%s", ctx or "", tostring(expected), tostring(actual)), 2)
    end
end

function M.truthy(val, ctx)
    if not val then error((ctx or "valor") .. " esperado truthy", 2) end
end

function M.falsy(val, ctx)
    if val then error((ctx or "valor") .. " esperado falsy, obtido=" .. tostring(val), 2) end
end

function M.contains(str, sub, ctx)
    if type(str) ~= "string" or not str:find(sub, 1, true) then
        error(string.format("%s '%s' nao contem '%s'", ctx or "", tostring(str), tostring(sub)), 2)
    end
end

function M.not_contains(str, sub, ctx)
    if type(str) == "string" and str:find(sub, 1, true) then
        error(string.format("%s '%s' nao deveria conter '%s'", ctx or "", tostring(str), tostring(sub)), 2)
    end
end

function M.list_contains(list, val, ctx)
    for _, v in ipairs(list or {}) do
        if v == val then return end
    end
    error(string.format("%s lista nao contem '%s'", ctx or "", tostring(val)), 2)
end

function M.list_not_contains(list, val, ctx)
    for _, v in ipairs(list or {}) do
        if v == val then
            error(string.format("%s lista nao deveria conter '%s'", ctx or "", tostring(val)), 2)
        end
    end
end

return M
