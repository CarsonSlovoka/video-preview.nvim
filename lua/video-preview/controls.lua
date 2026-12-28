-- Keep the help and buffer-local mappings in the same order and definition.
local api = vim.api
local M = {}
local screen = require('video-preview.screen')

local function decimal(text)
  if not (text:match('^%d+$') or text:match('^%d+%.%d+$')) then return end
  return tonumber(text)
end

function M.parse_time(value)
  if type(value) == 'number' then
    if value >= 0 and value < math.huge then return value end
    return
  end
  if type(value) ~= 'string' then return end
  local parts = vim.split(vim.trim(value), ':', { plain = true })
  local n = #parts
  if n > 3 then return end
  local sec = decimal(parts[n])
  if not sec or sec == math.huge or (n > 1 and sec >= 60) then return end
  local total = 0
  for i = 1, n - 1 do
    if not parts[i]:match('^%d+$') then return end
    local part = tonumber(parts[i])
    if i > 1 and part >= 60 then return end
    total = total * 60 + part
  end
  total = total * 60 + sec
  if total < math.huge then return total end
end

-- Coordinates are percentages of the available travel, rounded to 0.01%.
function M.coordinate(n)
  if type(n) == 'number' and n >= 0 and n <= 100 then return math.floor(n * 100 + 0.5) / 100 end
end

function M.parse_viewbox(value, limits)
  if type(value) == 'string' then
    local parts = vim.split(vim.trim(value), '%s+')
    if #parts ~= 2 and #parts ~= 3 then return end
    for i, part in ipairs(parts) do
      parts[i] = decimal(part)
      if not parts[i] then return end
    end
    value = { x = parts[1], y = parts[2], zoom = parts[3] }
  end
  if type(value) ~= 'table' then return end
  local x, y, z = M.coordinate(value.x), M.coordinate(value.y), value.zoom
  if not x or not y then return end
  if z ~= nil and (type(z) ~= 'number' or z % 1 ~= 0 or z < limits.min or z > limits.max) then return end
  return { x = x, y = y }, z
end

