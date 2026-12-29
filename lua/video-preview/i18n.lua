-- Resolve once at setup/open time. Async jobs and UI redraws only read tables.
local M = { default = 'zh_TW' }
local english = require('video-preview.locales.en')
local catalogs = {
  en = english,
  zh_TW = setmetatable(require('video-preview.locales.zh_TW'), { __index = english }),
}
local active = M.default

local function match(value)
  if type(value) ~= 'string' then return end
  local code = value:lower():gsub('[.@].*$', ''):gsub('%-', '_')
  if code == 'en' or code:match('^en_%a+$') then return 'en' end
  if code == 'zh_tw' or code == 'zh_hk' or code == 'zh_mo'
      or code == 'zh_hant' or code:match('^zh_hant_%a+$') then
    return 'zh_TW'
  end
end

function M.get(language)
  return catalogs[language or active]
end

function M.resolve(value, fallback)
  if value == nil then return fallback or M.default end
  if value == 'auto' then
    local locale = vim.v.lang
    if not locale or locale == '' or locale == 'C' or locale == 'POSIX' or locale:match('^C%.') then
      for _, key in ipairs({ 'LC_ALL', 'LC_MESSAGES', 'LANG' }) do
        local v = vim.env[key]
        if v and v ~= '' then
          locale = v
          break
        end
      end
    end
    return match(locale) or 'en'
  end
  local language = match(value)
  assert(language, M.get().invalid_language:format(tostring(value)))
  return language
end

-- Command descriptions are fixed strings in Neovim, so update them only
-- after setup has validated every option. Open players keep their catalog.
function M.activate(language)
  if active == language then return end
  active = language
  if M.on_change then M.on_change(M.get()) end
end

function M.check_type(msg, name, value, expected)
  assert(type(value) == expected, msg.invalid_type:format(name, expected, type(value)))
end

return M
