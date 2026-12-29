-- Resolve options without installing any maps. The resulting bindings belong
-- to one player and are shared by its normal, clean and fullscreen views.
local i18n = require('video-preview.i18n')
local M = {}

---@class VideoPreview.Binding
---@field lhs string Original key notation after expanding leaders
---@field code string Normalized key sequence for collision detection
---@field label string Display form
---@field nowait boolean

---@class VideoPreview.Action
---@field keys VideoPreview.Binding[]
---@field label string Human-readable list of aliases

local defaults = {
  help = '?',
  toggle = '<Space>',
  seek_backward = 'h',
  seek_forward = 'l',
  speed_down = ',',
  speed_up = '.',
  speed_reset = '<BS>',
  speed = 's',
  seek_to = 't',
  restart = 'r',
  escape = '<Esc>',
  stop = 'q',
  fullscreen = 'f',
  toggle_info = 'i',
  zoom_out = '<lt>',
  zoom_in = '>',
  zoom_reset = '=',
  pan_left = '<Left>',
  pan_right = '<Right>',
  pan_up = '<Up>',
  pan_down = '<Down>',
  pan_reset = '<Home>',
  quality_down = 'J',
  quality_up = 'K',
  quality_reset = 'R',
  source_quality = 'S',
  alpha_down = 'a',
  alpha_up = 'A',
  alpha_reset = '0',
  mute = 'm',
  volume_up = '+',
  volume_down = '-',
  offset_backward = '[',
  offset_forward = ']',
  offset_reset = '<Bslash>',
}

local actions = vim.tbl_keys(defaults)
table.sort(actions)
local labels = { ['<Space>'] = 'Space', ['<Esc>'] = 'Esc', ['<Bslash>'] = '\\', ['<lt>'] = '<' }

local function binding(name, lhs, msg)
  local path = 'video-preview.keymaps.' .. name
  assert(type(lhs) == 'string' and lhs ~= '' and not lhs:find('[%z\r\n]'),
    msg.invalid_lhs:format(path))
  -- Freeze only leader tokens. Keep e.g. <C-I> intact for terminals that
  -- distinguish it from Tab. Use normalized keycodes for collision checks.
  lhs = lhs:gsub('<%a+>', function(token)
    local t = token:lower()
    if t == '<leader>' or t == '<localleader>' then
      return vim.fn.keytrans(vim.keycode(token))
    end
  end)
  local code = vim.keycode(lhs)
  assert(#code > 0 and #code <= 50, msg.long_lhs:format(path))
  local display = vim.fn.keytrans(code)
  -- Preserve the spelling of explicit keys such as <C-i> in the guide.
  local label = not lhs:find('[%s%c]') and lhs or display
  return { lhs = lhs, code = code, label = labels[display] or label }
end

---@return table<string,VideoPreview.Action>
function M.resolve(cfg)
  local msg = i18n.get(cfg.language)
  i18n.check_type(msg, 'default_keymaps', cfg.default_keymaps, 'boolean')
  local opts = cfg.keymaps
  if opts == false then return {} end
  i18n.check_type(msg, 'keymaps', opts, 'table')
  for name in pairs(opts) do
    assert(defaults[name], msg.unknown_keymap:format(tostring(name)))
  end

  local result, used = {}, {}
  -- Apply all replacements before checking for conflicts so swaps work.
  for _, name in ipairs(actions) do
    local value = opts[name]
    if value == nil and cfg.default_keymaps then value = defaults[name] end
    if value ~= false and value ~= nil then
      if type(value) == 'string' then value = { value } end
      assert(type(value) == 'table' and vim.islist(value) and #value > 0,
        msg.invalid_keys:format(name))
      local keys, names = {}, {}
      for i, lhs in ipairs(value) do
        local key = binding(name, lhs, msg)
        local other = used[key.code]
        if other then
          error(msg.duplicate_keys:format(key.label, other.name, name))
        end
        used[key.code] = { name = name, key = key }
        keys[i], names[i] = key, key.label
      end
      result[name] = { keys = keys, label = table.concat(names, msg.separator) }
    end
  end

  -- A complete local <nowait> mapping can preempt a longer mapping when
  -- the keys arrive separately. Leave prefix resolution to Neovim.
  local leader, localleader = vim.keycode('<Leader>'), vim.keycode('<LocalLeader>')
  -- In sorted order a prefix is immediately followed by an extension.
  local codes = vim.tbl_keys(used)
  table.sort(codes)
  for i, code in ipairs(codes) do
    local next_code = codes[i + 1]
    local wait = vim.startswith(leader, code) or vim.startswith(localleader, code)
        or vim.startswith(code, leader) or vim.startswith(code, localleader)
        or (next_code and vim.startswith(next_code, code))
    used[code].key.nowait = not wait
  end
  return result
end

function M.bind(maps, buf, name, callback, desc)
  if not maps[name] then return end
  for _, key in ipairs(maps[name].keys) do
    vim.keymap.set('n', key.lhs, callback, {
      buffer = buf, silent = true, nowait = key.nowait, desc = desc,
    })
  end
end

-- Compact UI hints use the first alias. Help lists every alias.
function M.hints(maps, items, separator)
  local parts = {}
  for _, item in ipairs(items) do
    local action = maps[item[1]]
    if action then
      local label = action.keys[1].label
      parts[#parts + 1] = item[2] and label .. ' ' .. item[2] or label
    end
  end
  return table.concat(parts, separator or '  ')
end

return M
