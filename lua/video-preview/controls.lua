-- Keep the help and buffer-local mappings in the same order and definition.
local keymaps = require('video-preview.keymaps')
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

local dismiss_actions = { 'help', 'escape', 'stop' }

local function help(s, actions)
  if s.help and api.nvim_win_is_valid(s.help) then return M.close_help(s) end
  screen.dismiss(s)
  local lines, longest = {}, 0
  local msg = s.msg
  local close_keys, scroll = {}, msg.scroll .. '  '
  for _, name in ipairs(dismiss_actions) do
    local action = s.maps[name]
    if action then
      close_keys[#close_keys + 1] = action.keys[1].label
      for _, key in ipairs(action.keys) do
        if key.code == 'j' or key.code == 'k' then scroll = '' end
      end
    end
  end
  local footer = ' ' .. scroll .. table.concat(close_keys, ' / ') .. ' ' .. msg.hint_close .. ' '
  local section
  for _, action in ipairs(actions) do
    local key, desc, kind = action[1], action[2], action[3]
    if s.net and s.net.live then
      local name = action[4]
      if name:match('^seek_') or name:match('^speed') or kind == 'sync' then
        kind = 'unused'
      elseif name == 'restart' then
        desc = msg.live_edge
      elseif name == 'toggle' then
        desc = msg.live_toggle
      end
    end
    if kind == 'source' and s.kind == 'video' and s.net and s.net.resolved.catalog
        and s.net.resolved.video.height then
      kind = 'video'
    end
    if not kind or (kind == 'video' and s.kind == 'video')
        or (kind == 'volume' and s.audio) or (kind == 'sync' and s.audio and s.kind == 'video') then
      local group = kind or 'playback'
      if section ~= group then
        section = group
        lines[#lines + 1] = '  ' .. msg['group_' .. group]
      end
      local pad = (' '):rep(math.max(1, 8 - vim.fn.strdisplaywidth(key)))
      local line = '    ' .. key .. pad .. desc
      lines[#lines + 1] = line
      longest = math.max(longest, vim.fn.strdisplaywidth(line))
    end
  end
  local width = math.max(1, math.min(math.max(52, longest, vim.fn.strdisplaywidth(footer)), vim.o.columns - 4))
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
    title = ' ' .. msg.shortcuts .. ' ',
    title_pos = 'center',
    footer = footer,
    footer_pos = 'center',
  })
  s.help = win
  vim.wo[win][0].signcolumn = 'no'
  vim.wo[win][0].scrolloff = 0
  vim.wo[win][0].wrap = true
  local function dismiss()
    if s.help == win then M.close_help(s) end
  end
  for _, name in ipairs(dismiss_actions) do
    keymaps.bind(s.maps, b, name, dismiss, msg.dismiss)
  end
  api.nvim_create_autocmd('WinLeave', { buffer = b, once = true, callback = vim.schedule_wrap(dismiss) })
end

function M.bind(s, video, target)
  local b, msg = s.buf, s.msg
  local actions = {}
  local function add(name, desc, fn, kind)
    local action = s.maps[name]
    if not action then return end
    actions[#actions + 1] = { action.label, desc, kind, name }
    keymaps.bind(s.maps, target or b, name, fn, desc)
  end
  add('help', msg.key_help, function() help(s, actions) end)
  add('toggle', msg.key_toggle, function() video.toggle(b) end)
  add('seek_backward', msg.key_seek_backward:format(s.cfg.seek), function() video.seek(-s.cfg.seek, b) end)
  add('seek_forward', msg.key_seek_forward:format(s.cfg.seek), function() video.seek(s.cfg.seek, b) end)
  add('seek_to', msg.key_seek_to, function() video.seek_to(nil, b) end)
  local rate = s.cfg.speed
  local function adjust(direction)
    local value = s.tempo.rate + direction * rate.step * vim.v.count1
    video.speed(math.max(rate.min, math.min(rate.max, value)), b)
  end
  add('speed_down', msg.key_speed_down:format(rate.step), function() adjust(-1) end)
  add('speed_up', msg.key_speed_up:format(rate.step), function() adjust(1) end)
  add('speed_reset', msg.key_speed_reset, function() video.speed(1, b) end)
  add('speed', msg.key_speed, function() video.speed(nil, b) end)
  add('restart', msg.key_restart, function() video.restart(b) end)
  add('escape', target and msg.key_exit or msg.key_hide, function()
    if s.full then video.exit_fullscreen(b) else video.hide(b) end
  end)
  add('stop', msg.key_stop, function() video.stop(b) end)
  local step, alpha = s.cfg.zoom.step, s.cfg.alpha_step
  add('fullscreen', msg.key_fullscreen, function() video.toggle_fullscreen(b) end, 'video')
  add('toggle_info', msg.key_toggle_info, function() video.toggle_info(b) end, 'video')
  add('zoom_out', msg.key_zoom_out:format(step), function() video.zoom(-step, b) end, 'video')
  add('zoom_in', msg.key_zoom_in:format(step), function() video.zoom(step, b) end, 'video')
  add('zoom_reset', msg.key_zoom_reset, function() video.zoom(nil, b) end, 'video')
  local function direction(name, dx, dy)
    add(name, msg['key_' .. name]:format(s.cfg.viewbox.step), function()
      local distance = s.cfg.viewbox.step * vim.v.count1
      video.pan(dx * distance, dy * distance, b)
    end, 'video')
  end
  direction('pan_left', -1, 0)
  direction('pan_right', 1, 0)
  direction('pan_up', 0, -1)
  direction('pan_down', 0, 1)
  add('pan_reset', msg.key_pan_reset, function() video.viewbox({ x = 50, y = 50 }, b) end, 'video')
  add('quality_down', msg.key_quality_down, function() video.quality(-1, b) end, 'video')
  add('quality_up', msg.key_quality_up, function() video.quality(1, b) end, 'video')
  add('quality_reset', msg.key_quality_reset, function() video.quality(nil, b) end, 'video')
  if s.net and not s.force_audio then
    add('source_quality', msg.key_source_quality, function() video.source_quality(nil, b) end, 'source')
  end
  add('alpha_down', msg.key_alpha_down:format(alpha), function() video.alpha(-alpha, b) end, 'video')
  add('alpha_up', msg.key_alpha_up:format(alpha), function() video.alpha(alpha, b) end, 'video')
  add('alpha_reset', msg.key_alpha_reset, function() video.alpha(nil, b) end, 'video')
  add('mute', msg.key_mute, function() video.mute(b) end, 'volume')
  local a = s.cfg.audio
  add('volume_up', msg.key_volume_up:format(a.volume_step, a.volume_max),
    function() video.volume(a.volume_step, b) end, 'volume')
  add('volume_down', msg.key_volume_down:format(a.volume_step, a.volume_min),
    function() video.volume(-a.volume_step, b) end, 'volume')
  add('offset_backward', msg.key_offset_backward, function() video.offset(-50, b) end, 'sync')
  add('offset_forward', msg.key_offset_forward, function() video.offset(50, b) end, 'sync')
  add('offset_reset', msg.key_offset_reset, function() video.offset(nil, b) end, 'sync')
end

return M
