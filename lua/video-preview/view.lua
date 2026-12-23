local api = vim.api
local M = {}

local player = require('video-preview.player')
local clock = player.clock

local function geometry(s)
  local width = math.max(1, math.min(vim.o.columns - 4, math.floor(vim.o.columns * 0.84)))
  local height = math.max(1, math.min(vim.o.lines - vim.o.cmdheight - 4, math.floor(vim.o.lines * 0.8)))
  local opts = {
    relative = 'editor',
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    border = 'rounded',
    title = ' ' .. s.name .. ' ',
    title_pos = 'center',
  }
  return s.kind == 'audio' and player.layout(s, opts) or opts
end

function M.layout(s)
  if s.hidden then return end
  api.nvim_win_set_config(s.win, geometry(s))
  s.footer, s.layout = nil, nil
  M.status(s)
end

function M.status(s)
  if s.hidden then return end
  if s.kind == 'audio' then return player.render(s) end
  local state = s.kind == 'loading' and '讀取中' or s.ended and '結束' or s.paused and '暫停' or '播放'
  local text = (' %s  %s / %s '):format(state, clock(s.pos), clock(s.duration))
  if s.audio then
    local sound = s.muted and '靜音' or ('音量 %d%%'):format(s.volume)
    text = text .. (' %s  %+d ms '):format(sound, s.delay)
  elseif s.audio_error then
    text = text .. ' 無聲 · ' .. s.audio_error .. ' '
  end
  local keys = (' Space 暫停/繼續  h/l ±%g 秒  r 重播  Esc 隱藏  q 關閉 '):format(s.cfg.seek)
  local width = api.nvim_win_get_width(s.win)
  for _, hint in ipairs({ keys, ' Esc 隱藏  q 關閉 ' }) do
    if vim.fn.strdisplaywidth(text .. hint) <= width then
      text = text .. hint
      break
    end
  end
  if s.footer ~= text then
    api.nvim_win_set_config(s.win, { footer = text, footer_pos = 'center' })
    s.footer = text
  end
end

local function placement(s)
  local w, h = api.nvim_win_get_width(s.win), api.nvim_win_get_height(s.win)
  local ratio = s.aspect * s.cfg.cell_ratio
  local cols = math.max(1, math.min(w, math.floor(h * ratio + 0.5)))
  local rows = math.max(1, math.min(h, math.floor(w / ratio + 0.5)))
  -- nvim_win_get_position includes the border and starts at zero.
  local pos = api.nvim_win_get_position(s.win)
  return {
    row = pos[1] + 2 + math.floor((h - rows) / 2),
    col = pos[2] + 2 + math.floor((w - cols) / 2),
    width = cols,
    height = rows,
    zindex = 50,
  }
end

function M.show(s, frame)
  -- Keep only the latest frame so a paused or finished video can be restored.
  s.frame = frame
  if s.hidden then return end
  local previous = s.id
  s.aspect = frame.width / frame.height
  s.id = vim.ui.img.set(frame.png, placement(s))
  if previous then vim.ui.img.del(previous) end
end

local function clear_image(s)
  if s.id then pcall(vim.ui.img.del, s.id) end
  s.id, s.art_box = nil, nil
end

local function hide(s)
  if s.hidden then return end
  s.hidden = true
  -- Terminal images are positioned on the screen, independently of the float.
  clear_image(s)
  api.nvim_win_set_config(s.win, { hide = true })
end

local function restore(s)
  if not s.hidden or api.nvim_get_current_win() ~= s.win then return end
  s.hidden = false
  api.nvim_win_set_config(s.win, { hide = false })
  M.layout(s)
  if s.frame then M.show(s, s.frame) end
end

function M.focus(s)
  api.nvim_set_current_win(s.win)
  restore(s) -- Also handle :noautocmd and an already focused hidden window.
end

function M.leave(s)
  if api.nvim_get_current_win() == s.win then
    vim.cmd('wincmd p')
    if api.nvim_get_current_win() == s.win then vim.cmd('wincmd w') end
  end
  if api.nvim_get_current_win() ~= s.win then hide(s) end
end

function M.create(s, actions, close)
  s.buf = api.nvim_create_buf(false, true)
  local bo = vim.bo[s.buf]
  bo.undolevels = -1
  bo.bufhidden, bo.swapfile, bo.undofile, bo.modifiable = 'wipe', false, false, false
  local opts = geometry(s)
  opts.style, opts.noautocmd = 'minimal', true
  s.win = api.nvim_open_win(s.buf, true, opts)
  vim.wo[s.win].winfixbuf = true
  vim.wo[s.win].wrap = false
  vim.wo[s.win].scrolloff = 0
  vim.wo[s.win].sidescrolloff = 0
  s.group = api.nvim_create_augroup('VideoPreviewWindow', { clear = true })
  for key, spec in pairs(actions) do
    vim.keymap.set('n', key, spec[1], {
      buffer = s.buf, silent = true, nowait = true, desc = spec[2],
    })
  end
  api.nvim_create_autocmd('VimResized', {
    group = s.group,
    callback = function()
      M.layout(s)
      if s.kind == 'video' and s.id then vim.ui.img.set(s.id, placement(s)) end
    end,
  })
  api.nvim_create_autocmd('WinLeave', {
    group = s.group,
    buffer = s.buf,
    callback = function()
      if api.nvim_get_current_win() == s.win then hide(s) end
    end,
  })
  api.nvim_create_autocmd('WinEnter', {
    group = s.group, buffer = s.buf, callback = function() restore(s) end,
  })
  api.nvim_create_autocmd('BufWipeout', {
    group = s.group, buffer = s.buf, callback = function() close(true) end,
  })
  api.nvim_create_autocmd('WinClosed', {
    group = s.group, pattern = tostring(s.win), callback = function() close(true) end,
  })
  api.nvim_create_autocmd('VimLeavePre', {
    group = s.group, callback = function() close(true) end,
  })
  M.status(s)
end

function M.destroy(s, deferred)
  if s.group then api.nvim_del_augroup_by_id(s.group) end
  clear_image(s)
  s.frame, s.art = nil, nil
  local function cleanup()
    if s.win and api.nvim_win_is_valid(s.win) and api.nvim_win_get_buf(s.win) == s.buf then
      pcall(api.nvim_win_close, s.win, true)
    end
    if s.buf and api.nvim_buf_is_valid(s.buf) then
      pcall(api.nvim_buf_delete, s.buf, { force = true })
    end
  end
  if deferred then vim.schedule(cleanup) else cleanup() end
end

return M
