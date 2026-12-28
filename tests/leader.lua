-- nvim --clean -i NONE -l tests/leader.lua demo.mov
-- Send separate input events to a running editor. Feeding both keys in one
-- batch can pass even when a local <nowait> consumes a human's first key.
local movie = vim.fs.abspath(assert(arg[1], '請提供有聲影片'))
local child = vim.fn.jobstart({ vim.v.progpath, '--embed', '--headless', '--clean', '-i', 'NONE' }, { rpc = true })
assert(child > 0)
local function lua(code, ...)
  return vim.rpcrequest(child, 'nvim_exec_lua', code, { ... })
end
local function press(key)
  vim.rpcrequest(child, 'nvim_input', key)
  vim.wait(80)
end

local function run()
  lua([[
    vim.opt.runtimepath:prepend(vim.uv.cwd())
    vim.cmd.runtime('plugin/video-preview.lua')
    vim.api.nvim_ui_send = function() end
    local spawn = vim.uv.spawn
    vim.uv.spawn = function(exe, opts, finish)
      if exe == 'mpv' then table.insert(opts.args, 1, '--ao=null') end
      return spawn(exe, opts, finish)
    end
    video = require('video-preview')
    video.setup({ check_terminal = false, audio = { enabled = true, delay = 250 } })
    vim.o.timeout, vim.o.timeoutlen = true, 500
    function open(leader, path)
      video.stop_all()
      vim.g.mapleader, vim.g.maplocalleader = leader, 'h'
      hits = ''
      vim.keymap.set('n', '<leader>m', function() hits = hits .. 'G' end)
      local ok, b = video.open(path)
      assert(ok)
      assert(vim.wait(5000, function()
        local s = video.status(b)
        return s and s.audio.ready and s.position > 0.1
      end, 10))
      vim.keymap.set('n', '<localleader>m', function() hits = hits .. 'L' end, { buffer = b })
      assert(vim.fn.maparg('<leader>', 'n', false, true).nowait == 0)
      assert(vim.fn.maparg('m', 'n', false, true).nowait == 1)
    end
  ]])
  for _, leader in ipairs({ ' ', '\\' }) do
    lua('open(...)', leader, movie)
    press(leader)
    press('m')
    press('h')
    press('m')
    lua([[
      local s = video.status()
      assert(hits == 'GL' and not s.paused and not s.audio.muted and s.audio.delay == 250, hits)
    ]])
    press('i')
    press(leader)
    press('m')
    lua("assert(hits == 'GLG' and video.status().mode == 'clean')")
    press('f')
    press(leader)
    press('m')
    lua([[
      local s = video.status()
      assert(hits == 'GLGG' and s.fullscreen and not s.paused and not s.audio.muted and s.audio.delay == 250)
    ]])
    press('m')
    lua("assert(video.status().audio.muted)")
    press(leader)
    vim.wait(560)
    lua([[
      local s = video.status()
      if vim.g.mapleader == " " then assert(s.paused) else assert(s.audio.delay == 0) end
      assert(vim.o.timeout and vim.o.timeoutlen == 500)
    ]])
  end
  -- A short custom binding must wait for its longer sibling even when
  -- neither starts with a leader. Test the same pair in both buffers.
  lua([[
    video.stop_all()
    video.setup({ check_terminal = false, keymaps = { toggle = 'g', fullscreen = 'gf' } })
    local ok, b = video.open(...)
    assert(ok and vim.wait(5000, function() return video.status(b).position > 0.1 end))
    assert(vim.fn.maparg('g', 'n', false, true).nowait == 0)
  ]], movie)
  press('g')
  press('f')
  lua('assert(video.status().fullscreen and not video.status().paused)')
  press('g')
  vim.wait(560)
  lua('assert(video.status().fullscreen and video.status().paused)')
  press('g')
  press('f')
  lua('assert(not video.status().fullscreen and video.status().paused)')
  print('PASS separate g / gf, timeout and fullscreen')
end
local ok, err = pcall(run)
pcall(lua, 'if video then video.stop_all() end')
vim.fn.jobstop(child)
assert(ok, err)
print('PASS separate leader keys, localleader, plain mute, timeout fallback, clean and fullscreen')