-- Scale from the original bounds, never from a previously rounded size.
function M.resolutions(width, height, max_width, max_height)
  local levels, base = {}, nil
  local lo = 16 / math.min(width, height)
  local hi = math.min((max_width or 7680) / width, (max_height or 4320) / height)
  -- Alternate powers of two with their 1.5x steps. Include a custom cap
  -- even when it falls between two standard levels.
  local scales, factor = {}, 0.5
  while factor < hi do
    scales[#scales + 1] = factor
    if 1.5 * factor < hi then scales[#scales + 1] = 1.5 * factor end
    factor = factor * 2
  end
  scales[#scales + 1] = hi
  for _, scale in ipairs(scales) do
    scale = math.max(lo, math.min(scale, hi))
    local w, h = math.floor(width * scale + 0.5), math.floor(height * scale + 0.5)
    local last = levels[#levels]
    if not last or last.width ~= w or last.height ~= h then
      levels[#levels + 1] = { width = w, height = h }
    end
    if w == width and h == height then base = #levels end
  end
  return levels, base
end

function M.close_help(s)
  local win = s.help
  s.help = nil
  if win and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
end

local labels = { ['<Space>'] = 'Space', ['<Esc>'] = 'Esc', ['<Bslash>'] = '\\', ['<lt>'] = '<' }

-- A local <nowait> on the first key would consume it before Neovim
-- could match a longer global mapping. Keep other player keys immediate.
-- 按下leader時，就取消nowait, 因為有可能使用者想要觸發自定的熱鍵, 除了leader外，就直接用nowait
local function map(buf, lhs, callback, desc)
  local key = vim.keycode(lhs)
  local prefix = vim.startswith(vim.keycode('<Leader>'), key)
      or vim.startswith(vim.keycode('<LocalLeader>'), key)
  vim.keymap.set('n', lhs, callback, {
    buffer = buf, silent = true, nowait = not prefix, desc = desc,
  })
end

local function help(s, actions)
  if s.help and api.nvim_win_is_valid(s.help) then return M.close_help(s) end
  screen.dismiss(s)
  local lines = {}
  local section
  for _, action in ipairs(actions) do
    local key, desc, kind = action[1], action[2], action[4]
    if not kind or (kind == '影片' and s.kind == 'video')
        or (kind == '音量' and s.audio) or (kind == '影音同步' and s.audio and s.kind == 'video') then
      local group = kind or '播放'
      if section ~= group then
        section = group
        lines[#lines + 1] = '  ' .. group
      end
      lines[#lines + 1] = ('    %-7s %s'):format(labels[key] or key, desc)
    end
  end
  local width = math.max(1, math.min(52, vim.o.columns - 4))
  local height = math.max(1, math.min(#lines, vim.o.lines - vim.o.cmdheight - 4))
  local b = api.nvim_create_buf(false, true)
  local bo = vim.bo[b]
  bo.bufhidden, bo.swapfile, bo.undofile, bo.undolevels = 'wipe', false, false, -1
  api.nvim_buf_set_lines(b, 0, -1, false, lines)
  bo.modifiable = false
  local win = api.nvim_open_win(b, true, {
    relative = 'editor',
    style = 'minimal',
    border = 'rounded',
    zindex = 100,
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    title = ' 快捷鍵 ',
    title_pos = 'center',
    footer = ' j/k 捲動  ? / Esc / q 關閉 ',
    footer_pos = 'center',
  })
  s.help = win
  vim.wo[win][0].signcolumn = 'no'
  vim.wo[win][0].scrolloff = 0
  local function dismiss()
    if s.help == win then M.close_help(s) end
  end
  map(b, '?', dismiss)
  map(b, 'q', dismiss)
  map(b, '<Esc>', dismiss)
  api.nvim_create_autocmd('WinLeave', { buffer = b, once = true, callback = vim.schedule_wrap(dismiss) })
end

function M.bind(s, video, target)
  local b = s.buf
  local actions = {}
  local function add(key, desc, fn, kind)
    actions[#actions + 1] = { key, desc, fn, kind }
  end
  add('?', '顯示快捷鍵', function() help(s, actions) end)
  add('<Space>', '暫停或繼續播放', function() video.toggle(b) end)
  add('h', ('倒退 %g 秒'):format(s.cfg.seek), function() video.seek(-s.cfg.seek, b) end)
  add('l', ('快進 %g 秒'):format(s.cfg.seek), function() video.seek(s.cfg.seek, b) end)
  add('t', '跳到指定時間（秒、分:秒、時:分:秒）', function() video.seek_to(nil, b) end)
  add('r', '從頭播放', function() video.restart(b) end)
  add('<Esc>', target and '退出全螢幕' or '隱藏播放器', function()
    if s.full then video.exit_fullscreen(b) else video.hide(b) end
  end)
  add('q', '停止並關閉播放器', function() video.stop(b) end)
  local step, alpha = s.cfg.zoom.step, s.cfg.alpha_step
  add('f', '進入或退出全螢幕', function() video.toggle_fullscreen(b) end, '影片')
  add('i', '顯示或隱藏播放資訊', function() video.toggle_info(b) end, '影片')
  add('<lt>', ('縮小畫面 %d 個百分點'):format(step), function() video.zoom(-step, b) end, '影片')
  add('>', ('放大畫面 %d 個百分點'):format(step), function() video.zoom(step, b) end, '影片')
  add('=', '還原為 100% 並置中', function() video.zoom(nil, b) end, '影片')
  local function direction(key, label, dx, dy)
    add(key, ('放大後向%s移動可視區 %g%%'):format(label, s.cfg.viewbox.step), function()
      local distance = s.cfg.viewbox.step * vim.v.count1
      video.pan(dx * distance, dy * distance, b)
    end, '影片')
  end
  direction('<Left>', '左', -1, 0)
  direction('<Right>', '右', 1, 0)
  direction('<Up>', '上', 0, -1)
  direction('<Down>', '下', 0, 1)
  add('<Home>', '可視區置中，保留縮放', function() video.viewbox({ x = 50, y = 50 }, b) end, '影片')
  add('J', '降低解碼解析度', function() video.quality(-1, b) end, '影片')
  add('K', '提高解碼解析度', function() video.quality(1, b) end, '影片')
  add('R', '還原初始解析度', function() video.quality(nil, b) end, '影片')
  add('a', ('降低不透明度 %d 個百分點'):format(alpha), function() video.alpha(-alpha, b) end, '影片')
  add('A', ('提高不透明度 %d 個百分點'):format(alpha), function() video.alpha(alpha, b) end, '影片')
  add('0', '還原初始不透明度', function() video.alpha(nil, b) end, '影片')
  add('m', '切換靜音', function() video.mute(b) end, '音量')
  local a = s.cfg.audio
  add('+', ('音量增加 %d 個百分點（最高 %d%%）'):format(a.volume_step, a.volume_max),
    function() video.volume(a.volume_step, b) end, '音量')
  add('-', ('音量減少 %d 個百分點（最低 %d%%）'):format(a.volume_step, a.volume_min),
    function() video.volume(-a.volume_step, b) end, '音量')
  add('[', '聲音提前 50 毫秒', function() video.offset(-50, b) end, '影音同步')
  add(']', '聲音延後 50 毫秒', function() video.offset(50, b) end, '影音同步')
  add('<Bslash>', '重設影音偏移', function() video.offset(nil, b) end, '影音同步')
  for _, action in ipairs(actions) do
    map(target or b, action[1], action[3], action[2])
  end
end

return M
