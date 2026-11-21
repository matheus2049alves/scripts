-- tests/test_config_fs.lua
-- Testes de configuracao tipada e utilitarios fs (escrita atomica, hash, escape, mask)

local config = require("minerator_config")
local fs = require("minerator_fs")

return function(T)
    T.test("config: parse_conf_text handles types, inline comments and invalid values", function()
        local txt = [[
            # comentario completo
            auto_sync_daily=no # inline comment
            font_size=32 # outra obs
            audio_padding_start=not_a_number
            key_mine=b
            unknown_key=foo
        ]]
        local opts = config.parse_conf_text(txt)
        T.falsy(opts.auto_sync_daily)
        T.eq(opts.font_size, 32)
        T.eq(opts.audio_padding_start, config.DEFAULTS.audio_padding_start)
        T.eq(opts.key_mine, "b")
        T.eq(opts.unknown_key, nil)
    end)

    T.test("fs: write_json and read_json roundtrip atomically", function()
        local p = fs.temp_filepath("test_fs", "json")
        local ok = fs.write_json(p, { a = 1, b = { "x", "y" } })
        T.truthy(ok)
        local loaded = fs.read_json(p)
        os.remove(p)
        T.eq(loaded.a, 1)
        T.eq(loaded.b[2], "y")
    end)

    T.test("fs: fnv1a_hash, html_escape and mask_secret work deterministically", function()
        local h1 = fs.fnv1a_hash("video.mkv|1|en")
        local h2 = fs.fnv1a_hash("video.mkv|1|en")
        local h3 = fs.fnv1a_hash("video.mkv|2|en")
        T.eq(h1, h2)
        T.eq(#h1, 8)
        T.truthy(h1 ~= h3)

        T.eq(fs.html_escape('<script>"a" & \'b\'</script>'), "&lt;script&gt;&quot;a&quot; &amp; &#39;b&#39;&lt;/script&gt;")
        T.eq(fs.mask_secret("AIzaSyD123456789XYZ"), "AIza...XYZ")
        T.eq(fs.mask_secret("short"), "***")
    end)
end
