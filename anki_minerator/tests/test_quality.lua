-- tests/test_quality.lua
-- Valida limites de engenharia do projeto: arquivo <= 300 linhas e funcoes <= 50 linhas

local utils = require("mp.utils")

local MAX_FILE_LINES = 300
local MAX_FUNC_LINES = 50

local function strip_strings_and_comments(line, in_long_str)
    if in_long_str then
        local close = line:find("%]%]")
        if not close then return "", true end
        line = line:sub(close + 2)
    end
    line = line:gsub("%[%[.-%]%]", " ")
    local open_long = line:find("%[%[")
    if open_long then
        return line:sub(1, open_long - 1):gsub("%-%-.*$", ""), true
    end
    line = line:gsub('"(.-)"', '""'):gsub("'(.-)'", "''")
    return line:gsub("%-%-.*$", ""), false
end

local function check_functions_length(path, lines)
    local stack, in_long = {}, false
    for idx, raw in ipairs(lines) do
        local clean
        clean, in_long = strip_strings_and_comments(raw, in_long)
        for tok in clean:gmatch("[%a_][%w_]*") do
            if tok == "function" then
                table.insert(stack, { kind = "func", start = idx })
            elseif tok == "if" or tok == "for" or tok == "while" or tok == "do" then
                if tok == "do" and #stack > 0 and (stack[#stack].kind == "for" or stack[#stack].kind == "while") then
                    stack[#stack].has_do = true
                else
                    table.insert(stack, { kind = tok, start = idx })
                end
            elseif tok == "repeat" then
                table.insert(stack, { kind = "repeat", start = idx })
            elseif tok == "until" or tok == "end" then
                local top = table.remove(stack)
                if top and top.kind == "func" then
                    local len = idx - top.start + 1
                    if len > MAX_FUNC_LINES then
                        error(string.format("%s:%d funcao com %d linhas (max %d)", path, top.start, len, MAX_FUNC_LINES))
                    end
                end
            end
        end
    end
end

return function(T, root_dir)
    for _, name in ipairs(utils.readdir(root_dir, "files") or {}) do
        if name:match("%.lua$") then
            local path = utils.join_path(root_dir, name)
            T.test("quality:" .. name, function()
                local f = assert(io.open(path, "r"))
                local lines = {}
                for l in f:lines() do table.insert(lines, l) end
                f:close()
                if #lines > MAX_FILE_LINES then
                    error(string.format("%s tem %d linhas (max %d)", name, #lines, MAX_FILE_LINES))
                end
                check_functions_length(name, lines)
            end)
        end
    end
end
