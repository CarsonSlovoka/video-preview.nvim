-- nvim --clean -i NONE -l tests/help.lua
local api, fn = vim.api, vim.fn
vim.opt.runtimepath:prepend(vim.uv.cwd())
vim.cmd.runtime('plugin/video-preview.lua')
local player = require('video-preview')
local defaults = player._get_config()
local maps = require('video-preview.keymaps').resolve(defaults)
local function jump(tag, file)
  vim.cmd.help(tag)
  assert(vim.bo.buftype == 'help' and fn.expand('%:t') == file, tag)
  assert(api.nvim_get_current_line():find('*' .. tag:gsub('@%a%a$', '') .. '*', 1, true), tag)
  vim.cmd.helpclose()
end

-- Compare the shipped indexes with fresh :helptags output without changing
-- the plugin tree. A missing or stale index breaks direct ZIP installs.
local temp = fn.tempname()
assert(fn.mkdir(temp, 'p') == 1)
local indexes = { en = 'tags', zh = 'tags-zh' }
local files = { en = 'video-preview.txt', zh = 'video-preview.zhx' }
local function verify()
  local topics = {}
  for _, file in pairs(files) do
    fn.writefile(fn.readfile('doc/' .. file), temp .. '/' .. file)
  end
  vim.cmd.helptags(fn.fnameescape(temp))
  for language, file in pairs(files) do
    local index = indexes[language]
    local entries = fn.readfile('doc/' .. index)
    assert(vim.deep_equal(entries, fn.readfile(temp .. '/' .. index)), 'Run :helptags doc')
    local tags = {}
    for _, entry in ipairs(entries) do
      local name, path = entry:match('^([^\t]+)\t([^\t]+)\t')
      if name and name:sub(1, 1) ~= '!' then
        assert(path == file and not tags[name], entry)
        tags[name] = true
        if name ~= file then jump(name .. '@' .. language, file) end
      end
    end
    assert(tags[file])
    tags[file] = nil
    topics[language] = tags
    local lines = fn.readfile('doc/' .. file)
    for i, line in ipairs(lines) do
      assert(fn.strdisplaywidth(line) <= 78, file .. ' line ' .. i .. ' is too wide')
      for link in line:gmatch('|([^|]+)|') do assert(tags[link], link) end
    end
    for name in pairs(api.nvim_get_commands({})) do
      if name:match('^VideoPreview') or name == 'AudioPreview' then assert(tags[':' .. name], name) end
    end
    local text = table.concat(lines, '\n')
    for name, map in pairs(maps) do
      local lhs = map.keys[1].lhs
      assert(text:find(('  %-12s%-20s'):format(lhs, name), 1, true), name)
    end
    local block = assert(text:match('%*video%-preview%-setup%*.- >lua\n(.-)\n<'))
    local source = assert(block:match('setup%((.*)%)'))
    local options = assert(loadstring('return ' .. source))()
    assert(vim.deep_equal(options, defaults), file .. ' defaults do not match setup')
    for code in text:gmatch(' >lua\n(.-)\n<') do assert(loadstring(code)) end
  end
  assert(vim.deep_equal(topics.en, topics.zh))
  vim.o.helplang = 'zh,en'
  jump('video-preview', files.zh)
  vim.o.helplang = 'en'
  jump('video-preview', files.en)
  print(('PASS %d topics per language, both indexes, links, keymaps, defaults and :help'):format(
    vim.tbl_count(topics.en)))
end
local ok, error_message = xpcall(verify, debug.traceback)
fn.delete(temp, 'rf')
assert(ok, error_message)
