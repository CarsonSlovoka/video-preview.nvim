# video-preview.nvim

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

---

在 Neovim 的浮動視窗中預覽本機影片或播放音樂，不需要另外開啟播放器視窗

`:VideoPreview` 會根據實際的影音串流選擇介面，影片預設無聲，純音訊檔則直接播放聲音

影片維持 FFmpeg 解碼影像、vim.ui.img 顯示畫面、mpv 選擇性播放聲音的架構

純音訊模式由 mpv 播放，支援音樂標籤、內嵌專輯封面、播放進度條與音量控制

## 快速開始

```vim
:VideoPreview ~/Music/旅行.m4a
:VideoPreview ~/Music/只有聲音.mp4
:AudioPreview ~/Movies/演唱會.mov
:VideoPreviewAudio ~/Movies/demo.mov
:VideoPreviewSilent ~/Movies/demo.mov
```

前兩行自動辨識純音訊，第三行只聽影片的音軌，最後兩行分別開啟有聲及無聲影片

若只想播放音樂，不需要設定 audio.enabled

要讓 `:VideoPreview` 開啟有畫面的影片時也預設有聲，請在 Neovim 的 Lua 設定中加入這一行

```lua
require('video-preview').setup({ audio = { enabled = true } })
```

如果已經有 setup 設定，請將 audio 欄位併入原本的設定，避免第二次呼叫時其他選項回到預設值

## 使用環境

- Neovim 0.13 以上，建議使用支援 vim.uv.socketpair 的 macOS 或 Linux 環境
- mpv 0.40 以上用於播放音樂和影片音軌，無聲預覽影片可省略 mpv
- ffprobe 用於辨識影音串流、讀取標籤、取得長度和定位封面
- FFmpeg 用於影片解碼與內嵌封面轉換
- 顯示影片或封面需要 vim.ui.img 以及支援 Kitty Graphics Protocol 的終端機，例如 Ghostty 或 kitty
- 文字音樂播放器不需要終端機支援圖片，沒有 FFmpeg 或 ffprobe 時可用 `:AudioPreview` 搭配 mpv 播放

在 macOS 上可以使用 Homebrew 安裝 FFmpeg 和 mpv，若只需要無聲預覽可省略 mpv

```sh
brew install ffmpeg mpv
```

## 安裝或更新插件

使用 Neovim 內建的套件目錄即可，不需要其他插件管理器

在下載 ZIP 的目錄執行以下指令，適用於使用預設資料目錄的 macOS 和 Linux

```sh
dest="${XDG_DATA_HOME:-$HOME/.local/share}/${NVIM_APPNAME:-nvim}/site/pack/local/start"
mkdir -p "$dest"
unzip video-preview.nvim.zip -d "$dest"
```

若已安裝舊版，解壓縮時確認覆蓋同名檔案，完成後重新啟動 Neovim

若有自訂資料目錄，可以在 Neovim 查詢實際安裝位置

```vim
:lua print(vim.fn.stdpath('data') .. '/site/pack/local/start')
```

## 播放指令

- `:VideoPreview`　自動判斷媒體類型，純音訊直接播放，影片依照 audio.enabled 設定
- `:AudioPreview`　指定音樂播放器，即使檔案包含影片也只播放聲音
- `:VideoPreviewAudio`　單次開啟聲音，不改變預設值
- `:VideoPreviewSilent`　單次強制無聲，不啟動 mpv，遇到純音訊檔會提示改用 AudioPreview
- `:VideoPreviewHide`　隱藏播放器，保留目前的播放或暫停狀態
- `:VideoPreviewShow`　回到原本的播放器，顯示目前進度
- `:VideoPreviewToggle`　暫停或繼續播放，不改變目前的視窗
- `:VideoPreviewStop`　關閉預覽並停止影音程序

```vim
:VideoPreview ./clips/demo.mp4
:VideoPreviewAudio ~/Movies/旅行\ 紀錄.mov
:VideoPreviewSilent ~/Movies/demo.mov
:VideoPreviewStop
```

輸入路徑時可按 Tab 補全，省略路徑時使用目前緩衝區所對應的檔案

建議直接傳入影片路徑，避免 Neovim 先把整部影片當成文字開啟

每次只開啟一個預覽，開啟另一部影片會關閉上一個預覽

## 邊播放邊編輯

1. 用 `:VideoPreviewAudio ~/Movies/demo.mov` 播放有聲影片，或用 `:AudioPreview ~/Music/demo.m4a` 播放音樂
2. 在播放器按 `Esc` 回到編輯區，也可以按 `Ctrl-w p` 切回上一個視窗，或用 `gt` 切換到其他分頁
3. 在編輯區用 `:VideoPreviewToggle` 暫停或繼續，想看畫面時用 `:VideoPreviewShow` 回到播放器所在的分頁和視窗
4. 在播放器按 `q` 或在任何視窗執行 `:VideoPreviewStop` 結束播放

