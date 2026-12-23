-- Audio-only floating view. Keep the artwork outside the rows used by text.
local api = vim.api
local ns = api.nvim_create_namespace('video-preview-player')
local width = vim.fn.strdisplaywidth
local M = {}

function M.clock(t)
  if not t then return '--:--' end
  t = math.floor(math.max(0, t))
  if t >= 3600 then
    return ('%d:%02d:%02d'):format(math.floor(t / 3600), math.floor(t / 60) % 60, t % 60)
  end
  return ('%02d:%02d'):format(math.floor(t / 60), t % 60)
end

local function fit(text, max)
  if width(text) <= max then return text end
  local lo, hi = 0, vim.fn.strchars(text)
  while lo < hi do
    local mid = math.ceil((lo + hi) / 2)
    if width(vim.fn.strcharpart(text, 0, mid) .. '…') <= max then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return max >= width('…') and vim.fn.strcharpart(text, 0, lo) .. '…' or ''
end

function M.layout(s, opts)
  opts.width = math.min(72, opts.width)
  opts.height = math.min(s.art and 25 or 10, opts.height)
  opts.row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - opts.height - 2) / 2))
  opts.col = math.max(0, math.floor((vim.o.columns - opts.width - 2) / 2))
  opts.title = ' 音樂播放 '
  local help = (' Space 暫停/繼續  h/l ±%g 秒  r 重播  m 靜音  +/- 音量  Esc 隱藏  q 關閉 '):format(s.cfg.seek)
  opts.footer = width(help) <= opts.width and help or ' Space 暫停/繼續  Esc 隱藏  q 關閉 '
  opts.footer_pos = 'center'
  return opts
end

local function remove_art(s)
  if s.id then pcall(vim.ui.img.del, s.id) end
  s.id, s.art_box = nil, nil
end

local function artwork(s, w, h)
  if not s.art or h < 13 or w < 20 then
    remove_art(s)
    return 0
  end
  local ratio = s.art.width / s.art.height * s.cfg.cell_ratio
  local rows = math.max(1, math.min(h - 10, math.floor((w - 4) / ratio)))
  local cols = math.max(1, math.min(w - 4, math.floor(rows * ratio + 0.5)))
  local pos = api.nvim_win_get_position(s.win)
  local box = {
    row = pos[1] + 3,
    col = pos[2] + 2 + math.floor((w - cols) / 2),
    width = cols,
    height = rows,
    zindex = 50,
  }
  if not vim.deep_equal(box, s.art_box) then
    local ok, id = pcall(vim.ui.img.set, s.id or s.art.png, box)
    if not ok then
      remove_art(s)
      s.art = nil
      return 0
    end
    s.id, s.art_box = id, box
  end
  return rows
end

local function line(s, row, text, hl, split)
  if s.lines[row] == text and s.styles[row] == hl then return end
  s.lines[row], s.styles[row] = text, hl
  local i = row - 1
  local bo = vim.bo[s.buf]
  bo.modifiable = true
  api.nvim_buf_set_lines(s.buf, i, row, false, { text })
  bo.modifiable = false
  api.nvim_buf_clear_namespace(s.buf, ns, i, row)
  local function color(from, to, group)
    if to <= from then return end
    api.nvim_buf_set_extmark(s.buf, ns, i, from, { end_col = to, hl_group = group })
  end
  color(0, split or #text, hl)
  if split then color(split, #text, 'Comment') end
end

function M.render(s)
  local w, h = api.nvim_win_get_width(s.win), api.nvim_win_get_height(s.win)
  local art = artwork(s, w, h)
  local key = ('%d/%d/%d'):format(w, h, art)
  if s.layout ~= key then
    s.layout, s.lines, s.styles = key, {}, {}
    local empty = {}
    for i = 1, h do empty[i] = '' end
    api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
    vim.bo[s.buf].modifiable = true
    api.nvim_buf_set_lines(s.buf, 0, -1, false, empty)
    vim.bo[s.buf].modifiable = false
    api.nvim_win_set_cursor(s.win, { 1, 0 })
  end
  local available = math.max(1, w - 6)
  local function center(row, text, group)
    local short = fit(text, available)
    line(s, row, (' '):rep(math.floor((w - width(short)) / 2)) .. short, group)
  end
  local top = art > 0 and art + 3 or math.max(1, math.floor((h - 7) / 2) + 1)
  local title = s.tags.title or s.name
  local details = {}
  if s.tags.artist then details[#details + 1] = s.tags.artist end
  if s.tags.album then details[#details + 1] = s.tags.album end
  if h >= 4 then center(top, title, 'Title') end
  if h >= 6 then
    center(top + 1, #details > 0 and table.concat(details, '  ·  ') or s.details or '', 'Comment')
  end
  local state = s.ended and '已結束' or s.paused and '已暫停'
      or (s.audio and s.audio.loaded) and '播放中' or '準備中'
  local vol = s.muted and '靜音' or ('音量 %d%%'):format(s.volume)
  local ratio = s.duration and math.min(1, math.max(0, s.pos / s.duration))
  local percent = ratio and ('   %d%%'):format(math.floor(100 * ratio)) or ''
  local times = M.clock(s.pos) .. ' / ' .. M.clock(s.duration) .. percent
  local bottom = math.min(h, top + 6)
  if h >= 3 then
    local full, empty = '━', '─'
    if width(full) ~= 1 or width(empty) ~= 1 then full, empty = '=', '-' end
    local n = ratio and math.floor(available * ratio) or 0
    local prefix = (' '):rep(math.floor((w - available) / 2)) .. full:rep(n)
    line(s, bottom - 2, prefix .. empty:rep(available - n), 'Special', #prefix)
  end
  if h >= 2 then center(bottom - 1, times, 'NormalFloat') end
  center(bottom, state .. '    ' .. vol, s.paused and 'DiagnosticWarn' or 'DiagnosticOk')
end

return M
