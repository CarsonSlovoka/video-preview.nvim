-- Audio-only buffer. Keep the artwork outside the rows used by text.
local keymaps = require('video-preview.keymaps')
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

function M.fit(text, max)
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

function M.render(s, w, h, art)
  local key = ('%d/%d/%d'):format(w, h, art)
  if s.layout ~= key then
    s.layout, s.lines, s.styles = key, {}, {}
    local empty = {}
    for i = 1, h do empty[i] = '' end
    api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
    vim.bo[s.buf].modifiable = true
    api.nvim_buf_set_lines(s.buf, 0, -1, false, empty)
    vim.bo[s.buf].modifiable = false
    for win in pairs(s.views) do api.nvim_win_set_cursor(win, { 1, 0 }) end
  end
  local available = math.max(1, w - 6)
  local function center(row, text, group)
    local short = M.fit(text, available)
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
  local msg = s.msg
  local state = s.ended and msg.audio_ended or s.paused and msg.audio_paused
      or (s.audio and s.audio.loaded) and msg.audio_playing or msg.audio_loading
  if s.net and s.net.state and not s.paused then state = msg['net_' .. s.net.state] end
  local live = s.net and s.net.live
  if live then
    state = msg.live_label .. '  ' .. state
  else
    state = state .. ('  %g×'):format(s.tempo.rate)
  end
  local vol = s.muted and msg.muted or msg.volume:format(s.volume)
  local ratio = s.duration and math.min(1, math.max(0, s.pos / s.duration))
  local percent = ratio and ('   %d%%'):format(math.floor(100 * ratio)) or ''
  local times = live and M.clock(s.pos) or M.clock(s.pos) .. ' / ' .. M.clock(s.duration) .. percent
  local bottom = math.min(h, top + 6)
  if h >= 3 and live then
    center(bottom - 2, msg.live_edge, 'Special')
  elseif h >= 3 then
    local full, empty = '━', '─'
    if width(full) ~= 1 or width(empty) ~= 1 then full, empty = '=', '-' end
    local n = ratio and math.floor(available * ratio) or 0
    local prefix = (' '):rep(math.floor((w - available) / 2)) .. full:rep(n)
    line(s, bottom - 2, prefix .. empty:rep(available - n), 'Special', #prefix)
  end
  if h >= 2 then center(bottom - 1, times, 'NormalFloat') end
  center(bottom, state .. '    ' .. vol, s.paused and 'DiagnosticWarn' or 'DiagnosticOk')
  if bottom < h and w >= 28 then
    local action = live and { 'restart', msg.live_edge } or { 'seek_to', msg.hint_seek }
    local hints = keymaps.hints(s.maps, { action, { 'help', msg.shortcuts } }, '  ·  ')
    if hints ~= '' then center(bottom + 1, hints, 'Comment') end
  end
end

return M
