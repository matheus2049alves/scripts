-- tests/test_proc_http.lua
-- Testes de coroutines assincronas e cliente HTTP via arquivo de config

local proc = require("minerator_proc")
local http = require("minerator_http")

return function(T)
    T.test("proc: spawn executes coroutine and resumes after await_subprocess", function()
        local order = {}
        proc.set_runner(function(args)
            table.insert(order, "run:" .. tostring(args[1]))
            return { status = 0, stdout = "ok" }
        end)

        proc.spawn(function()
            table.insert(order, "before")
            local res = proc.await_subprocess({ "echo", "hi" }, 5)
            table.insert(order, "after:" .. tostring(res.stdout))
        end)
        proc.set_runner(nil)

        T.eq(#order, 3)
        T.eq(order[1], "before")
        T.eq(order[2], "run:echo")
        T.eq(order[3], "after:ok")
    end)

    T.test("http: parse_http_response splits body and HTTP status code", function()
        local code, body = http.parse_http_response('{"ok":true}\n200')
        T.eq(code, 200)
        T.eq(body, '{"ok":true}')

        local code2, body2 = http.parse_http_response('429\n')
        T.eq(code2, 429)
        T.eq(body2, "")
    end)

    T.test("http: post_json hides API key inside curl -K config and cleans temp files", function()
        local captured_args, captured_cfg = nil, nil
        proc.set_runner(function(args)
            captured_args = args
            local f = io.open(args[3], "r")
            if f then captured_cfg = f:read("*all"); f:close() end
            return { status = 0, stdout = '{"candidates":[]}\n200' }
        end)

        local resp = http.post_json("https://example.com/api", { hello = "world" }, {
            headers = { ["x-goog-api-key"] = "SECRET_KEY_12345" }, timeout = 12
        })
        proc.set_runner(nil)

        T.eq(resp.status, 200)
        T.eq(captured_args[1], "curl.exe")
        T.eq(captured_args[2], "-K")
        T.not_contains(table.concat(captured_args, " "), "SECRET_KEY_12345")
        T.contains(captured_cfg, "x-goog-api-key: SECRET_KEY_12345")
        T.falsy(io.open(captured_args[3], "r"), "curl cfg temp file should be deleted")
    end)
end
