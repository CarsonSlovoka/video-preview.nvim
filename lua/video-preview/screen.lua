-- Presentation state is independent of the player's decoder and source buffer.
local api = vim.api
local player = require('video-preview.player')
local M = {}
local owners, overlays = {}, {}

function M.owner(buf)
  local s = owners[buf]
  if s and not s.closed then return s end
end

function M.is_overlay(win)
  return overlays[win] ~= nil
end

function M.mode(s)
  return s.full and 'fullscreen' or s.base_mode
end

function M.info(s)
  if s.full then return s.full.info end
  return s.base_mode == 'normal'
end

-- Use the buffer-specific window values, including the empty local override
-- for global-local options. Never change the defaults for the next file.
local bare = {
  number = false,
  relativenumber = false,
  cursorcolumn = false,
  cursorline = false,
  foldenable = false,
  foldcolumn = '0',
  colorcolumn = '',
  statuscolumn = '',
  signcolumn = 'no',
  list = false,
  wrap = false,
  spell = false,
  winbar = '',
  fillchars = 'eob: ',
}

local function apply(win, values)
  local wo = vim.wo[win][0]
  for key, value in pairs(values) do
    if wo[key] ~= value then wo[key] = value end
  end
end

function M.decorate(s, win)
  if s.full or s.kind == 'audio' then return end
  if s.base_mode == 'clean' then
    if not s.saved[win] then
      local saved, wo = {}, vim.wo[win][0]
      for k in pairs(bare) do saved[k] = wo[k] end
      s.saved[win] = saved
    end
    -- Clearing the local winbar falls back to a global one in normal windows.
    if vim.go.winbar ~= '' and api.nvim_win_get_config(win).relative == '' then
      apply(win, vim.tbl_extend('force', bare, { winbar = ' ' }))
    else
      apply(win, bare)
    end
  elseif s.saved[win] then
    apply(win, s.saved[win])
    s.saved[win] = nil
  end
end

function M.restore(s, win)
  if not s.saved[win] then return end
  if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == s.buf then
    apply(win, s.saved[win])
    s.saved[win] = nil
  end
end

local function scratch()
  local b = api.nvim_create_buf(false, true)
  local bo = vim.bo[b]
  bo.bufhidden, bo.swapfile, bo.undofile, bo.undolevels = 'wipe', false, false, -1
  bo.modifiable = false
  return b
end

local function dispose(p)
  if p.win and api.nvim_win_is_valid(p.win) and api.nvim_win_get_buf(p.win) == p.buf then
    pcall(api.nvim_win_close, p.win, true)
  end
  if api.nvim_buf_is_valid(p.buf) then pcall(api.nvim_buf_delete, p.buf, { force = true }) end
end

---@class VideoPreview.Fullscreen
---@field buf integer Scratch buffer for this fullscreen session
---@field origin integer Window that should regain focus
---@field tab integer Tab owning the temporary cmdheight
---@field win? integer
---@field info boolean
---@field departed? boolean
---@field cmdheight? integer Saved original value
---@field zoom? integer Saved zoom if preserve_zoom is false
---@field viewbox? {x:number, y:number}
---@field footer? string

---@class VideoPreview.Overlay
---@field buf integer
---@field parent integer Display window for the video
---@field text string
---@field win? integer
---@field timer? uv.uv_timer_t
---@field opts? table Last positioning options
---@field rendered? string

---@param s VideoPreview.Player
local function geometry(s)
  return {
    relative = 'editor',
    row = 0,
    col = 0,
    border = 'none',
    width = vim.o.columns,
    height = math.max(1, vim.o.lines - vim.o.cmdheight),
    zindex = s.cfg.fullscreen.zindex,
  }
end

function M.restore_cmdline(s)
  local f = s.full
  if not f or not f.cmdheight then return end
  if api.nvim_tabpage_is_valid(f.tab) and api.nvim_get_option_value('cmdheight', { tab = f.tab }) == 0 then
    api.nvim_set_option_value('cmdheight', f.cmdheight, { tab = f.tab })
  end
  f.cmdheight = nil
end

function M.leave(s)
  local f = s.full
  if not f then return end
  M.dismiss(s)
  M.restore_cmdline(s)
  local focused = api.nvim_get_current_win() == f.win
  owners[f.buf], s.full = nil, nil
  dispose(f)
  if focused and api.nvim_win_is_valid(f.origin) and api.nvim_win_get_buf(f.origin) == s.buf then
    api.nvim_set_current_win(f.origin)
  end
  return f.zoom, f.viewbox
end

