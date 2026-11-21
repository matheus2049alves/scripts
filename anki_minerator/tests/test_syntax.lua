-- tests/test_syntax.lua
-- Verifica compilacao Lua de todos os arquivos do projeto

local utils = require("mp.utils")

local function list_lua_files(dir)
    local out = {}
    for _, name in ipairs(utils.readdir(dir, "files") or {}) do
        if name:match("%.lua$") then table.insert(out, utils.join_path(dir, name)) end
    end
    return out
end

return function(T, root_dir)
    local files = list_lua_files(root_dir)
    for _, f in ipairs(list_lua_files(utils.join_path(root_dir, "tests"))) do
        table.insert(files, f)
    end
    for _, path in ipairs(files) do
        T.test("syntax:" .. path:match("[^/\\]+$"), function()
            local chunk, err = loadfile(path)
            if not chunk then error(err) end
        end)
    end
end