離開播放器時會隱藏浮窗和圖片，播放進度繼續前進，已暫停的內容則保持暫停。切回分頁時，如果焦點回到播放器，畫面也會自動還原

隱藏時仍保留原本的浮窗。若用 `:close` 關閉播放器、用 `:only` 關掉包含播放器在內的其他視窗，或關閉播放器所在的分頁，播放也會停止

影片隱藏後，FFmpeg 仍會解碼以維持進度，插件只保留最新一張已解碼的影格，不再傳送畫面到終端機。若只想聽影片聲音，可直接用 `:AudioPreview ~/Movies/demo.mov` 省下連續解碼影像的負擔

若想在其他視窗使用快捷鍵，可自行加入以下設定

```lua
vim.keymap.set('n', '<leader>vs', '<Cmd>VideoPreviewShow<CR>', { desc = '回到播放器' })
vim.keymap.set('n', '<leader>vt', '<Cmd>VideoPreviewToggle<CR>', { desc = '暫停或繼續播放' })
```

## 純音訊播放介面

有無視訊軌取決於檔案內容，副檔名相同的兩個 MP4 可以分別進入影片和音樂介面

一般 M4A、MP3、FLAC、WAV、Ogg 和僅有音軌的 MP4 都可播放，實際格式支援取決於安裝的解碼器

播放器會顯示以下資訊

- 歌曲名稱、演出者及專輯名稱，缺少標題時改用檔名
- 缺少演出者與專輯資訊時顯示音訊編碼、取樣率與聲道資訊
- 內嵌專輯封面，若有多張圖片則優先採用標示為正面的封面
- 播放進度條、已播放時間、總長度、百分比、音量及播放狀態

進度跟隨 mpv 回報的播放位置，約每 100 毫秒更新一次，暫停時停止推進

若無法取得總長度，仍會顯示已播放時間，待取得長度後再顯示百分比

讀不到封面、終端機不支援圖片或視窗太小時，會保留文字介面並繼續播放

只讀取內嵌圖片，不搜尋相鄰目錄，也不連網下載封面

若想停用封面並保留進度條與曲目資訊

```lua
require('video-preview').setup({ audio = { cover = false } })
```

## 快捷鍵

以下按鍵只在預覽視窗的普通模式生效

### 播放控制

- **Space**　暫停或繼續播放
- **h**　倒退 5 秒
- **l**　快進 5 秒
- **r**　從頭重新播放
- **Esc**　隱藏播放器並回到編輯區
- **q**　關閉預覽並停止影音程序

暫停時按 h 或 l 會更新歌曲進度或影片影格，聲音保持暫停，按 Space 後從新位置繼續

播放結束時保留歌曲資訊或影片最後一張畫面，按 Space 或 r 從頭播放

調整終端機大小後，播放器會在顯示時重新置中

### 音訊控制

- `m`　切換靜音，再按一次恢復原音量
- `+`　音量增加 5 個百分點
- `-`　音量減少 5 個百分點
- `[`　讓聲音提前 50 毫秒
- `]`　讓聲音延後 50 毫秒
- `\`　將影音偏移歸零

純音訊模式支援播放控制及 m、+、-，三個影音偏移鍵只在有聲影片模式生效

若先看到嘴唇動才聽到聲音，按左方括號讓聲音提前

若先聽到聲音才看到嘴唇動，按右方括號讓聲音延後

視窗下緣會顯示音量或靜音狀態與偏移毫秒數，調整偏移會讓播放中的影片短暫重新定位

音量只影響本次預覽，不會修改系統音量，重新開啟影片時回到設定值

靜音會保留 mpv 及音訊時鐘，無聲模式完全不啟動 mpv，以上六個音訊按鍵在無聲模式不執行任何操作

## 自訂設定

以下是完整預設值，只需要填入想修改的項目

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
  audio = {
    enabled = false,
    backend = 'mpv',
    mpv = 'mpv',
    volume = 80,
    muted = false,
    delay = 0,
    fallback = true,
    cover = true,
  },
})
```

### 音訊選項

