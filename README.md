# video-preview.nvim

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

---

[繁體中文說明](doc/video-preview.zhx) · [English manual](doc/video-preview.txt) · [變更紀錄](CHANGELOG.md)

**English** — Use `require('video-preview').setup({ language = 'en' })` to enable English. Run `:checkhealth video-preview` and open `:help video-preview@en` for setup, commands and controls.

每部影片或音樂都有自己的 Neovim buffer。預設使用一般視窗，也可以選用浮窗，同時播放本機檔案、網路影音與[直播](#直播攝影機與自架串流)

`:VideoPreview` 會根據實際的影音串流選擇介面，影片預設無聲，純音訊檔則直接播放聲音

影片維持 FFmpeg 解碼影像、vim.ui.img 顯示畫面、mpv 選擇性播放聲音的架構

純音訊模式由 mpv 播放，支援音樂標籤、內嵌專輯封面、播放進度條與音量控制

看影片時按 `i` 隱藏播放資訊，再按 `f` 進入全螢幕。按 `f` 或 `Esc` 回到原本的視窗，再按 `i` 恢復資訊列

播放時按 `?` 查看目前可用的快捷鍵，按 `t` 輸入目標時間。影片可用 `<`、`>` 縮放，用 `J`、`K` 調整解析度，用 `a`、`A` 調整不透明度

放大後按方向鍵移動可視區，按 `Home` 回到中央，按 `=` 看回全景。想直接看右上角，可執行 `:VideoPreviewViewBox 100 0 400`

本文操作範例採用預設按鍵。若 Space 已經用作 Leader，可在 [自訂快捷鍵](#自訂快捷鍵) 把暫停改成 `p`

## 快速開始

一邊寫程式一邊看影片，可用以下指令在旁邊開啟有聲影片，接著按 `Ctrl-w p` 回到編輯區

```vim
:vertical VideoPreviewAudio ~/Movies/demo.mov
```

以下是其他可單獨使用的開啟方式

```vim
:VideoPreview ~/Music/旅行.m4a
:VideoPreview ~/Music/只有聲音.mp4
:AudioPreview ~/Movies/演唱會.mov
:VideoPreviewAudio ~/Movies/demo.mov
:VideoPreviewSilent ~/Movies/demo.mov
```

上面五個指令的前兩行自動辨識純音訊，第三行只聽影片的音軌，最後兩行分別開啟有聲及無聲影片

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
- 文字音樂播放器不需要終端機支援圖片。除 RTMP 音訊外，沒有 FFmpeg 或 ffprobe 時可用 `:AudioPreview` 搭配 mpv 播放

在 macOS 上可以使用 Homebrew 安裝 FFmpeg 和 mpv，若只需要無聲預覽可省略 mpv

```sh
brew install ffmpeg mpv
```

## 播放網路影音

在 Neovim 執行 `:help video-preview-network@zh` 或 `:help video-preview-network@en` 查閱網路播放說明

### 第一次使用

一般 HTTP 或 HTTPS 媒體直連沿用 FFmpeg、ffprobe 和 mpv。YouTube、Shorts 和其他網站的單片頁面需要 [yt-dlp](https://github.com/yt-dlp/yt-dlp)。在 macOS 可另外安裝

```sh
brew install yt-dlp node
```

YouTube 解析使用 Node.js 22 以上和與 yt-dlp 相容的 `yt-dlp-ejs`。Node.js 從標準輸入讀取腳本。插件不會自行安裝執行環境或下載額外解析元件。請執行 `:checkhealth video-preview`，若套件缺少 EJS，請使用包含 EJS 的 yt-dlp 發行套件，或在同一個 Python 環境安裝對應版本的 `yt-dlp-ejs`

把範例中的網址換成你有權播放的來源。`:VideoPreview` 沿用影片預設無聲的行為，想直接聽到聲音請用第一行

```vim
:vertical VideoPreviewAudio https://www.youtube.com/watch?v=VIDEO_ID
:AudioPreview https://youtu.be/VIDEO_ID
:tab VideoPreview https://www.youtube.com/shorts/VIDEO_ID
:VideoPreviewSilent https://example.org/demo.mp4
:AudioPreview https://example.org/interview.m4a
```

可直接貼上含 `%20`、`&`、`#` 的網址，不加引號。URL 裡的空格請先編碼。本機路徑仍可 Tab 補全。省略來源時可重開目前播放器的原始來源

### 直播、攝影機與自架串流

可直接沿用原本的指令。要同時看畫面和聽聲音，先用 `:VideoPreviewAudio`。只有在來源無法自動辨識為直播時，才需要用 `:VideoPreviewLive` 強制開啟有聲直播模式。以下範例請換成有權存取的播放網址

| 來源 | Neovim 範例 |
| --- | --- |
| YouTube 直播 | `:VideoPreviewAudio https://www.youtube.com/watch?v=VIDEO_ID` |
| HLS 多畫質清單 | `:VideoPreviewAudio https://example.org/channel/master.m3u8` |
| MPEG-DASH | `:VideoPreviewAudio https://example.org/channel/live.mpd` |
| RTSP 攝影機，僅看畫面 | `:vertical VideoPreviewSilent rtsp://192.168.1.50:554/stream1` |
| 本機 MediaMTX 的 RTSP | `:VideoPreviewAudio rtsp://127.0.0.1:8554/live/test` |
| 本機 MediaMTX 的 RTMP | `:VideoPreviewLive rtmp://127.0.0.1:1935/live/test` |
| 只聽直播音軌 | `:AudioPreview rtsp://127.0.0.1:8554/live/test` |

RTSP 與 RTMP 固定以直播模式直連，無須 yt-dlp。請把 `live/test` 換成伺服器實際提供的播放路徑。請勿貼上推流金鑰，外掛也不接受 `user:password@host`。攝影機若需要登入，可在可信任的網路內透過已設定好驗證的中繼伺服器提供播放網址。請勿將無驗證的攝影機開放到公網

- YouTube 依 yt-dlp 回報的直播狀態判斷。尚未開播會提示，已轉成回放的影片仍可使用一般播放控制
- HLS 與 DASH 直連由 ffprobe 探測。清單未提供總長度時使用直播模式，有總長度時視為隨選影音。判斷有誤可傳入 `live = true` 或 `live = false`。停用 ffprobe 時，請為直連直播指定 `live = true`。強制直播模式只改變控制方式，無法把回放轉為直播
- 直播資訊列顯示「直播」及本次加入後經過的時間。按 `Space` 停止接收並保留最後畫面，再按一次重新加入當下的串流。按 `r` 重新解析原始網址，按 `q` 停止。沒有錄影、時移或 DVR，直播固定 1 倍速，停用快轉、倒退、指定時間、變速和影音偏移。按 `?` 可查看適用按鍵
- `S` 手動選擇來源提供的高度，沒有自動依頻寬切換畫質。切換串流、改變裁切範圍或解碼尺寸可能重新加入。預設隱藏影片會保留聲音，回到前景時重新開啟影音。異常中斷依 `network.reconnect` 重試，直播清單正常結束時會停止
- 直播延遲取決於伺服器、分段、關鍵影格和播放器緩衝。有聲播放會分開讀取影音，攝影機或伺服器需允許兩條同時連線。若限制為一條，先試 `:VideoPreviewSilent` 或 `:AudioPreview`。RTMP 音訊由另一個 FFmpeg 程序解碼為 PCM，透過匿名通道送至 mpv，不建立暫存檔。這條路徑不使用 mpv 網路預讀
- DASH 需要 FFmpeg、ffprobe 和有聲模式下的 mpv 支援該 MPD 及其分段。測試涵蓋靜態 MPD 與含 `SegmentTimeline` 的動態 MPD。部分沒有時間軸的動態 MPD 可能讓解碼器提前要求尚未發布的分段，導致 404 或開播逾時。若伺服器可調整，請使用含時間軸的 MPD 或改用同一來源的 HLS

RTSP 預設使用 TCP。可以將 `network = { rtsp_transport = 'udp' }` 併入既有的 `setup()`，或僅為這次播放覆寫。以下為兩個獨立範例

```lua
local video = require('video-preview')
video.open('rtsp://127.0.0.1:8554/live/test', {
  audio = true, rtsp_transport = 'udp', display = 'vsplit',
})

-- 沒有副檔名且未正確標示長度的 HTTP 直播
video.open('https://example.org/channel', {
  source = 'direct', live = true, audio = true,
})
```

播放時可執行 `:lua vim.print(require('video-preview').status().source)`，查看 `protocol`、`live`、`state` 和 `retries`。`status().live` 也可判斷是否直播，直播時 `duration` 為 nil。進一步說明見 `:help video-preview-live@zh` 或 `:help video-preview-live@en`

若播放失敗，先執行 `:checkhealth video-preview`。也可在解壓後的專案根目錄用下列指令檢查。第一行只測影像，第二行會播放約 3 秒聲音，請先調低音量。直播會略過跳轉測試

```sh
nvim --clean -i NONE -l scripts/check-video.lua 'rtsp://127.0.0.1:8554/live/test' 0
nvim --clean -i NONE -l scripts/check-video.lua 'rtmp://127.0.0.1:1935/live/test' 0 av
```

### 長片的解析時間

舊版將網站解析與串流讀取共用 15 秒逾時。現在 `network.ytdlp.timeout` 獨立控制整次網站解析，預設 60 秒。`network.timeout` 仍控制單次網路讀取、媒體探測及播放停滯。只有出現「網站解析逾時」才需要先調整前者。若解析仍需更久，可將以下設定併入既有的 `setup()`

```lua
require('video-preview').setup({
  network = { ytdlp = { timeout = 90000 } },
})
```

yt-dlp 只輸出標題、時間、縮圖連結與播放所需的串流欄位，不回傳完整分段表。16 MiB 限制只套用到精簡後的 JSON，與影片檔案大小或片長無關。若 `:messages` 顯示 HTTP 403 或 429，表示服務端或網路代理拒絕請求，延長逾時無法解除限制。請確認原始網址的公開播放權限及本機網路。若有憑證錯誤，請檢查本機信任的憑證與 `SSL_CERT_FILE`，不要關閉 TLS 驗證

### 來源畫質與切換

按 `S` 開啟 `vim.ui.select`，選擇最高、最低或網站、HLS、DASH 提供的實際高度。選單的星號標示目前的設定，資訊列的 `720p` 等數字代表實際選取的來源。取消不變更播放。可在 `keymaps.source_quality` 改鍵，若先前已將 `S` 指派給其他動作，請改鍵或設為 `false`

| 控制 | 改變的項目 | 對網路的影響 |
| --- | --- | --- |
| `S` 或 `source_quality()` | 取得的網路影片版本 | 較低畫質通常減少流量 |
| `J`、`K`、`R` 或 `quality()` | 輸出的 PNG 尺寸上限 | 保留來源畫質，重新建立解碼連線 |
| `<`、`>`、`=` | 顯示大小或裁切區域 | 裁切改變時可能重新連線 |

預設 `720p` 會選不超過 720 的最高影片高度，若全部超過則選最低高度。也可填 `best`、`worst` 或 `1080p` 等正整數高度。同一高度先取 yt-dlp 排序較優先的版本，其他格式保留給 HTTP 403 時重試。直接檔案或無高度資訊的來源不提供畫質選單。純音訊優先取獨立音軌，網站僅提供合併串流時仍可能傳輸影像資料

切換隨選影音來源時盡量保留播放位置、暫停狀態、音量和靜音設定，重新連線時會短暫等待。實際跳轉精度視伺服器 Range 支援、索引及關鍵影格而定。無法隨機讀取的來源可能可以從頭播放，但無法跳轉、恢復或切換

```lua
local video = require('video-preview')
video.setup({
  network = {
    timeout = 20000,
    ytdlp = { quality = '1080p' },
  },
  keymaps = { source_quality = 'gS' },
})

-- 只為這個播放器覆寫畫質
local ok, buf = video.open('https://youtu.be/VIDEO_ID', {
  quality = '480p', audio = true, source = 'site',
})

-- 請在解析完成後另外呼叫
-- video.source_quality(nil, buf)       -- 開啟選單
-- video.source_quality('best', buf)    -- 選最高畫質
-- vim.print(video.status(buf).source)
```

### 游標與剪貼簿

以下全域按鍵需自行加入設定。`open_under_cursor` 讀取游標所在的 HTTP(S)、RTSP 或 RTMP 網址，支援常見 Markdown 連結。`open_clipboard` 讀取 `+` 暫存器中的第一個支援的網址，需要可用的剪貼簿提供者。兩者接受與 `open` 相同的選項並回傳 `true, bufnr` 或 `false`。複雜標點或原始網址結尾包含標點時建議直接傳給 `open`

```lua
local video = require('video-preview')
vim.keymap.set('n', '<leader>vp', function()
  video.open_under_cursor({ audio = true })
end)
vim.keymap.set('n', '<leader>ap', function()
  video.open_under_cursor({ audio_only = true })
end)
vim.keymap.set('n', '<leader>vc', function()
  video.open_clipboard({ audio = true })
end)
```

### 網路設定與限制

| `network` 欄位 | 預設 | 用途 |
| --- | --- | --- |
| `enabled` | `true` | 設為 `false` 僅允許本機播放 |
| `timeout` | 15000 | 單次讀取或探測工作的毫秒上限，也用於串流讀取和進度停滯偵測，範圍 100 至 600000 |
| `rtsp_transport` | `'tcp'` | RTSP 媒體傳輸，可選 `'tcp'` 或 `'udp'`，可在 `open` 單次覆寫 |
| `cache.enabled` | `true` | 啟用 mpv 網路預讀 |
| `cache.max_bytes` | 33554432 | 每個 mpv 的前向封包快取設定，1 至 2147483647 位元組，預設 32 MiB。解碼器、PNG 與終端機另佔記憶體 |
| `reconnect.enabled` | `true` | 在連線或串流失敗時重試 |
| `reconnect.attempts` | 3 | 首次失敗後可再試 0 至 10 次，連續播放約 3 秒後重設 |
| `reconnect.delay` | 1000 | 每次重試間隔，0 至 60000 毫秒 |
| `ytdlp.enabled` | `true` | 設為 `false` 可保留直連並停用網站解析 |
| `ytdlp.executable` | `'yt-dlp'` | 命令名稱或完整路徑 |
| `ytdlp.timeout` | 60000 | yt-dlp 整次解析的逾時，100 至 600000 毫秒 |
| `ytdlp.quality` | `'720p'` | 來源畫質偏好，可由 `open` 單次覆寫 |
| `ytdlp.thumbnail` | `true` | 在純音訊介面顯示網站縮圖，另需 `audio.cover`、FFmpeg 和圖形支援 |
| `ytdlp.playlist` | `false` | 本階段僅接受 `false`，避免載入整份清單 |

`open(url, { source = 'auto' })` 會直接把 YouTube 連結交給 yt-dlp，常見媒體副檔名則走直連。其他網址先用 ffprobe 探測，辨識失敗再交給 yt-dlp。停用 ffprobe 時，未知格式優先使用可用的 yt-dlp。若網站以類似檔名的網址回傳網頁，可指定 `source = 'site'`。無副檔名的直連可指定 `source = 'direct'`，略過網站解析

`status(buf).source` 提供 `kind`、`host`、`protocol`、`live`、`quality`、`selected`、`choices`、`retries` 和 `state`。`state` 在解析、緩衝及重連期間分別為 `resolving`、`buffering`、`reconnecting`，其餘時間可為 nil。網路播放器的 `path` 為 nil。解析失敗或重試用盡時會顯示錯誤，音訊失敗仍依 `audio.fallback` 處理

網路影片會等影格和音訊就緒，遇到 mpv 緩衝會暫停影像時鐘，影像停滯時也會暫停聲音。除了下述影音格式切換，重試時網站來源重新解析原始網址，直連重用原始網址。若直連本身有時效，仍需換一個有效網址。按 `q` 可以取消等待、解析和播放

#### YouTube 長片只有畫面，或純音訊無法播放

`:VideoPreviewAudio` 和 `:AudioPreview` 共用 mpv 音訊流程。若 yt-dlp 提供有效的 HTTP 分段提示，外掛會獨立傳給 mpv 的 libavformat，並在 mpv 支援時設定 `--curl-max-request-size`。分段提示以 4 MiB 為上限，低於 64 KiB 的提示會略過。HLS 仍由播放器處理。mpv 連結的函式庫與終端機的 FFmpeg 可能不同，舊程式庫可能忽略提示

- 網站音軌收到 HTTP 403、載入或跳轉失敗時，外掛會在 `network.reconnect` 的次數與間隔內改試其他音訊格式。優先選同語言的獨立音軌，略過已知語言不同的版本，最後才考慮含聲音的合併串流。合併串流可能多傳輸影像。若沒有其他候選，則嘗試重新解析網址。影像與音訊重試共用次數限制
- mpv 明確回報 HTTP 429 或憑證驗證失敗時，不再自動切換音軌。網路影片依 `audio.fallback` 繼續無聲播放時會提醒原因，`:messages` 可回看。純音訊或 `audio.fallback = false` 會停止並提示。外掛僅在記憶體分類 mpv 訊息，不顯示原始記錄或簽名串流網址
- `status().source.audio_request_size` 表示送給 mpv 的分段大小提示，單位為位元組，不代表實際收到的位元組數。`audio_fallbacks` 表示這次開啟後嘗試其他音軌的次數。`status().audio.error` 保留改為無聲播放的原因

在解壓後的專案根目錄可直接測試這份程式，不用替換已安裝的版本。先調低系統音量，再把網址換成自己的公開影片。最後兩個參數為跳轉秒數和模式，0 只測開頭。以下兩種模式會從開頭和指定位置各播放約 3 秒聲音，不會在終端機繪製影像

```sh
url='https://www.youtube.com/watch?v=VIDEO_ID'
nvim --clean -i NONE -l scripts/check-video.lua "$url" 60 av
nvim --clean -i NONE -l scripts/check-video.lua "$url" 60 audio
```

`av` 同時檢查 FFmpeg 影像與 mpv 音訊，`audio` 只測 mpv。測試停用無聲備援。`PASS` 會列出播放位置和 mpv 的音訊時間戳 `mpv_pts`，代表播放進度有推進。是否能聽見聲音仍需透過實際的輸出裝置確認。回報問題時只需提供測試結果，請勿貼簽名網址、Cookie 或完整工具記錄

#### 網頁能解析，但 FFmpeg 讀取影像時收到 HTTP 403

網頁、影像與音軌可各自使用不同的網址。單獨執行 `yt-dlp -g` 只會得到網址，測試 FFmpeg 時可能少了標頭、分段設定，或與 mpv 選到不同格式。可在解壓後的專案根目錄執行以下指令測試這份程式，網址請換成可信任的公開影片

```sh
nvim --clean -i NONE -l scripts/check-video.lua 'https://www.youtube.com/watch?v=VIDEO_ID' 60
```

這會使用 PATH 中的工具、預設設定與這份外掛進行無聲解碼，略過個人設定和終端機畫面輸出，不需要先安裝外掛。最後的參數為跳轉秒數，省略或填 0 只測開頭。看到兩次 `PASS` 代表開頭與指定位置都有影格。這項測試不檢查喇叭或整部影片。輸出不含簽名網址或請求標頭

- yt-dlp 對 HTTP(S) 影像提供有效的 `downloader_options.http_chunk_size` 時，外掛會檢查 FFmpeg 是否支援 `-request_size` 和 `-short_seek_size`，兩者都支援才啟用。每次最多 4 MiB，忽略小於 64 KiB 的提示。FFmpeg 自行更新 Range，跳轉時也能重新定位。舊版 FFmpeg、HLS 和使用者直接開啟的媒體網址沿用原本讀取方式
- FFmpeg 尚未送出影格就收到 403 時，先試同高度的另一個網址，再考慮較低畫質。同高度優先切換 HTTP 直讀與 HLS。切換會沿用獨立音軌、播放位置、音量及倍速。沒有其他可用格式或播放途中遭拒時，會嘗試重新解析頁面。各次嘗試共用 `network.reconnect` 的次數與間隔，停用重試也會停用自動換格式
- `status().source.request_size` 是影像每次請求的位元組上限，未啟用為 nil。診斷指令以 `-` 表示未啟用。`fallbacks` 是因 403 改試其他格式的累計次數，手動選畫質時歸零。`quality` 保留使用者偏好，`selected` 顯示實際高度。播放中可用 `:lua vim.print(require('video-preview').status().source)` 查看
- 若 yt-dlp 或 FFmpeg 明確回報 HTTP 429，外掛會停止該次自動重試。請稍後再試。若網站要求登入或拒絕所有可用串流，分段讀取和換格式仍可能失敗

網站來源限單一公開影片、音訊或直播。yt-dlp 需提供可直接讀取的 HTTP(S) 媒體、原生 HLS 或可由 ffprobe 探測的 DASH 清單。若只提供片段列表且沒有可用 MPD，外掛不會自行下載或合併分段。不支援網站播放清單、登入及 DRM。解析資料上限為 16 MiB

### 記憶體與隱私

插件透過管線接收 JSON、縮圖與影格，不建立影音檔、合併檔、縮圖暫存檔、具名 socket 或磁碟影音快取。網站解析使用 `--simulate` 和 `--no-cache-dir`，停用使用者設定、插件、遠端元件與瀏覽器 Cookie。mpv 的磁碟快取保持關閉。若要求避免工具啟動時自行解壓，請選用一般安裝版，避免執行時會自解壓的單檔封裝

請只開啟可信任的網址。站點解析、轉址及播放清單內的媒體請求可能連往其他主機或區域網路。播放器名稱和公開狀態不列出簽名串流網址，原始網址仍可能留在 Neovim 的指令歷史、剪貼簿或系統的程序參數。避免在網址嵌入密碼，敏感連結可從 Lua 變數傳入。作業系統、終端機與第三方工具自己的檔案操作不在插件控制範圍內

## 安裝

使用 Neovim 內建的套件目錄即可，不需要其他插件管理器

```lua
vim.pack.add({ "https://github.com/CarsonSlovoka/video-preview.nvim" })

-- require('video-preview').setup({ language = "en" }) -- 這樣即可
require('video-preview').setup({ 
  language = "zh-TW" 
  max_width = 4096,
  max_height = 2160,

  zoom = {
    min = 5,
    max = 400,
    initial = 100,
    step = 5,
  },

  alpha = 100,
  alpha_step = 5,

  audio = {
    volume = 50,
    volume_min = 0,
    volume_max = 400,
    volume_step = 5,
    enabled = true
  },

  default_keymaps = true,
  keymaps = {
    -- 播放
    help = '?',
    toggle = '<Space>',
    seek_backward = 'h',
    seek_forward = 'l',
    seek_to = 't',
    restart = 'r',
    escape = '<Esc>',
    stop = 'q',

    -- 畫面與縮放
    fullscreen = 'f',
    toggle_info = 'i',
    zoom_out = '<lt>',
    zoom_in = '>',
    zoom_reset = '=',

    -- 可視區
    pan_left = { '<Left>', '[' },
    pan_right = { '<Right>', ']' },
    pan_up = '<Up>',
    pan_down = '<Down>',
    pan_reset = '<Home>',

    -- 解析度與不透明度
    quality_down = 'J',
    quality_up = 'K',
    quality_reset = 'R',
    alpha_down = 'a',
    alpha_up = 'A',
    alpha_reset = '0',

    -- 聲音與影音偏移
    mute = 'm',
    volume_up = '+',
    volume_down = '-',
    -- offset_backward = '[',
    -- offset_forward = ']',
    offset_backward = false,
    offset_forward = false,
    offset_reset = '<Bslash>',
  },
  -- network = {}

  speed = { min = 0.1, max = 8, initial = 1, step = 0.25 },
})

local video = require('video-preview')
vim.keymap.set('n', '<leader>gx', function()
  video.open_under_cursor({ audio = true })
end)
```

## 介面語言

預設維持繁體中文。若要改用英文，把 `language` 併入原本的 `setup()` 即可

```lua
require('video-preview').setup({
  language = 'en',
  audio = { enabled = true },
})
```

| `language` | 顯示方式 |
| --- | --- |
| `'zh_TW'` | 繁體中文，預設值。也接受 `'zh-TW'` 和 `'zh-Hant'` |
| `'en'` | 英文。也接受 `'en_US'` 和 `'en-GB'` 等地區寫法 |
| `'auto'` | 讀取 Neovim 的 `v:lang`。遇到 C、POSIX 或空值時依序查看 `LC_ALL`、`LC_MESSAGES`、`LANG`，採用第一個非空值。繁中地區（TW、HK、MO）或 Hant 語系使用繁中，其餘使用英文 |

`setup()` 成功後，指令說明與下一次 `:checkhealth video-preview` 使用新設定。已開啟的播放器會保留自己的語言，包含 `?`、資訊列、全螢幕提示、輸入框與非同步錯誤。手動指定不支援的語言會回報錯誤並保留原設定。每次 `setup()` 會從預設值重新建立整份設定

若只想讓某一部影片使用英文，可以直接在 `open()` 指定

```lua
local video = require('video-preview')
local ok, buf = video.open('~/Movies/demo.mov', { language = 'en' })
if ok then vim.print(video.status(buf).language) end  -- en
```

語言只影響插件自己的文字。指令、快捷鍵動作名稱、設定欄位與 `status().kind` 等代號維持原樣。檔名、媒體標籤、Neovim 和外部工具的原始診斷訊息保留原文

## Neovim 說明文件

ZIP 已附 `doc/tags` 和 `doc/tags-zh`，解壓安裝後重新啟動 Neovim 即可查閱

```vim
:help video-preview
:help video-preview@zh
:help video-preview@en
:help video-preview-language@zh
:help video-preview-keymaps@zh
:help :VideoPreviewViewBox@zh
:help video-preview-api@zh
```

不加語言後綴時，Neovim 依 `'helplang'` 選擇說明文件。插件不會修改此全域選項。若想讓所有支援中文的說明文件優先顯示中文，可自行設定 `vim.opt.helplang = { 'zh', 'en' }`。在文件中把游標移到連結上按 `Ctrl-]` 跳轉，按 `Ctrl-t` 返回

若自行修改 `doc/`，可在專案根目錄執行 `:helptags doc` 重新產生兩份索引。從其他工作目錄操作時可改用完整路徑。若遇到 E149，先執行 `:echo globpath(&runtimepath, 'doc/video-preview.txt')` 確認安裝位置

### 維護翻譯

1. 介面字串集中於 `lua/video-preview/locales/en.lua` 和 `zh_TW.lua`。在兩份檔案使用相同的識別名稱，保留 `%s`、`%d`、`%g`、`%%` 等格式符號的順序。未翻譯的欄位會先使用英文
2. 新增語言時，複製英文語系檔，在 `lua/video-preview/i18n.lua` 的 `catalogs` 和 `match()` 加入語系與別名，並更新驗證訊息和測試。播放邏輯只使用穩定的代號，例如 `video`、`volume`、`sync`
3. 英文說明使用 `doc/video-preview.txt`，繁中使用 `doc/video-preview.zhx`。保留相同的 help 標籤，再執行 `:helptags doc` 和下方的語系與文件測試

## 環境檢查

安裝後可直接執行，不需要先呼叫 `setup()`

```vim
:checkhealth video-preview
```

執行完整的 `:checkhealth` 也會包含 `video-preview`。檢查會沿用目前的 `ffmpeg`、`ffprobe` 和 `audio.mpv` 路徑，查詢版本時不會開啟媒體檔案或播放聲音

| 檢查項目 | 如何解讀 |
| --- | --- |
| Neovim | 所有播放模式都需要 0.13 以上 |
| FFmpeg、`vim.ui.img` | 顯示影片及封面需要這兩項。只有文字介面的 `:AudioPreview` 可省略 |
| Kitty 圖形協定 | 設定 `check_terminal = false` 或在無 UI 環境執行時會略過探測，請在實際播放的終端機確認 |
| ffprobe | 缺少時無法自動辨識純音訊，請用 `:AudioPreview`。若設定 `ffprobe = false`，只會顯示停用訊息 |
| mpv、`vim.uv.socketpair` | 音訊播放需要 mpv 0.40 以上及 Unix socket。若只看無聲影片，可忽略音訊警告 |
| 網路播放 | 檢查 HTTP(S)、TLS、HLS、DASH、RTSP、RTMP、yt-dlp、Node.js 與可辨識的 EJS 版本，不連線測試網站 |

## 播放指令

- `:VideoPreview`　自動判斷媒體類型，純音訊直接播放，影片依照 audio.enabled 設定
- `:AudioPreview`　指定音樂播放器，即使檔案包含影片也只播放聲音
- `:VideoPreviewAudio`　單次開啟聲音，不改變預設值
- `:VideoPreviewLive {URL}`　強制開啟有聲直播，適合無法自動辨識的網址
- `:VideoPreviewSilent`　單次強制無聲，不啟動 mpv，遇到純音訊檔會提示改用 AudioPreview
- `:VideoPreviewMode normal`、`:VideoPreviewMode clean`、`:VideoPreviewMode fullscreen`　指定目前或最近使用的影片顯示模式，支援 Tab 補全
- `:VideoPreviewFullscreen [buffer 編號]`　切換全螢幕
- `:VideoPreviewInfo [buffer 編號]`　顯示或隱藏影片資訊列
- `:VideoPreviewHide`　隱藏播放器，保留目前的播放或暫停狀態
- `:VideoPreviewShow`　回到原本的播放器，顯示目前進度
- `:VideoPreviewSpeed [倍速]`　輸入播放倍速，省略時開啟輸入提示
- `:VideoPreviewSeek [時間]`　跳到指定時間，省略時開啟輸入提示
- `:VideoPreviewViewBox [X Y [縮放]]`　設定可視區，省略參數時開啟輸入提示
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

## 三種影片顯示模式

`display` 決定播放器開在哪個視窗，`mode` 決定影片在裡面怎麼顯示。兩者可以搭配使用，純音訊沿用音樂播放器介面

| `mode` | 看到的內容 | 常用操作 |
| --- | --- | --- |
| `normal`（預設） | 第一行顯示時間、音量、縮放與檔名，影片在下方置中 | 按 `i` 進入 `clean` |
| `clean` | 隱藏資訊列、行號、游標行列高亮與行尾的 `~`，影片可使用第一行。保留其他分割視窗及 Neovim 狀態列 | 按 `i` 回到 `normal` |
| `fullscreen` | 用無邊框浮窗蓋住整個 Neovim，預設黑底、隱藏資訊列，保留影片比例 | 按 `i` 單獨切換全螢幕資訊列，按 `f` 或 `Esc` 回到進入前的模式 |

例如要一邊寫程式一邊看影片，可以在設定裡指定以下兩項

```lua
require('video-preview').setup({
  display = 'vsplit',
  mode = 'clean',
})
```

接著用 `:VideoPreviewAudio ~/Movies/demo.mov` 播放，按 `f` 暫時專心看片。即使在全螢幕按過 `i`，退出後也會回到原先的 `clean` 分割視窗。若要每次直接以全螢幕開啟，把 `mode` 改成 `'fullscreen'`

- `normal` 和 `clean` 的選擇由同一播放器的所有視窗共用。其他播放器有自己的模式
- 全螢幕覆蓋 Neovim 內部的分頁列、狀態列與分割區，不切換 macOS 或終端機應用程式的全螢幕狀態。若比例不同會留邊，按 `=` 可以還原到符合視窗的 100% 縮放
- 全螢幕使用不列入 `:ls` 的記憶體 buffer，退出後自動移除。原播放器的 buffer 編號不變，預設沿用相同的 FFmpeg 與 mpv 程序，暫停中的影片也能切換
- `Esc` 先關說明、再退全螢幕、最後隱藏播放器。直接執行 `:VideoPreviewHide` 會退出全螢幕並隱藏。全螢幕裡用 `:close` 或 `:q` 只關閉全螢幕浮窗，普通模式按 `q` 會停止該播放器
- 切到另一個分頁或一般視窗會退出全螢幕。終端機改變大小時會重新置中。背景播放規則照常生效

### 操作提示（OSD）

預設在全螢幕操作時，右上角會短暫顯示暫停、時間、音量、靜音、影音偏移、縮放、解析度或不透明度。最後一次操作後 1.5 秒消失。提示不搶走鍵盤焦點，也不會縮小影片

以下設定讓三種模式都在左下角顯示提示，持續 2 秒

```lua
require('video-preview').setup({
  osd = { fullscreen_only = false, position = 'bottom_left', timeout = 2000 },
})
```

提示使用 `VideoPreviewOSD` 高亮群組。顯示期間會把 Kitty 圖片放到文字下層，避免蓋住提示。若終端機的圖片疊放效果不理想，可設 `osd = { enabled = false }`，用 `i` 隨時查看資訊

## 管理多個播放器

每次執行開啟指令都會建立一個列在 `:ls` 的 `nofile` buffer。同一個檔案可以開兩次，各自控制進度、音量、靜音及暫停狀態。不同播放器的聲音可以同時輸出

在一般視窗中開啟播放器時，預設沿用目前視窗。要保留編輯區，建議直接用 `:vertical VideoPreviewAudio ~/Movies/demo.mov`

| 操作 | 用途 |
| --- | --- |
| `:ls` 或 `:FzfLua buffers` | 從清單選擇播放器，後者需要自行安裝 fzf-lua |
| `:bn`、`:bp`、`:b 3` | 在同一視窗切換 buffer，原本的播放器繼續存在 |
| `:sb 3`、`:vert sb 3` | 在水平或垂直分割中顯示已開啟的 3 號 buffer |
| `:horizontal VideoPreview ~/Movies/a.mp4` | 在新的水平分割中建立播放器 |
| `:vertical VideoPreviewAudio ~/Movies/b.mov` | 在新的垂直分割中建立有聲播放器 |
| `:tab AudioPreview ~/Music/c.m4a` | 在新分頁播放音樂 |
| `:bd 3` | 停止並刪除 3 號播放器 |
| `:VideoPreviewStopAll` | 停止全部播放器，不刪除一般文件 |

播放器名稱例如 `video-preview://3/a.mp4` 和 `audio-preview://4/c.m4a`，編號由 Neovim 分配。這些名稱只用來識別 buffer，不會建立同名檔案。`:VideoPreview` 自動辨識到純音訊時仍保留原本的 `video-preview://` 名稱，可從 `status().kind` 判斷實際類型

再次開啟檔案會建立新播放器。若要看原本的進度，請用 `:b 3` 或 `:VideoPreviewShow 3`。同一個 buffer 同時出現在兩個分割視窗時，共用一份播放狀態及解碼程序，音樂介面依較小的可用空間排版

### 何時停止播放

預設採用 `lifecycle = 'window'`。若希望關掉播放視窗後仍能繼續聽，請改用以下設定

```lua
require('video-preview').setup({
  lifecycle = 'buffer',
})
```

| 操作 | `window`（預設） | `buffer` |
| --- | --- | --- |
| 切換視窗、切換分頁、用 `:bn` 或 `:b` 換掉目前的 buffer | 保留 | 保留 |
| 用 `:q` 關閉其中一個視窗，另有視窗顯示同一個播放器 | 保留 | 保留 |
| 用 `:q`、`:close`、`:only`、`:tabclose` 關閉最後一個顯示該播放器的視窗 | 停止並移除 | 保留，可用 `:b` 叫回 |
| 在播放器按 `Esc` 或執行 `:VideoPreviewHide` | 保留 | 保留 |
| 在播放器按 `q`、使用 `:bd`、`:bwipeout`、`:bunload` 或 `:VideoPreviewStop` | 停止並移除 | 停止並移除 |
| 離開 Neovim | 全部停止 | 全部停止 |

**注意 `q` 和 `:q` 的差別。** 普通模式按 `q` 只停止該播放器。`:q` 保留 Neovim 的原生行為，關閉整個 Neovim 的最後一個一般視窗時會退出，所有播放也會結束。若只開了一個視窗，請用 `q` 停止播放或 `:bn` 繼續工作

兩種模式都使用 `bufhidden=hide`。只有關閉視窗當下仍在該視窗顯示的播放器，才受 `window` 的關閉規則影響。若先用 `:bn` 換成程式碼，再關閉程式碼視窗，已經在背景的播放器會保留

一般 buffer 在 `:bd` 後可能仍有名稱留在 `:ls!`。插件在播放器卸載、移出清單或被清除時就會釋放程序，也會清理殘留的播放器名稱

### 從編輯區控制播放

`:VideoPreviewHide`、`:VideoPreviewShow`、`:VideoPreviewToggle` 和 `:VideoPreviewStop` 都能指定 buffer 編號，按 Tab 可補全。省略編號時優先控制當前播放器，若在一般文件裡，則控制最近使用的播放器

```vim
:VideoPreviewToggle 3
:VideoPreviewShow 4
:VideoPreviewHide 4
:VideoPreviewStop 3
```

在一般或純影片模式按 `Esc`，或執行 Hide，會把該播放器從所有顯示它的視窗隱藏，保留播放狀態。普通視窗會切回其他文件，浮窗則會收起。Show 優先跳到已有的播放視窗，找不到時依原本的顯示方式重新開啟

可自行加入全域快捷鍵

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

以下按鍵只在 `filetype=videopreview` 的播放器 buffer 普通模式生效。播放器的視窗會使用 `signcolumn=no`，切回一般文件時沿用文件原本的設定

按 `?` 開啟快捷鍵說明。內容依目前媒體類型及聲音狀態顯示，`h`、`l` 會列出實際設定的秒數。視窗較小時可按 `j`、`k` 捲動。在說明視窗內按 `?`、`Esc` 或 `q` 只會關閉說明，播放會繼續

### 自訂快捷鍵

在既有的 `setup()` 裡加入 `keymaps` 即可。若想把 Space 留給 Leader，先試著只改暫停鍵

```lua
require('video-preview').setup({
  keymaps = { toggle = 'p' },
})
```

這樣按 `p` 就能暫停或繼續，播放器不再綁定 Space。未指定的功能沿用預設鍵。設定只影響之後開啟的播放器，同一部影片的 `normal`、`clean` 和 `fullscreen` 共用一份按鍵設定

| 想做的事 | 寫法 | 效果 |
| --- | --- | --- |
| 保留預設鍵 | 省略該欄位 | `default_keymaps = true` 時有效 |
| 改成另一個鍵 | `toggle = 'p'` | 用 `p` 取代 Space |
| 同一功能綁多個鍵 | `toggle = { 'p', '<Space>' }` | 清單會取代原本的綁定，要保留舊鍵就把它列進去 |
| 停用單一綁定 | `mute = false` | 播放器不再占用 `m`，仍能呼叫 `video.mute()` |
| 使用連續按鍵 | `fullscreen = 'gf'` | 依序按 `g`、`f` 進入或退出全螢幕 |

例如想用 `hjkl` 移動放大後的可視區，同時將快轉、倒退移到方向鍵，可以一次交換按鍵

```lua
require('video-preview').setup({
  keymaps = {
    toggle = 'p',
    seek_backward = '<Left>',
    seek_forward = '<Right>',
    pan_left = 'h',
    pan_down = 'j',
    pan_up = 'k',
    pan_right = 'l',
    fullscreen = { 'f', '<F11>' },
    mute = 'M',
    stop = { 'q', '<C-q>' },
    alpha_down = false,
    alpha_up = false,
  },
})
```

放大後按 `3l` 就會向右移動三步。若改綁方向鍵，記得同時替換或停用占用該鍵的平移功能。以上範例是不同的設定方案，請把需要的欄位合併到同一次 `setup()`

#### 只啟用自己指定的按鍵

把 `default_keymaps` 設為 `false`，以下範例只會綁定四個鍵

```lua
require('video-preview').setup({
  default_keymaps = false,
  keymaps = {
    toggle = 'p',
    fullscreen = 'f',
    stop = 'q',
    help = '?',
  },
})
```

若希望自行管理全部快捷鍵，可以一次停用所有播放器映射

```lua
require('video-preview').setup({ keymaps = false })
```

這時 `?`、`Esc`、`q` 也不會由播放器接管。仍可使用 `:VideoPreviewToggle`、`:VideoPreviewFullscreen`、`:VideoPreviewHide`、`:VideoPreviewStop` 等指令及 Lua API。停用插件的映射後，Neovim 內建操作與其他映射仍可能回應該鍵

#### 完整動作名稱與預設值

`lua/video-preview/keymaps.lua` 集中管理下列 35 個動作的預設鍵。一般只需設定想修改的幾項

```lua
require('video-preview').setup({
  default_keymaps = true,
  keymaps = {
    -- 播放
    help = '?',
    toggle = '<Space>',
    seek_backward = 'h',
    seek_forward = 'l',
    seek_to = 't',
    speed_down = ',',
    speed_up = '.',
    speed_reset = '<BS>',
    speed = 's',
    restart = 'r',
    escape = '<Esc>',
    stop = 'q',

    -- 畫面與縮放
    fullscreen = 'f',
    toggle_info = 'i',
    zoom_out = '<lt>',
    zoom_in = '>',
    zoom_reset = '=',

    -- 可視區
    pan_left = '<Left>',
    pan_right = '<Right>',
    pan_up = '<Up>',
    pan_down = '<Down>',
    pan_reset = '<Home>',

    -- 解析度與不透明度
    quality_down = 'J',
    quality_up = 'K',
    quality_reset = 'R',
    source_quality = 'S',
    alpha_down = 'a',
    alpha_up = 'A',
    alpha_reset = '0',

    -- 聲音與影音偏移
    mute = 'm',
    volume_up = '+',
    volume_down = '-',
    offset_backward = '[',
    offset_forward = ']',
    offset_reset = '<Bslash>',
  },
})
```

`<lt>` 代表小於符號，`<Bslash>` 代表反斜線。可使用 Neovim 的特殊鍵寫法，例如 `<F11>`、`<C-q>` 和 `<Space>`。終端機和作業系統可能先攔下某些組合鍵

#### 快捷鍵說明與畫面提示

- 按 `help` 對應的鍵開啟說明。說明會依媒體類型、聲音狀態及設定顯示可用的功能，同一功能的所有按鍵都會列出
- 浮窗下方、影片資訊列及音樂介面的簡短提示只顯示各功能的第一個鍵，停用的項目會從提示中移除
- 說明視窗裡，`help`、`escape` 和 `stop` 綁定的鍵只會關閉說明。即使停用 `escape` 和 `stop`，仍可再按一次 `help` 回到播放畫面
- 在播放器外自行建立的映射不會自動加入說明清單。若要同步顯示提示，請使用 `keymaps` 改鍵

### Leader、連續按鍵與衝突檢查

請先設定 `vim.g.mapleader`、`vim.g.maplocalleader`，再設定播放器。在下面的例子裡，按 Space 再按 `v`、`m` 切換靜音，按逗號再按 `r` 從頭播放。原有的全域 `<leader>m` 仍可使用

```lua
vim.g.mapleader = ' '
vim.g.maplocalleader = ','

require('video-preview').setup({
  keymaps = {
    toggle = 'g',
    fullscreen = 'gf',
    mute = '<leader>vm',
    restart = '<localleader>r',
  },
})
```

- **前綴可以共存。** 例如 `g` 和 `gf` 同時存在時，Neovim 會等下一個鍵。單按 `g` 可能要等 `timeoutlen` 才會暫停，設成 `notimeout` 時可能持續等待。插件保留你的 `timeout` 和 `timeoutlen` 設定
- **同一個鍵不能重複綁定。** 例如只設定 `toggle = 'm'`，就會和預設的 `mute` 衝突。可以同時設 `mute = false` 或 `mute = 'M'`。`setup()` 會先合併所有動作，再以 Neovim 展開後的按鍵檢查，包含 Leader 和等效寫法，例如 `<Space>` 和空白字元
- **設定錯誤會保留上一次有效設定。** 未知的動作名、空字串、空清單、錯誤的值類型和重複鍵都會報錯。若想停用，請用 `false`
- **檢查範圍是播放器自己的設定。** 若把播放器動作設成與全域映射完全相同的按鍵，播放器的 buffer 區域映射會優先。可在播放器用 `:verbose nmap <leader>m` 及 `:set timeout? timeoutlen?` 排查
- 開啟播放器時會再次檢查 Leader 並記住當下的按鍵。變更 Leader 或重新執行 `setup()` 後，既有播放器連同它的全螢幕視窗都沿用原來的設定。重新開啟播放器即可套用新設定

### 播放控制

- **Space**　暫停或繼續播放
- **h**　倒退 5 秒
- **l**　快進 5 秒
- **t**　輸入播放時間
- **r**　從頭重新播放
- **i**　影片切換 `normal` 與 `clean`，在全螢幕內切換資訊列
- **f**　影片進入或退出全螢幕
- **Esc**　全螢幕時回到上一個模式，其他情況隱藏播放器並回到編輯區
- **q**　關閉預覽並停止影音程序

暫停時按 h 或 l 會更新歌曲進度或影片影格，聲音保持暫停，按 Space 後從新位置繼續

播放結束時保留歌曲資訊或影片最後一張畫面，按 Space 或 r 從頭播放

調整視窗或終端機大小時，插件會重新計算圖片位置

### 動態調整播放速度

影片與純音訊、網路與本機都能獨立調速。按小寫 `s` 輸入 `1.37` 或 `1.37x` 後按 Enter，取消或留空維持原值。大寫 `S` 仍然是來源畫質。資訊列及純音訊介面顯示目前倍速

| 按鍵 | `keymaps` 動作 | 預設效果 |
| --- | --- | --- |
| `,` | `speed_down` | 減少 0.25 倍 |
| `.` | `speed_up` | 增加 0.25 倍，`2.` 一次增加 0.5 倍 |
| Backspace | `speed_reset` | 回到 1 倍 |
| `s` | `speed` | 自訂倍速 |

```vim
:VideoPreviewSpeed 1.5
:VideoPreviewSpeed 0.75
:VideoPreviewSpeed 1
:VideoPreviewSpeed
```

```lua
local video = require('video-preview')
video.setup({
  speed = { min = 0.25, max = 4, initial = 1, step = 0.1 },
})
local ok, buf = video.open('~/Movies/demo.mov', { speed = 1.25, audio = true })
if ok then
  video.speed(1.75, buf)
  vim.print(video.status(buf).speed)
end
```

預設範圍 0.25 至 4 倍，`setup.speed` 可在 0.1 至 8 之間設定上下限，須包含 1 且下限小於上限。`initial` 須在範圍內，`step` 接受 0.001 至 8。輸入值可獨立於步進。按鍵增減會停在邊界，直接輸入超出範圍的數值會保留原值並提示。若既有映射使用相同按鍵，請在 `keymaps` 覆寫或停用對應動作

`video.speed(value, buf)` 設定絕對倍速，省略 `value` 或傳入 nil 開啟輸入框。省略 `buf` 控制目前或最近的播放器。暫停時變速不會自行播放，跳轉、背景播放、切換來源畫質與重連都保留倍速。跳轉仍使用原始媒體時間

變速時直接調整每個播放器的時鐘與 mpv 的 speed，啟用音高校正。一般調速不會重開解碼器，也不會建立轉檔或影音暫存檔。高倍速需要更多網路流量及解碼效能，音質可能改變。畫面跟不上時可降低來源畫質、PNG 輸出尺寸或 fps

### 輸入播放時間

在影片或音樂播放器按 `t`，輸入目標時間後按 Enter。也可以使用 `:VideoPreviewSeek` 開啟輸入提示，或直接在指令後面帶入時間

| 輸入範例 | 跳轉位置 |
| --- | --- |
| `90` | 1 分 30 秒 |
| `1:30` | 1 分 30 秒 |
| `1:30.5` | 1 分 30.5 秒 |
| `1:02:03` | 1 小時 2 分 3 秒 |

```vim
:VideoPreviewSeek 90
:VideoPreviewSeek 01:30.5
:VideoPreviewSeek 1:02:03
```

這是從開頭算起的時間。若只想往前或往後移動幾秒，可用 `h` 和 `l`。輸入框按 Esc 或留空會取消。格式錯誤或超過已知片長時會提示，原本的播放不受影響。播放中跳轉會繼續播放，暫停中跳轉會維持暫停

分秒格式的分鐘可以超過 59，例如 `75:00`。使用時分秒格式時，分鐘須小於 60。含冒號的時間中，秒數也須小於 60。可輸入小數秒，實際畫面精度仍受影格率與來源影片影響

### 影片縮放、解析度與透明度

| 按鍵 | 操作 | 預設值 |
| --- | --- | --- |
| `<`、`>` | 縮小、放大 | 5% 至 400%，每次 10 個百分點 |
| 方向鍵 | 放大後移動可視區，可加次數，例如 `3<Right>` | 每步為可移動距離的 5% |
| `Home` | 讓可視區置中，保留縮放 | X、Y 都回到 50 |
| `=` | 顯示完整畫面並置中 | 一律回到 100% |
| `J`、`K` | 降低、提高一級 FFmpeg 輸出解析度 | 最高 7680×4320 |
| `R` | 還原開啟時的輸出尺寸上限 | 640×360 |
| `S` | 選擇網站、HLS 或 DASH 提供的來源畫質 | 720p 上限 |
| `a`、`A` | 降低、提高影片不透明度 | 0% 至 100%，每次 10 個百分點 |
| `0`（數字零） | 還原開啟時的不透明度 | 100% |

開啟資訊列時，畫面上方會顯示縮放比例、影格尺寸上限和不透明度。例如 `200%  1280×720  α70%` 表示放大兩倍、輸出最多 1280×720，影片有 30% 透明度

#### 移動放大後的可視區（viewbox）

100% 表示整張影格等比例放進可用區域。縮小到 5% 時，寬高至少各留一個終端機字格。在 100% 以下調整尺寸只會更新圖片位置與大小

超過 100% 時，FFmpeg 先裁切再縮放到輸出尺寸。可視區的寬高由原有的縮放比例一起決定，保留影片比例。200% 顯示原圖約一半的寬和高，400% 各取約四分之一

X、Y 表示可視區沿兩軸能移動的距離百分比。X 從最左邊的 0 到最右邊的 100，Y 從最上方的 0 到最下方的 100。預設 `50 50` 就是中央。舉例來說，1920×1080 的影片放大至 400% 後，可視區約 480×270，X 可移動 1440 像素，Y 可移動 810 像素。此時 `100 0` 對應的左上角是原圖的 (1440, 0)

| 指令 | 結果 |
| --- | --- |
| `:VideoPreviewViewBox 100 0 400` | 直接放大至 400%，查看右上角 |
| `:VideoPreviewViewBox 0 100` | 保留目前的倍率，移到左下角 |
| `:VideoPreviewViewBox 62.5 50 200` | 放大至 200%，垂直置中，水平略偏右 |
| `:VideoPreviewViewBox` | 開啟輸入框，預填目前的 X、Y 和縮放百分比。按 Esc 取消 |

X、Y 以空白分隔，支援小數，四捨五入到小數點後兩位。第三個數字是縮放百分比，限 `zoom.min` 到 `zoom.max` 之間的整數。請直接輸入數字，不用加百分號。超出範圍的輸入不會改變畫面

放大後，資訊列會顯示 `XY 50,50` 之類的位置。方向鍵移到邊界就會停下，可先按數字再按方向鍵。例如預設從中央按 `10<Right>` 會一次移到最右邊。這樣只需重新取圖一次，適合高解析度影片。裁切位置改變時會沿用原有的 FFmpeg 重新定位流程，連續按鍵時可能短暫延遲，有聲影片沿用同一個 mpv

縮放在 100% 或以下時沒有可平移的範圍，方向鍵不改變位置。仍可用指令預設下次放大的位置。用 `<`、`>` 改變縮放會保留 X、Y，按 `=` 則一併恢復到 100% 和中央

若常檢查影片右上角的時間戳記，可將下列設定併入原本的 `setup()`，每次開啟就從右上角放大兩倍，方向鍵每步移動 2.5%

```lua
require('video-preview').setup({
  zoom = { initial = 200 },
  viewbox = { x = 100, y = 0, step = 2.5 },
})
```

#### 只想看清楚細節

按 `K` 可以增加同一顯示區域內的影格像素。預設從 640×360 開始，每按一次依序升到 960×540、1280×720、1920×1080、2560×1440、3840×2160、5120×2880、7680×4320。從初始值按 `J` 則可降到 480×270、320×180

級距依初始寬高等比例計算，受 `max_width` 和 `max_height` 限制。實際影格會依來源比例縮放。提高上限不會補回原始影片缺少的細節，也不會增加終端機視窗的實體像素

建議先按空白鍵暫停，再升到 8K 檢查細節。單張 7680×4320 的 8 位元 RGBA 原始影格約 126.6 MiB，編碼、傳輸及終端機顯示還需要其他記憶體。若畫面延遲、掉幀或未顯示，先按 `R` 回到初始解析度，或按 `J` 降一級。能否即時播放取決於影片、硬體及終端機的圖片容量

#### 讓影片半透明

`alpha = 100` 使用原本的 RGB 輸出。小於 100 時改用 RGBA PNG，將解碼後的 Alpha 通道乘上指定比例。一般影片設為 50 就是半透明，設為 0 會看不到影片，但播放仍會繼續。按數字 `0` 還原設定值，若初始值也是 0，可按 `A` 提高不透明度

透明區域會透出播放器底下的終端機背景。這個設定只影響影片，不改變 Neovim 浮窗、文字、音樂封面或終端機本身的透明度。一般 buffer 已經切換到播放器，因此不會自動透出上一個程式碼 buffer

改變裁切、不透明度或解析度時會重新啟動該影片的 FFmpeg，有聲影片沿用同一個 mpv。暫停時只重新取一張影格。使用預設背景模式時，隱藏中的影片等到再次顯示才重新解碼

每個播放器有自己的設定。同一個 buffer 在多個視窗中共用可視區、縮放、解析度與不透明度，畫面各自置中。再次開啟同一個檔案則使用初始值

### 音訊控制

- `m`　切換靜音，再按一次恢復原音量
- `+`　增加音量，預設每次 5 個百分點
- `-`　減少音量，預設每次 5 個百分點
- `[`　讓聲音提前 50 毫秒
- `]`　讓聲音延後 50 毫秒
- `\`　將影音偏移歸零

純音訊模式支援播放控制及 m、+、-，三個影音偏移鍵只在有聲影片模式生效

若先看到嘴唇動才聽到聲音，按左方括號讓聲音提前

若先聽到聲音才看到嘴唇動，按右方括號讓聲音延後

影片的資訊列開啟時會顯示音量或靜音狀態與偏移毫秒數，調整偏移會讓播放中的影片短暫重新定位

音量只影響本次預覽，不會修改系統音量，重新開啟影片時回到設定值

靜音會保留 mpv 及音訊時鐘，無聲模式完全不啟動 mpv，以上六個音訊按鍵在無聲模式不執行任何操作

## 自訂設定

以下是完整預設值，只需要填入想修改的項目

```lua
require('video-preview').setup({
  language = 'zh_TW',
  display = 'buffer',
  default_keymaps = true,
  keymaps = {},  -- 使用上方的 35 個預設動作，這裡只填需要覆蓋的項目
  mode = 'normal',
  show_info = true,
  fullscreen = {
    initial = false,
    show_info = false,
    background = '#000000',
    preserve_zoom = true,
    hide_cmdline = true,
    zindex = 90,
  },
  osd = {
    enabled = true,
    timeout = 1500,
    position = 'top_right',
    fullscreen_only = true,
  },
  lifecycle = 'window',
  background = { video = 'audio', audio = 'continue' },
  ffmpeg = 'ffmpeg',
  ffprobe = 'ffprobe',
  network = {
    enabled = true,
    timeout = 15000,
    rtsp_transport = 'tcp',
    cache = { enabled = true, max_bytes = 33554432 },
    reconnect = { enabled = true, attempts = 3, delay = 1000 },
    ytdlp = {
      enabled = true, executable = 'yt-dlp', timeout = 60000,
      quality = '720p', playlist = false, thumbnail = true,
    },
  },
  speed = { min = 0.25, max = 4, initial = 1, step = 0.25 },
  fps = 15,
  width = 640,
  height = 360,
  max_width = 7680,
  max_height = 4320,
  zoom = { min = 5, max = 400, initial = 100, step = 10 },
  viewbox = { x = 50, y = 50, step = 5 },
  alpha = 100,
  alpha_step = 10,
  seek = 5,
  cell_ratio = 2,
  check_terminal = true,
  audio = {
    enabled = false,
    backend = 'mpv',
    mpv = 'mpv',
    volume = 80,
    volume_min = 0,
    volume_max = 100,
    volume_step = 5,
    muted = false,
    delay = 0,
    fallback = true,
    cover = true,
  },
})
```

### 顯示方式

`display` 的預設值為 `'buffer'`。在一般視窗中直接使用目前的視窗。若目前視窗啟用了 `winfixbuf`、目前位於浮窗內，或需要保留無法隱藏的修改，則改用分割視窗

也可設為 `'split'`、`'vsplit'`、`'tab'` 或 `'float'`。開啟指令前的 `:horizontal`、`:vertical` 和 `:tab` 可以單次覆蓋設定

例如偏好浮窗，關閉浮窗後仍要保留播放

```lua
require('video-preview').setup({
  display = 'float',
  lifecycle = 'buffer',
})
```

浮窗也使用列在 `:ls` 的 buffer。用 `:b` 仍可在一般視窗顯示同一個播放器。若要同時看多部影片，建議使用分割視窗，避免浮窗互相遮擋

### 初始模式與全螢幕設定

建議直接用 `mode`。若省略它，也可以用 `show_info = false` 預設開啟 `clean`，或用 `fullscreen.initial = true` 直接全螢幕。明確指定的 `mode` 優先。以全螢幕開啟時，`show_info` 決定退出後回到 `normal`（true）或 `clean`（false）

| 設定 | 用途 |
| --- | --- |
| `fullscreen.show_info` | 每次進入全螢幕時是否顯示資訊列。按 `i` 只改變這次的顯示 |
| `fullscreen.background` | 背景色使用 `#RRGGBB`，例如 `'#101820'`。建議啟用終端機真彩色 |
| `fullscreen.preserve_zoom` | 預設沿用目前縮放與可視區位置，退出後也保留調整。設為 false 時，進入改為 100% 並置中，退出恢復先前比例與位置。改變裁切區域時，FFmpeg 需要重新取圖 |
| `fullscreen.hide_cmdline` | 預設暫時將該分頁的 `cmdheight` 設成 0，退出時還原。若命令列或輸入插件有相容性問題，設為 false 保留原本高度 |
| `fullscreen.zindex` | 浮窗層級，整數 1 到 98。預設 90，在說明視窗下方。層級太低可能被其他浮窗遮住 |
| `osd.enabled`、`osd.fullscreen_only` | 控制是否顯示提示，以及是否只在全螢幕顯示 |
| `osd.timeout` | 顯示時間，以正整數毫秒設定 |
| `osd.position` | `top_left`、`top_right`、`bottom_left` 或 `bottom_right` |

插件不會修改全域 `laststatus`、`showtabline` 或 `lazyredraw`。若編輯器設定了全域 `winbar`，`clean` 會隱藏該列文字，Neovim 仍可能保留一行高度

### 背景播放

只要目前分頁有視窗顯示該播放器，就維持前景播放。即使游標在旁邊的程式碼裡，影片也會繼續更新。切到其他分頁或換成其他 buffer 後，若目前分頁已看不到該播放器，才套用背景設定。這裡的背景以 Neovim 視窗為準，不偵測作業系統的應用程式焦點

| 設定 | 行為 |
| --- | --- |
| `background.video = 'audio'`（預設） | 停止該影片的 FFmpeg 解碼。有聲影片沿用 mpv 的時間，無聲影片以單調時鐘推進。切回時重新定位 FFmpeg，已暫停的影片仍維持暫停 |
| `background.video = 'continue'` | 保留影像解碼，只在記憶體保留最新畫面，背景不傳送圖片到終端機 |
| `background.audio = 'continue'`（預設） | 純音訊持續播放，顯示時再更新進度條及封面 |
| `background.video = 'pause'` 或 `background.audio = 'pause'` | 進入背景時自動暫停，重新顯示時自動繼續。原本手動暫停的內容不會自動播放 |

背景預設會節省影像解碼資源，切回影片時需要等 FFmpeg 定位，長關鍵影格間隔的影片可能稍慢。若 ffprobe 無法讀到片長，背景計時無法預先判定影片結尾，建議這類檔案使用 `background.video = 'continue'`

每一個啟用聲音的播放器各有一個 mpv 程序，多個前景影片也會各自解碼。可用 `:VideoPreviewStopAll` 一次釋放全部資源

### 音訊選項

- `enabled`　決定一般預覽影片時是否播放聲音，不影響純音訊檔，也可使用 `audio = true` 或 `audio = false` 作為簡寫
- `cover`　純音訊介面是否顯示內嵌專輯封面，預設開啟
- `backend`　目前支援 mpv
- `mpv`　執行檔名稱或完整路徑，例如 /opt/homebrew/bin/mpv
- `volume`　初始音量，預設 80，若自行指定，必須是上下限內的整數
- `volume_min`、`volume_max`　最低與最高音量，預設為 0 和 100。兩者須為整數，且符合 `0 <= volume_min < volume_max <= 1000`
- `volume_step`　按 `+` 或 `-` 時調整的百分點數，預設 5，可設為 1 至 1000 的整數
- `muted`　以靜音開始有聲預覽，按 m 解除
- `delay`　初始聲音偏移，範圍為負 5000 至正 5000 的整數毫秒，負值提前，正值延後
- `fallback`　找不到 mpv、影片沒有音軌、音訊輸出失敗或 mpv 中途結束時，預設自動改用無聲預覽並在狀態列顯示原因，設為 false 則關閉預覽並提示錯誤

純音訊檔沒有可切換的影片畫面，因此 mpv 無法播放時會關閉預覽並顯示原因

#### 自訂音量範圍與步進

以下設定讓有聲影片與純音訊從 50% 開始，最低 10%、最高 75%，每次調整 3 個百分點

```lua
require('video-preview').setup({
  audio = {
    volume = 50,
    volume_min = 10,
    volume_max = 75,
    volume_step = 3,
  },
})
```

按 `?` 可查看該播放器的步進和上下限。從 74% 按 `+` 會停在 75%，再按 `-` 會降到 72%。靜音鍵 `m` 不受音量下限影響

若省略 `volume`，預設的 80% 會自動調整到最接近的允許值。例如只設 `volume_max = 60` 時，初始音量就是 60%。若明確指定超出範圍的 `volume`，`setup()` 會回報設定錯誤

上限超過 100% 時可使用 mpv 的軟體放大功能。高音量可能造成失真，建議從低音量逐步調高。修改 `setup()` 只影響之後開啟的播放器

### 影像選項

- `ffmpeg` 和 `ffprobe` 可填入執行檔的完整路徑，例如 /opt/homebrew/bin/ffmpeg
- `ffprobe = false` 會停用自動辨識、曲目標籤、內嵌封面和影片長度偵測，這時請使用 `:AudioPreview` 播放純音訊，播放器仍會向 mpv 取得歌曲長度
- `fps` 是每秒預覽影格數，可指定 1 至 60 的整數
- `width` 和 `height` 是初始影格的寬高上限，至少 16 像素，且不可超過對應的 `max_width` 和 `max_height`
- `max_width` 和 `max_height` 控制 `K` 的上限，長邊最多 7680、短邊最多 4320。若主要播放直式影片，可設為 4320 和 7680，並將初始尺寸改為 360×640
- `zoom.min` 可設 1 至 100，`zoom.max` 可設 100 至 400。`zoom.initial` 必須介於兩者之間。`zoom.step` 為每次調整的百分點，可設 1 至 400
- `viewbox.x`、`viewbox.y` 是初始位置，可設 0 至 100。`viewbox.step` 是方向鍵每步移動的百分點，可設 0.01 至 100。三者都會四捨五入到小數點後兩位
- `alpha` 是初始不透明度，可設 0 至 100。`alpha_step` 為每次調整的百分點，可設 1 至 100。影格尺寸、縮放與不透明度設定都使用整數
- `seek` 是每次快進或倒退的秒數，可指定 0.01 至 86400 秒
- `cell_ratio` 是終端機單一字格的高度除以寬度，可指定 0.25 至 8
- `check_terminal` 控制開啟前是否檢查終端機的圖形支援

例如想每次縮放 5 個百分點、最高升到 4K，並以 80% 不透明度開啟影片，可將以下欄位併入原本的設定

```lua
require('video-preview').setup({
  zoom = { step = 5 },
  max_width = 3840,
  max_height = 2160,
  alpha = 80,
  alpha_step = 5,
})
```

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
local ok, movie = video.open('~/Movies/demo.mp4', { audio = true, display = 'vsplit' })
if not ok then return end
local accepted, music = video.open('~/Music/demo.m4a', { audio_only = true })
if not accepted then return end

vim.print(video.list())           -- 每個播放器的狀態，按 buffer 編號排序
vim.print(video.status(movie))    -- 查詢影片
video.toggle(music)               -- 暫停或繼續音樂
video.seek(5, movie)              -- 影片快進 5 秒
video.seek(-5, movie)             -- 影片倒退 5 秒
video.restart(movie)              -- 影片從頭播放
video.hide(movie)                 -- 隱藏影片
video.show(movie)                 -- 回到影片
video.stop(music)                 -- 只停止音樂
-- video.stop_all()               -- 停止所有播放器
```

`open(path, opts)` 接受請求後回傳 `true, bufnr`，找不到檔案等立即錯誤回傳 `false`。媒體偵測與解碼為非同步，`kind` 會從 `loading` 轉成 `audio` 或 `video`。每一次 open 都會建立新播放器，setup 只影響之後新開的播放器

`open` 可指定 `audio = true`、`audio = false`、`audio_only = true`，也可用 `display` 覆蓋單次顯示方式。音量及偏移控制請在 mpv 載入後呼叫

```lua
local video = require('video-preview')
local s = video.status()
if s and s.audio.ready then
  video.mute(s.buf)         -- 切換靜音
  video.volume(5, s.buf)    -- 固定提高 5 個百分點
  video.volume(-s.audio.volume_step, s.buf)  -- 依該播放器的步進降低一級
  video.offset(-50, s.buf)  -- 影片聲音提前 50 毫秒
  video.offset(nil, s.buf)  -- 偏移歸零
end
```

### 從 Lua 控制顯示模式

```lua
local video = require('video-preview')
local ok, buf = video.open('~/Movies/demo.mp4', {
  display = 'vsplit',
  mode = 'clean',
  audio = true,
})
if not ok then return end

-- 以下各行可獨立呼叫，省略 buf 時使用目前或最近的播放器
-- video.set_mode('normal', buf)
-- video.set_mode('clean', buf)
-- video.set_mode('fullscreen', buf)
-- video.enter_fullscreen(buf)
-- video.exit_fullscreen(buf)
-- video.toggle_fullscreen(buf)
-- video.toggle_info(buf)
vim.print(video.status(buf).mode)
```

單次開啟時也可用 `video.open(path, { fullscreen = true })`。單次 `mode` 優先於單次 `fullscreen`，兩者都優先於 setup。對隱藏中的影片呼叫 `enter_fullscreen` 會先將播放器帶回前景

`status()` 的 `mode` 會是 `normal`、`clean` 或 `fullscreen`，`fullscreen` 與 `show_info` 分別表示目前是否全螢幕及是否顯示資訊列。全螢幕時 `win` 和 `wins` 指向全螢幕浮窗，`buf` 仍為原播放器編號。可從浮窗直接用 `video.status(0)` 查詢

### 調整時間與影像

以下函式可以直接指定時間或調整影片。函式依序列出各項用法，可依需求個別呼叫

```lua
local video = require('video-preview')
local s = video.status()
if s then
  video.seek_to('01:30.5', s.buf) -- 跳到 90.5 秒，也接受數值
  -- video.seek_to(nil, s.buf)   -- 顯示時間輸入框
  if s.kind == 'video' then
    video.zoom(-10, s.buf)        -- 縮小 10 個百分點
    -- video.viewbox({ x = 100, y = 0, zoom = 400 }, s.buf)  -- 放大到右上角
    -- video.viewbox('50 50', s.buf)  -- 置中並保留倍率
    -- video.viewbox(nil, s.buf)      -- 開啟座標輸入框
    -- video.pan(-5, 10, s.buf)       -- 向左 5 個百分點、向下 10 個百分點
    video.alpha(-10, s.buf)       -- 降低 10 個百分點的不透明度
    -- video.alpha(nil, s.buf)    -- 還原初始不透明度
    video.quality(1, s.buf)       -- 提高一級解析度
    -- video.zoom(nil, s.buf)     -- 還原為 100%
    -- video.quality(nil, s.buf)  -- 還原開啟時的解析度
  end
end
```

`seek_to` 使用絕對時間，`seek` 使用相對秒數。影片的 `status()` 另外包含 `zoom`（縮放百分比）、`alpha`（不透明度百分比）、`width` 和 `height`（像素上限）

`status().viewbox` 會回傳目前位置的副本，例如 `{ x = 50, y = 50 }`。純音訊沒有此欄位。`video.pan(dx, dy, buf)` 使用相對百分點，不再乘以 `step`，到達邊界時會停在 0 或 100

控制函式的最後一個參數可指定 buffer 編號，省略時使用目前或最近使用的播放器。指定 `0` 時只選目前的 buffer。查無指定播放器時 `status(bufnr)` 回傳 nil

本機狀態包含 `path`、`buf`、`language`（實際使用的 `zh_TW` 或 `en`）、`display`、`lifecycle`、`kind`、`paused`、`ended` 及 `audio`。`wins` 列出目前分頁顯示該 buffer 的視窗，`win` 是其中一個視窗，隱藏時為 nil。`decoding` 表示影片影像解碼工作是否仍在執行。切換視窗後，顯示狀態會在下一輪事件迴圈更新

title、artist、album 分別是標題、演出者與專輯，cover 表示封面目前是否顯示

hidden 表示播放器是否已隱藏，隱藏期間仍可讀取 position、paused 和 ended，cover 此時為 false

position 與 duration 以秒為單位，尚未取得影片長度時 duration 為 nil

audio 包含 enabled、ready、muted、volume、volume_min、volume_max、volume_step、delay、pts 及 error，pts 是 mpv 最近回報的音訊秒數，暫停或尚未取得樣本時可能為 nil

`video.volume(delta, buf)` 直接以整數百分點增減音量，與快捷鍵共用上下限。傳入的 `delta` 不會再乘上 `volume_step`

## 影音同步與記憶體

### 音樂播放器

ffprobe 讀取串流與標籤，辨識為 attached_pic 的封面不會被當成一般影片

需要封面時 FFmpeg 只解碼一次指定圖片串流，將長邊限制為 512 像素，透過標準輸出傳回 PNG 位元組，由 vim.ui.img 顯示

快進、倒退與重播會沿用同一張封面，關閉預覽時釋放圖片、計時器、通訊管線與子程序

沒有封面時不會啟動 FFmpeg 影像解碼程序，進度條直接畫在停用交換檔和復原檔的 Neovim 緩衝區

### 影片播放器

FFmpeg 直接讀取原始影片，透過 image2pipe 把連續的 PNG 資料送到標準輸出

Lua 依照 PNG 區塊長度讀取資料，保留分段內容並在影格完整時一次合併，再把二進位字串交給 vim.ui.img.set 顯示

每個影片播放器一次只排程一張待顯示影格，等待期間暫停讀取管線，讓 FFmpeg 在管線滿時等待

新影格顯示後呼叫 vim.ui.img.del 移除前一張，關閉時只清除這個預覽所持有的圖片

有聲模式另啟動 mpv，只播放音軌，不另開視窗。本機影片與網路直連使用同一份媒體，網站來源則優先使用獨立音軌

Neovim 透過 vim.uv.socketpair 建立匿名雙向通道，將其中一端交給 mpv 的檔案描述符 3 傳送 JSON 控制訊息，無需在磁碟建立 socket 節點

前景播放時等第一張影格和 mpv 都完成定位後開始播放，以音訊時間 audio-pts 校正畫面，兩次回報之間用單調時鐘估算進度

畫面超前時等待，落後時略過過期影格，隨選影片若落後超過一秒則嘗試將 FFmpeg 重新定位到聲音進度

隨選影片暫停時停止 FFmpeg 並暫停 mpv，繼續時依畫面位置和聲音偏移重新定位，若音軌先結束則繼續顯示影片

插件不建立影片副本、暫存 PNG、音訊檔、磁碟影音快取或預覽緩衝區的交換檔，並從子程序環境移除 FFREPORT

mpv 停用使用者設定、自動載入腳本、磁碟快取、播放歷史與離開時儲存進度

作業系統的虛擬記憶體、終端機內部圖片快取、音訊驅動及 Neovim 本身的日誌由各自的程式管理，插件無法保證整台電腦完全沒有磁碟寫入

## 疑難排解

### 沒有封面或無法辨識純音訊

檢查 ffprobe 及 FFmpeg 的執行檔路徑，確認 audio.cover 已開啟，並確認終端機可以顯示圖片

若 ffprobe 停用、缺少或無法辨識串流，請直接執行 `:AudioPreview`，仍可用文字介面播放

### 有畫面但沒有聲音

先用 `:VideoPreviewAudio` 開啟含有音軌的影片，確認狀態列沒有顯示靜音或無聲原因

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

## 版本與變更紀錄

目前已發行 `v0.1.0`，後續變更列在 [CHANGELOG.md](CHANGELOG.md) 的 `Unreleased` 區段。正式發行時依 [Semantic Versioning](https://semver.org/spec/v2.0.0.html) 使用 `MAJOR.MINOR.PATCH`。公開介面包括本文件與 `:help video-preview` 列出的指令、設定、快捷鍵動作名稱及 Lua API。以底線開頭的函式與內部模組不屬於公開介面

## 測試

在專案根目錄執行下列網路整合測試。需要 Python 3、支援 libx264 的 FFmpeg、ffprobe、mpv 和 Neovim。測試用 Python 腳本必須有執行權限

```sh
python3 tests/network.py
python3 tests/live.py
# 選用，需在 PATH 提供 MediaMTX，測試版本為 1.23.0
python3 tests/relay.py
```

`tests/live.py` 用記憶體 HTTP 伺服器測試多畫質 HLS、動態及靜態 DASH、暫停與重連，並模擬 yt-dlp 回傳直播與預告資料。`tests/relay.py` 在本機啟動 MediaMTX 與 FFmpeg 測試訊號，驗證 RTSP 的 TCP、UDP、RTMP、純音訊、無聲播放、程序中斷後的重連與清理。兩者都不需要外部直播網址

測試在記憶體中產生影音，僅監聽 `127.0.0.1` 的隨機連接埠，使用 mpv 的空音訊輸出並攔截終端機傳輸。涵蓋 HTTP 直連、403 備選影音格式、獨立與合併音軌、429 停止重試、分段讀取或舊版相容性、26 分 32 秒長片跳轉、音軌與縮圖、倍速、畫質切換、緩衝、重試、逾時與資源清理。分離音軌和多畫質由測試解析器提供。若已安裝 yt-dlp，另以實際解析器開啟本機 HTML5 網頁。此測試不會連往 YouTube，也不驗證實體喇叭或終端機顯示

在插件根目錄執行。環境檢查測試會模擬外部工具和終端機回應，不需要影音檔案

```sh
nvim --clean -i NONE -l tests/i18n.lua
nvim --clean -i NONE -l tests/help.lua
nvim --clean -i NONE -l tests/health.lua
nvim --clean -i NONE -l tests/keymaps.lua
```

`tests/i18n.lua` 檢查語系欄位、格式符號、語言偵測、設定失敗還原和指令說明。帶入影片與音訊檔時也會檢查不同播放器的語言、提示、全螢幕及快捷鍵分組

`tests/help.lua` 會驗證雙語索引、指令和章節連結，並實際執行 `:help` 跳轉

以下指令測試 PNG 解析、影像處理、無聲影片、有聲影片與純音訊播放器

請選用長度超過 7 秒的本機檔案

- demo.mov 需要有視訊和音訊，silent.mp4 只能有視訊
- cover.m4a 需要內嵌封面，audio-only.mp4 只能有音軌且沒有封面
- 音樂測試可繼續傳入其他有封面的檔案，例如 MP3 及 FLAC
- 測試封面時建議使用短標題與正常大小的終端機視窗

```sh
nvim --clean -i NONE -l tests/run.lua
nvim --clean -i NONE -l tests/render.lua
nvim --clean -i NONE -l tests/run.lua "$HOME/Movies/demo.mov"
nvim --clean -i NONE -l tests/speed.lua "$HOME/Movies/demo.mov" "$HOME/Music/audio-only.mp4"
nvim --clean -i NONE -l tests/audio.lua "$HOME/Movies/demo.mov" "$HOME/Movies/silent.mp4"
nvim --clean -i NONE -l tests/music.lua "$HOME/Music/cover.m4a" "$HOME/Music/audio-only.mp4"
nvim --clean -i NONE -l tests/buffers.lua "$HOME/Movies/demo.mov" "$HOME/Music/audio-only.mp4"
nvim --clean -i NONE -l tests/controls.lua "$HOME/Movies/demo.mov" "$HOME/Music/audio-only.mp4"
nvim --clean -i NONE -l tests/modes.lua "$HOME/Movies/demo.mov" "$HOME/Music/audio-only.mp4"
nvim --clean -i NONE -l tests/viewbox.lua "$HOME/Movies/demo.mov"
nvim --clean -i NONE -l tests/leader.lua "$HOME/Movies/demo.mov"
nvim --clean -i NONE -l tests/i18n.lua "$HOME/Movies/demo.mov" "$HOME/Music/audio-only.mp4"
nvim --clean -i NONE -l tests/keymaps.lua "$HOME/Movies/demo.mov" "$HOME/Music/audio-only.mp4"
```

`tests/render.lua` 使用 FFmpeg 內建測試圖，驗證中央、四角、小數座標的實際裁切像素、PNG 尺寸和 Alpha 值。若要加測 8K 單張影格，可執行下列指令，這項測試不需要外部影片，也不會傳送圖片到終端機

```sh
nvim --clean -i NONE -l tests/render.lua 8k
```

播放測試需要 FFmpeg 與 ffprobe，音訊測試另需 mpv

`tests/keymaps.lua` 不帶檔案時驗證預設鍵、交換、別名、衝突、無效輸入與設定還原。傳入影片和純音訊檔時，還會檢查改鍵、停用、說明內容、浮窗提示、全螢幕及不同播放器之間的設定隔離

`tests/viewbox.lua` 驗證方向鍵次數、直接定位、邊界、暫停、影片結尾、不同播放器的獨立位置，以及全螢幕切換。`tests/leader.lua` 會另啟一個無頭 Neovim，將 Leader 和後續按鍵分開送入，驗證使用者映射、單鍵播放功能，以及 `g` 和 `gf` 共用前綴的行為

`tests/modes.lua` 檢查模式切換、資訊列、OSD 計時與疊放、分割視窗還原、終端機大小變化、播放進度、程序數量、命令列高度與關閉清理。手動確認時可在 Ghostty 或 kitty 內依序按 `i`、`f`、`Space`、`i`、`Esc`，應回到已暫停且沒有資訊列的原視窗

快捷鍵測試會確認 signcolumn、說明視窗、時間輸入、實際 PNG 像素、縮放、不透明度、影音程序與播放器隔離。其他測試包含多播放器並行、相同檔案重複開啟、同一 buffer 多視窗、兩種生命週期、浮窗、讀取時隱藏、切換視窗與分頁、背景播放與暫停、還原影格及封面、停止後釋放子程序

測試攔截終端機圖形資料，音訊測試使用真正的 mpv 搭配虛擬輸出 `--ao=null`，可驗證通訊和播放時間，不會從喇叭發聲
