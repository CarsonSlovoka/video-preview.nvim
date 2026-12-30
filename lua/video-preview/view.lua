-- A player owns a listed buffer. Windows are replaceable views of that buffer.
local keymaps = require('video-preview.keymaps')
local api = vim.api
local player = require('video-preview.player')
local screen = require('video-preview.screen')
local M = {}

---@class VideoPreview.View
---@field id? integer Kitty placement owned by this window
---@field box? table Last placement geometry passed to vim.ui.img
---@field covered? boolean A higher floating window overlaps this view
---@field row? integer
---@field col? integer
---@field width? integer
---@field height? integer
---@field z? integer

---@param s VideoPreview.Player
local function geometry(s)
  local msg = s.msg
  local music = s.kind == 'audio'
  local clean = not music and s.base_mode == 'clean'
  local w = math.max(1, math.min(vim.o.columns - 4, math.floor(vim.o.columns * 0.84)))
  local h = math.max(1, math.min(vim.o.lines - vim.o.cmdheight - 4, math.floor(vim.o.lines * 0.8)))
  if music then w, h = math.min(w, 72), math.min(h, s.art and 25 or 10) end
  local hints = clean and '' or keymaps.hints(s.maps, {
    { 'toggle', msg.hint_toggle }, { 'seek_to', msg.hint_seek }, { 'help', msg.shortcuts },
    { 'escape', msg.hint_hide }, { 'stop', msg.hint_close },
  })
  return {
    relative = 'editor',
    width = w,
    height = h,
    border = 'rounded',
    row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - h - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - w - 2) / 2)),
    title = clean and '' or ' ' .. s.name .. ' ',
    title_pos = 'center',
    footer = hints == '' and '' or ' ' .. hints .. ' ',
    footer_pos = 'center',
  }
end

function M.open(s, mode)
  if mode == 'float' then
    local opts = geometry(s)
    opts.style = 'minimal'
    s.float = api.nvim_open_win(s.buf, true, opts)
  elseif mode == 'tab' then
    vim.cmd('tab sbuffer ' .. s.buf)
  elseif mode == 'vsplit' or mode == 'split' then
    vim.cmd((mode == 'vsplit' and 'vertical ' or 'horizontal ') .. 'sbuffer ' .. s.buf)
  elseif vim.wo.winfixbuf or api.nvim_win_get_config(0).relative ~= ''
      or (vim.bo.modified and not vim.o.hidden and vim.bo.bufhidden == '') then
    vim.cmd('sbuffer ' .. s.buf)
  else
    vim.cmd('buffer ' .. s.buf)
  end
end

function M.focus(s)
  if s.full and api.nvim_win_is_valid(s.full.win) then return api.nvim_set_current_win(s.full.win) end
  local wins = vim.fn.win_findbuf(s.buf)
  local win = s.win or wins[1]
  if win and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == s.buf then
    api.nvim_set_current_win(win)
  else
    M.open(s, s.display)
  end
end

-- Hide without closing an editing split. Do not replace it with another player
-- unless the user explicitly switches buffers.
function M.hide(s, players)
  s.hiding = true
  local ok, err = pcall(function()
    for _, win in ipairs(vim.fn.win_findbuf(s.buf)) do
      if api.nvim_win_get_config(win).relative ~= '' then
        api.nvim_win_close(win, true)
      else
        api.nvim_win_call(win, function()
          local alt = vim.fn.bufnr('#')
          if players[alt] or vim.fn.buflisted(alt) == 0 or not api.nvim_buf_is_loaded(alt) then
            alt = nil
            for _, b in ipairs(api.nvim_list_bufs()) do
              if not players[b] and vim.fn.buflisted(b) == 1 and api.nvim_buf_is_loaded(b) then
                alt = b
                break
              end
            end
          end
          api.nvim_win_set_buf(win, alt or api.nvim_create_buf(true, false))
        end)
      end
    end
  end)
  s.hiding = false
  if not ok then error(err) end
end

local function clear(v)
  if v.id then pcall(vim.ui.img.del, v.id) end
  v.id, v.box = nil, nil
end

local function draw(s, v, frame, top, rows, fresh)
  if v.covered or not frame or rows <= 0 or v.width <= 0 then return clear(v) end
  local ratio = frame.width / frame.height * s.cfg.cell_ratio
  local w = math.max(1, math.min(v.width, math.floor(rows * ratio + 0.5)))
  local h = math.max(1, math.min(rows, math.floor(v.width / ratio + 0.5)))
  if s.kind == 'video' and s.zoom < 100 then
    w = math.max(1, math.floor(w * s.zoom / 100 + 0.5))
    h = math.max(1, math.floor(h * s.zoom / 100 + 0.5))
  end
  local beneath = (s.osd and s.osd.parent == v.win) or (s.full and s.input)
  local box = {
    row = v.row + top + math.floor((rows - h) / 2),
    col = v.col + math.floor((v.width - w) / 2),
    width = w,
    height = h,
    zindex = beneath and -1 or v.z,
  }
  if not fresh and v.id and vim.deep_equal(v.box, box) then return end
  local old = v.id
  local id = vim.ui.img.set((not fresh and old) or frame.png, box)
  v.id, v.box = id, box
  if old and old ~= id then vim.ui.img.del(old) end
end

local function video_frame(s, v, frame, fresh)
  local top = screen.info(s) and 1 or 0
  draw(s, v, frame, top, v.height - top, fresh)
end

function M.show(s, frame)
  s.frame = frame
  for _, v in pairs(s.views) do video_frame(s, v, frame, true) end
end

local function write_info(s, text)
  local target = s.full or s
  if target.footer == text or not api.nvim_buf_is_valid(target.buf) then return end
  vim.bo[target.buf].modifiable = true
  api.nvim_buf_set_lines(target.buf, 0, -1, false, { text })
  vim.bo[target.buf].modifiable = false
  target.footer = text