- `enabled`　決定一般預覽影片時是否播放聲音，不影響純音訊檔，也可使用 `audio = true` 或 `audio = false` 作為簡寫
- `cover`　純音訊介面是否顯示內嵌專輯封面，預設開啟
- `backend`　目前支援 mpv
- `mpv`　執行檔名稱或完整路徑，例如 /opt/homebrew/bin/mpv
- `volume`　初始音量，範圍為 0 至 100 的整數
- `muted`　以靜音開始有聲預覽，按 m 解除
- `delay`　初始聲音偏移，範圍為負 5000 至正 5000 的整數毫秒，負值提前，正值延後
- `fallback`　找不到 mpv、影片沒有音軌、音訊輸出失敗或 mpv 中途結束時，預設自動改用無聲預覽並在下緣顯示原因，設為 false 則關閉預覽並提示錯誤

純音訊檔沒有可切換的影片畫面，因此 mpv 無法播放時會關閉預覽並顯示原因

### 影像選項

- `ffmpeg` 和 `ffprobe` 可填入執行檔的完整路徑，例如 /opt/homebrew/bin/ffmpeg
- `ffprobe = false` 會停用自動辨識、曲目標籤、內嵌封面和影片長度偵測，這時請使用 `:AudioPreview` 播放純音訊，播放器仍會向 mpv 取得歌曲長度
- `fps` 是每秒預覽影格數，可指定 1 至 60 的整數
- `width` 和 `height` 是影格的像素上限，預設等比例縮放到 640 × 360 以內，各可指定 16 至 3840 的整數
- `seek` 是每次快進或倒退的秒數，可指定 0.01 至 86400 秒
- `cell_ratio` 是終端機單一字格的高度除以寬度，可指定 0.25 至 8
- `check_terminal` 控制開啟前是否檢查終端機的圖形支援

如果畫面看起來太寬，請調低 cell_ratio，畫面太窄則調高

如果播放不夠流暢，可以降低解析度和影格率

```lua
require('video-preview').setup({ width = 480, height = 270, fps = 10, audio = true })
```

## 從 Lua 呼叫

下例將普通模式的 `<leader>vp` 設為有聲預覽游標下的檔案，插件本身不會新增全域快捷鍵

```lua
vim.keymap.set('n', '<leader>vp', function()
  local path = vim.fn.expand('<cfile>')
  if path ~= '' then
    require('video-preview').open(path, { audio = true })
  end
end, { desc = '有聲預覽游標下的影片' })
```

相對路徑以 Neovim 目前的工作目錄為準，路徑包含空白時建議直接使用命令列補全

也可以在自己的程式中依需求個別呼叫以下函式

```lua
local video = require('video-preview')
video.open('~/Music/demo.m4a')                     -- 自動辨識純音訊
video.open('~/Movies/demo.mp4', { audio_only = true }) -- 只播放音軌
video.open('~/Movies/demo.mp4')                    -- 依設定播放
video.open('~/Movies/demo.mp4', { audio = true })  -- 本次有聲
video.open('~/Movies/demo.mp4', { audio = false }) -- 本次無聲
video.hide()         -- 隱藏播放器並保留播放狀態
video.show()         -- 回到原本的播放器
video.toggle()       -- 暫停或繼續
video.seek(-5)       -- 倒退 5 秒
video.seek(5)        -- 快進 5 秒
video.restart()      -- 從頭播放
video.mute()         -- 切換靜音
video.volume(5)      -- 音量增加 5 個百分點
video.offset(-50)    -- 聲音提前 50 毫秒
video.offset()       -- 偏移歸零
vim.print(video.status())
video.stop()
```

`status()` 在沒有預覽時回傳 nil，播放時可取得 path、position、duration、paused、ended、win、buf 及 audio

kind 會從 loading 切換到 audio 或 video，open 回傳 true 代表已接受請求，偵測與解碼結果會非同步更新

title、artist、album 分別是標題、演出者與專輯，cover 表示封面目前是否顯示

hidden 表示播放器是否已隱藏，隱藏期間仍可讀取 position、paused 和 ended，cover 此時為 false

position 與 duration 以秒為單位，尚未取得影片長度時 duration 為 nil

audio 包含 enabled、ready、muted、volume、delay、pts 及 error，pts 是 mpv 最近回報的音訊秒數，暫停或尚未取得樣本時可能為 nil

## 影音同步與記憶體

### 音樂播放器

ffprobe 讀取串流與標籤，辨識為 attached_pic 的封面不會被當成一般影片

需要封面時 FFmpeg 只解碼一次指定圖片串流，將長邊限制為 512 像素，透過標準輸出傳回 PNG 位元組，由 vim.ui.img 顯示

快進、倒退與重播會沿用同一張封面，關閉預覽時釋放圖片、計時器、通訊管線與子程序

沒有封面時不會啟動 FFmpeg 影像解碼程序，進度條直接畫在停用交換檔和復原檔的 Neovim 緩衝區

### 影片播放器

