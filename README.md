# video-preview.nvim

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

在 Neovim 的浮動視窗中預覽本機影片，按空白鍵暫停，再用 h 或 l 找到想看的片段

預設以每秒 15 張影格播放，畫面等比例縮放到 640 × 360 像素以內，直式影片也會保留原本的方向

只播放畫面，沒有聲音，也不會修改原始影片

## 使用環境

- Neovim 0.13 以上，需要內建的 vim.ui.img
- 支援 Kitty Graphics Protocol 的終端機，例如 Ghostty 或 kitty
- FFmpeg，需要能解碼原始影片並輸出 PNG
- 可選用 ffprobe 取得影片長度，方便顯示總時間及限制快進位置

在 macOS 上可以透過 Homebrew 安裝 FFmpeg

```sh
brew install ffmpeg
```

## 安裝

使用 Neovim 內建的套件目錄即可，不需要額外的插件管理器

在下載 ZIP 的目錄執行以下指令，適用於使用預設資料目錄的 macOS 和 Linux

```sh
dest="${XDG_DATA_HOME:-$HOME/.local/share}/${NVIM_APPNAME:-nvim}/site/pack/local/start"
mkdir -p "$dest"
unzip video-preview.nvim.zip -d "$dest"
```

重新啟動 Neovim 就能使用，不需要呼叫 setup

如果你使用自訂資料目錄，可以在 Neovim 查詢實際安裝位置

```vim
:lua print(vim.fn.stdpath('data') .. '/site/pack/local/start')
```

## 開啟影片

```vim
:VideoPreview ~/Movies/demo.mov
:VideoPreview ./clips/demo.mp4
:VideoPreview ~/Movies/旅行\ 紀錄.mov
:VideoPreviewStop
```

輸入路徑時可按 Tab 補全，省略路徑時使用目前緩衝區所對應的檔案

建議直接傳入影片路徑，這樣 Neovim 不必先把整部影片當成文字檔開啟

每次只開啟一個預覽，開啟另一部影片會關閉上一個預覽

## 快捷鍵

以下按鍵只在預覽視窗的普通模式生效

- **Space**　暫停或繼續播放
- **h**　倒退 5 秒
- **l**　快進 5 秒
- **r**　從頭重新播放
- **q**　關閉預覽並停止解碼

暫停時按 h 或 l 只會擷取目標位置的一張影格，畫面仍維持暫停

播放結束時保留最後一張畫面，按 Space 或 r 從頭播放

離開預覽視窗會自動停止，調整終端機大小則會重新置中

## 自訂設定

以下是預設值，只要填入想修改的項目

```lua
require('video-preview').setup({
  ffmpeg = 'ffmpeg',
  ffprobe = 'ffprobe',
  fps = 15,
  width = 640,
  height = 360,
  seek = 5,
  cell_ratio = 2,
  check_terminal = true,
})
```

- `ffmpeg` 和 `ffprobe` 可填入執行檔的完整路徑，例如 /opt/homebrew/bin/ffmpeg
- `ffprobe = false` 可停用長度偵測，此時無法預先限制快進位置
- `fps` 是每秒預覽影格數，可指定 1 至 60 的整數
- `width` 和 `height` 是解碼輸出的像素上限，各可指定 16 至 3840 的整數
- `seek` 是每次快進或倒退的秒數，可指定 0.01 至 86400 秒
- `cell_ratio` 是終端機單一字格的高度除以寬度，可指定 0.25 至 8
- `check_terminal` 控制開啟前是否檢查終端機的圖形支援

如果畫面看起來太寬，請調低 cell_ratio，畫面太窄則調高

如果播放不夠流暢，可以先試試較低的解析度和影格率

```lua
require('video-preview').setup({ width = 480, height = 270, fps = 10 })
```

## 從 Lua 呼叫

下例將普通模式的 `<leader>vp` 設為預覽游標下的檔案，插件本身不會新增全域快捷鍵

```lua
vim.keymap.set('n', '<leader>vp', function()
  local path = vim.fn.expand('<cfile>')
  if path ~= '' then
    require('video-preview').open(path)
  end
end, { desc = '預覽游標下的影片' })
```

相對路徑以 Neovim 目前的工作目錄為準，路徑包含空白時建議直接使用命令列補全

也可以從自己的 Lua 程式個別呼叫以下函式

```lua
local video = require('video-preview')
video.open('~/Movies/demo.mp4')
video.toggle()
video.seek(5)
video.seek(-5)
video.restart()
vim.print(video.status())
video.stop()
```

`status()` 在沒有預覽時回傳 nil，播放時可取得 path、position、duration、paused、ended、win 及 buf

時間以秒為單位，尚未取得影片長度時 duration 為 nil

## 記憶體與檔案處理

FFmpeg 直接讀取原始影片，透過 image2pipe 把連續的 PNG 資料送到標準輸出

Lua 依照 PNG 區塊長度組合完整影格，再把二進位字串交給 vim.ui.img.set 顯示

每次只排程一張待顯示的影格，等待期間暫停讀取管線，讓 FFmpeg 在管線滿時等待

新影格顯示後呼叫 vim.ui.img.del 移除前一張，關閉時只清除這個預覽所持有的圖片

暫停會停止解碼並保留畫面，繼續時從目前位置重新啟動 FFmpeg

插件不建立影片副本、暫存 PNG、磁碟影格快取或預覽緩衝區的交換檔，也會從子程序的環境移除 FFREPORT 以免產生報告檔

作業系統的虛擬記憶體、終端機的內部圖片快取和 Neovim 自己的日誌由各自的程式管理，插件無法保證整台電腦完全沒有磁碟寫入

## 疑難排解

### 偵測不到終端機的圖形支援

先直接在 Ghostty 或 kitty 開啟 Neovim 測試，若透過 tmux 或 SSH 使用，請確認中間層可以轉送圖形協定

如果已確認目前的終端機能顯示 vim.ui.img 圖片，但偵測逾時，可以關閉檢查

```lua
require('video-preview').setup({ check_terminal = false })
```

關閉檢查只會略過探測，無法讓不支援圖形協定的終端機顯示圖片

### 找不到 FFmpeg

在 Neovim 中檢查執行檔路徑，若結果為空白，請在設定中填入完整路徑

```vim
:echo exepath('ffmpeg')
:echo exepath('ffprobe')
```

### 跳轉或顯示的時間有誤差

位置依預覽影格率估算，長關鍵影格間隔、可變影格率或解碼速度都可能影響結果

預覽以控制記憶體用量為優先，終端機處理不及時播放速度可能變慢

vim.ui.img 仍是實驗性 API，升級 Neovim 後可用 `:help vim.ui.img` 查閱目前版本的說明

## 測試

在插件根目錄執行以下指令，第一行執行 PNG 解析及設定測試，第二行另測播放與快捷鍵

完整測試需要 ffprobe 以及一部長度超過 7 秒的本機影片

```sh
nvim --clean -i NONE -l tests/run.lua
nvim --clean -i NONE -l tests/run.lua "$HOME/Movies/demo.mov"
```

完整測試會執行 FFmpeg 和 Neovim 內建的 vim.ui.img，並攔截送往終端機的圖形資料，因此不需要圖形終端機