function M.enter(s, bind)
  M.dismiss(s)
  local cfg = s.cfg.fullscreen
  local f = {
    buf = scratch(),
    origin = api.nvim_get_current_win(),
    tab = api.nvim_get_current_tabpage(),
    info = cfg.show_info
  }
  if not cfg.preserve_zoom then f.zoom, f.viewbox = s.zoom, s.viewbox end
  s.full, owners[f.buf] = f, s
  local ok, err = pcall(function()
    if cfg.hide_cmdline and vim.o.cmdheight > 0 then
      f.cmdheight = vim.o.cmdheight
      api.nvim_set_option_value('cmdheight', 0, { tab = f.tab })
    end
    vim.bo[f.buf].filetype = 'videopreview'
    bind(f.buf)
    local opts = geometry(s)
    opts.style = 'minimal'
    f.win = api.nvim_open_win(f.buf, true, opts)
    apply(f.win, bare)
    local group = 'VideoPreviewScreen' .. cfg.background:sub(2)
    api.nvim_set_hl(0, group, { fg = '#ffffff', bg = cfg.background, ctermbg = 0, ctermfg = 15 })
    local wo = vim.wo[f.win][0]
    wo.winblend, wo.winfixbuf = 0, true
    wo.winhighlight = 'Normal:' .. group .. ',NormalFloat:' .. group .. ',NormalNC:' .. group
  end)
  if not ok then
    M.leave(s)
    error(err)
  end
end

-- A new tab, :close, or moving into another split ends fullscreen. A transient
-- floating prompt (including help) must not end it.
function M.valid(s)
  local f = s.full
  if not f or f.departed or not f.win or not api.nvim_win_is_valid(f.win) or f.tab ~= api.nvim_get_current_tabpage()
      or api.nvim_win_get_buf(f.win) ~= f.buf or api.nvim_win_get_config(f.win).hide then
    return false
  end
  local win = api.nvim_get_current_win()
  return win == f.win or (api.nvim_win_get_config(win).relative ~= '' and
    api.nvim_get_current_buf() ~= s.buf and vim.bo.filetype ~= 'videopreview')
end

function M.resize(s)
  local f = s.full
  local opts, cfg = geometry(s), api.nvim_win_get_config(f.win)
  if cfg.width ~= opts.width or cfg.height ~= opts.height then api.nvim_win_set_config(f.win, opts) end
end

function M.dismiss(s)
  local p = s.osd
  if not p then return end
  s.osd = nil
  if p.timer and not p.timer:is_closing() then p.timer:close() end
  if p.win then overlays[p.win] = nil end
  dispose(p)
end

-- Kitty placements with positive z cover terminal text. While an OSD is
-- visible the view places its image just below text, without changing its box.
function M.place(s)
  local p = s.osd
  if not p then return end
  local v = s.views[p.parent]
  if not v or v.covered or v.width < 1 or v.height < 1 or
      (p.win and not api.nvim_win_is_valid(p.win)) then
    return M.dismiss(s)
  end
  local pos = s.cfg.osd.position
  local text = player.fit(p.text, v.width)
  local width = math.max(1, vim.fn.strdisplaywidth(text))
  local top = M.info(s) and v.height > 1 and 1 or 0
  local opts = {
    relative = 'editor',
    border = 'none',
    focusable = false,
    mouse = false,
    row = v.row - 1 + (pos:find('bottom') and v.height - 1 or top),
    col = v.col - 1 + (pos:find('right') and v.width - width or 0),
    height = 1,
    width = width,
    zindex = v.z + 1,
  }
  if text ~= p.rendered then
    vim.bo[p.buf].modifiable = true
    api.nvim_buf_set_lines(p.buf, 0, -1, false, { text })
    vim.bo[p.buf].modifiable = false
    p.rendered = text
  end
  if not p.win then
    p.win = api.nvim_open_win(p.buf, false, vim.tbl_extend('force', opts, { style = 'minimal', noautocmd = true }))
    overlays[p.win] = true
    api.nvim_set_hl(0, 'VideoPreviewOSD', { default = true, fg = '#ffdc66', bg = '#171717', bold = true })
    apply(p.win, {
      winblend = 0,
      winbar = '',
      signcolumn = 'no',
      wrap = false,
      winhighlight = 'Normal:VideoPreviewOSD,NormalFloat:VideoPreviewOSD,NormalNC:VideoPreviewOSD'
    })
  elseif not vim.deep_equal(p.opts, opts) then
    api.nvim_win_set_config(p.win, opts)
  end
  p.opts = opts
end

function M.flash(s, text, layout)
  local cfg = s.cfg.osd
  if s.kind ~= 'video' or s.closed or s.hidden or not cfg.enabled
      or (cfg.fullscreen_only and not s.full) then
    return
  end
  local win = api.nvim_get_current_win()
  if not s.views[win] then win = s.win end
  local v = s.views[win]
  if not v or v.covered then return end
  local p = s.osd or { buf = scratch() }
  s.osd, p.parent, p.text = p, win, ' ' .. text .. ' '
  if p.timer and not p.timer:is_closing() then p.timer:close() end
  local timer
  timer = vim.defer_fn(function()
    if s.osd ~= p or p.timer ~= timer then return end
    M.dismiss(s)
    layout(s)
  end, cfg.timeout)
  p.timer = timer
  layout(s)
end

return M