end

function M.status(s)
  if s.hidden or s.closed then return end
  if s.kind == 'audio' then return player.render(s, s.width, s.height, s.art_rows) end
  if not screen.info(s) then return write_info(s, '') end
  local msg = s.msg
  local state = s.kind == 'loading' and msg.loading or s.ended and msg.ended or s.paused and msg.pause or msg.play
  if s.net and s.net.state then state = msg['net_' .. s.net.state] end
  local text
  if s.net and s.net.live then
    text = ('%s  %s  %s'):format(msg.live_label, state, player.clock(s.pos))
  else
    text = ('%s  %s / %s  %g×'):format(state, player.clock(s.pos), player.clock(s.duration), s.tempo.rate)
  end
  if s.kind == 'video' then
    local input = s.net and s.net.resolved.video
    if input and input.height then text = text .. ('  %dp'):format(input.height) end
    text = text .. ('  %d%%  %d×%d  α%d%%'):format(s.zoom, s.cfg.width, s.cfg.height, s.alpha)
    if s.zoom > 100 then
      text = text .. ('  XY %g,%g'):format(s.viewbox.x, s.viewbox.y)
    end
  end
  if s.audio then
    local sound = s.muted and msg.muted or msg.volume:format(s.volume)
    text = text .. '  ' .. sound
    if not (s.net and s.net.live) then text = text .. ('  %+d ms'):format(s.delay) end
  elseif s.audio_error then
    text = text .. '  ' .. msg.silent_error:format(s.audio_error)
  end
  if s.maps.help then text = text .. '  ' .. s.maps.help.keys[1].label .. ' ' .. msg.shortcuts end
  text = player.fit(text .. '  ' .. s.name, math.max(1, s.width - 1))
  write_info(s, text)
end

-- A buffer may be visible in multiple splits. Text is shared, but each window
-- needs a separate terminal image at its absolute screen coordinates.
function M.layout(s, force)
  if s.closed or s.hidden then return end
  local buf = (s.full or s).buf
  local w, h = math.huge, math.huge
  for win, v in pairs(s.views) do
    if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then return end
    screen.decorate(s, win)
    if win == s.float then
      local opts = geometry(s)
      if not vim.deep_equal(opts, s.geometry) then
        api.nvim_win_set_config(win, opts)
        s.geometry = opts
      end
    end
    if vim.bo[s.buf].filetype == 'videopreview' and vim.wo[win][0].signcolumn ~= 'no' then
      vim.wo[win][0].signcolumn = 'no'
    end
    local info = vim.fn.getwininfo(win)[1]
    local cfg = api.nvim_win_get_config(win)
    local border = cfg.relative ~= '' and cfg.border and cfg.border ~= 'none' and 1 or 0
    v.row, v.col = info.winrow + info.winbar + border, info.wincol + info.textoff + border
    v.width, v.height, v.z = math.max(0, info.width - info.textoff), info.height, cfg.zindex or 1
    w, h = math.min(w, v.width), math.min(h, v.height)
  end
  screen.place(s)
  s.width, s.height = math.max(1, w), math.max(1, h)
  local rows = 0
  if s.art and h >= 13 and w >= 20 then
    local ratio = s.art.width / s.art.height * s.cfg.cell_ratio
    rows = math.max(1, math.min(h - 10, math.floor((w - 4) / ratio)))
  end
  for _, v in pairs(s.views) do
    if s.kind == 'audio' then
      if not pcall(draw, s, v, s.art, 1, rows, false) then clear(v) end
    elseif s.frame then
      if force then v.box = nil end
      video_frame(s, v, s.frame, false)
    elseif v.covered then
      clear(v)
    end
  end
  s.art_rows = rows
  M.status(s)
end

function M.sync(s, visible, transition, force)
  for win, v in pairs(s.views) do
    if visible[win] == nil then
      clear(v)
      s.views[win] = nil
    end
  end
  for win, covered in pairs(visible) do
    s.views[win] = s.views[win] or { win = win }
    s.views[win].covered = covered
  end
  local current = api.nvim_get_current_win()
  s.win = visible[current] ~= nil and current or next(visible)
  local hidden = not s.win
  local changed = s.hidden ~= hidden
  s.hidden = hidden
  if hidden then screen.dismiss(s) end
  if changed then transition(s) end
  M.layout(s, force)
end

function M.create(s)
  local bo = vim.bo[s.buf]
  bo.undolevels = -1
  bo.bufhidden, bo.swapfile, bo.undofile, bo.modifiable = 'hide', false, false, false
  local prefix = s.force_audio and 'audio-preview' or 'video-preview'
  s.uri = ('%s://%d/%s'):format(prefix, s.buf, s.name)
  api.nvim_buf_set_name(s.buf, s.uri)
  bo.filetype = 'videopreview'
  M.open(s, s.display)
end

function M.destroy(s, deferred)
  for _, v in pairs(s.views) do clear(v) end
  s.views, s.frame, s.art = {}, nil, nil
  local function cleanup()
    screen.dismiss(s)
    screen.leave(s)
    for win in pairs(s.saved) do screen.restore(s, win) end
    -- :bd can reset buftype and leave the old URI unlisted. Remove only
    -- this player's entry and never a buffer repurposed by another plugin.
    if api.nvim_buf_is_valid(s.buf) and (api.nvim_buf_get_name(s.buf) == s.uri
          or (s.creating and vim.bo[s.buf].buftype == 'nofile')) then
      pcall(api.nvim_buf_delete, s.buf, { force = true })
    end
  end
  if deferred then vim.schedule(cleanup) else cleanup() end
end

return M