FFmpeg 直接讀取原始影片，透過 image2pipe 把連續的 PNG 資料送到標準輸出

Lua 依照 PNG 區塊長度組合完整影格，再把二進位字串交給 vim.ui.img.set 顯示

每次只排程一張待顯示影格，等待期間暫停讀取管線，讓 FFmpeg 在管線滿時等待

新影格顯示後呼叫 vim.ui.img.del 移除前一張，關閉時只清除這個預覽所持有的圖片

有聲模式另外啟動一個 mpv 程序直接讀取同一份原始影片，只播放音軌，不另開視窗

Neovim 透過 vim.uv.socketpair 建立匿名雙向通道，將其中一端交給 mpv 的檔案描述符 3 傳送 JSON 控制訊息，無需在磁碟建立 socket 節點

等第一張影格和 mpv 都完成定位後開始播放，以音訊時間 audio-pts 校正畫面，兩次回報之間用單調時鐘估算進度

畫面超前時等待，落後時略過過期影格，若落後超過一秒則嘗試將 FFmpeg 重新定位到聲音進度

暫停時停止 FFmpeg 並暫停 mpv，繼續時依畫面位置和聲音偏移重新定位，若音軌先結束則繼續顯示影片

插件不建立影片副本、暫存 PNG、音訊檔、磁碟影音快取或預覽緩衝區的交換檔，並從子程序環境移除 FFREPORT

mpv 停用使用者設定、自動載入腳本、磁碟快取、播放歷史與離開時儲存進度

作業系統的虛擬記憶體、終端機內部圖片快取、音訊驅動及 Neovim 本身的日誌由各自的程式管理，插件無法保證整台電腦完全沒有磁碟寫入

## 疑難排解

### 沒有封面或無法辨識純音訊

檢查 ffprobe 及 FFmpeg 的執行檔路徑，確認 audio.cover 已開啟，並確認終端機可以顯示圖片

若 ffprobe 停用、缺少或無法辨識串流，請直接執行 `:AudioPreview`，仍可用文字介面播放

### 有畫面但沒有聲音

先用 `:VideoPreviewAudio` 開啟含有音軌的影片，確認下緣沒有顯示靜音或無聲原因

在 Neovim 檢查執行檔路徑和目前預覽狀態

```vim
:echo exepath('ffmpeg')
:echo exepath('ffprobe')
:echo exepath('mpv')
:lua vim.print(require('video-preview').status())
```

若執行檔路徑為空白，請在設定中填入完整路徑，若透過 SSH 使用，聲音由執行 mpv 的主機輸出

### 偵測不到終端機的圖形支援

先直接在 Ghostty 或 kitty 開啟 Neovim 測試，若透過 tmux 或 SSH 使用，請確認中間層可以轉送圖形協定

如果已確認終端機能顯示 vim.ui.img 圖片，但偵測逾時，可設定 `check_terminal = false` 略過探測

vim.ui.img 仍是實驗性 API，升級 Neovim 後可用 `:help vim.ui.img` 查閱目前版本的說明

### 影音時間有誤差

影格位置依預覽影格率估算，可變影格率、長關鍵影格間隔、終端機負載及藍牙裝置延遲都可能影響實際播放效果

若誤差固定可調整聲音偏移，若畫面經常跟不上請先降低影格尺寸或 fps

## 測試

在插件根目錄執行，依序測試 PNG 解析、無聲影片、有聲影片與純音訊播放器

請選用長度超過 7 秒的本機檔案

- demo.mov 需要有視訊和音訊，silent.mp4 只能有視訊
- cover.m4a 需要內嵌封面，audio-only.mp4 只能有音軌且沒有封面
- 音樂測試可繼續傳入其他有封面的檔案，例如 MP3 及 FLAC
- 測試封面時建議使用短標題與正常大小的終端機視窗

```sh
nvim --clean -i NONE -l tests/run.lua
nvim --clean -i NONE -l tests/run.lua "$HOME/Movies/demo.mov"
nvim --clean -i NONE -l tests/audio.lua "$HOME/Movies/demo.mov" "$HOME/Movies/silent.mp4"
nvim --clean -i NONE -l tests/music.lua "$HOME/Music/cover.m4a" "$HOME/Music/audio-only.mp4"
```

播放測試需要 FFmpeg 與 ffprobe，音訊測試另需 mpv

測試包含讀取時隱藏、切換視窗與分頁、背景播放與暫停、還原影格及封面、停止後釋放子程序

測試攔截終端機圖形資料，音訊測試使用真正的 mpv 搭配虛擬輸出 `--ao=null`，可驗證通訊和播放時間，不會從喇叭發聲
