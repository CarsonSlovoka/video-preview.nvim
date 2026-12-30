# Changelog

本檔記錄 video-preview.nvim 對使用者有影響的變更，格式參考 [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)，正式發行時採用 [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

## v0.2.0

### Added

- 支援 YouTube 公開直播、HLS 與 MPEG-DASH 直播和回放、RTSP 攝影機及 RTMP 直連。新增 `:VideoPreviewLive {URL}`、`open()` 的 `live`、`rtsp_transport` 與 `network.rtsp_transport`，RTSP 預設 TCP，亦可選 UDP
- 新增直播狀態、加入後經過時間、`status().live`、`status().source.live` 與 `protocol`。按 Space 暫停並斷線，再按一次重新加入，按 r 重新解析來源。直播固定 1 倍速，不保留時移內容
- 新增雙語 `:help video-preview-live`、直播診斷、HLS／DASH 與 MediaMTX 整合測試
- 終端機診斷支援有聲影片 `av` 與純音訊 `audio`，檢查 mpv 音訊時間戳。`status().source` 新增 `audio_request_size` 和 `audio_fallbacks`。網路影片因音訊失敗改為無聲播放時會提示原因
- 新增 `scripts/check-video.lua`，可在終端機用這份外掛無聲測試開頭與指定時間點。`status().source` 新增 `request_size` 和 `fallbacks`
- 影片及純音訊支援動態調速。按 `,`、`.` 減速或加速，`s` 輸入自訂倍速，Backspace 回到 1 倍。可用 `:VideoPreviewSpeed`、`speed()`、`open()` 和 `setup()` 指定倍速，`status().speed` 回報目前值
- 原有四個開啟指令與 `open()` 可播放 HTTP(S) 影音直連，另可透過選用的 yt-dlp 解析 YouTube、Shorts 及其他網站的公開單片隨選影音
- 新增 `network` 設定，可調整逾時、記憶體預讀、重試與來源畫質。網站純音訊播放優先使用獨立音軌，可顯示縮圖
- 新增 `S`（`source_quality`）和 `source_quality()`，切換隨選影音來源畫質時保留播放位置、暫停狀態及音量。原有 `J`、`K`、`R` 仍控制解碼輸出尺寸
- 新增 `open_under_cursor()`、`open_clipboard()`、`status().source` 和雙語 `:help video-preview-network`

### Changed

- `S` 也能切換 ffprobe 從 HLS／DASH 偵測到的來源高度。直播切換後重新加入，隨選影音沿用原有的播放控制。快捷鍵說明會隱藏直播無法使用的操作
- `:checkhealth video-preview` 檢查 FFmpeg 和 ffprobe 的 HLS、DASH、RTSP 與 RTMP 支援。游標和剪貼簿可開啟 RTSP 與 RTMP 播放網址
- 網站解析逾時獨立為 `network.ytdlp.timeout`，預設 60 秒。只傳回播放必要資訊，並分別提示解析逾時、資訊過大、存取受限及憑證驗證失敗
- 網路播放遇到緩衝時協調影像與音訊，斷線後可重新解析，隨選影音嘗試從原位置繼續，直播重新加入。網路來源在公開狀態中省略完整網址
- 開啟指令保留 URL 中的百分比編碼與片段，並保留本機路徑補全。`:checkhealth video-preview` 新增網路協定與選用工具檢查

### Fixed

- 修正 mpv 無法跟隨部分 HLS／DASH 分段的問題。RTMP 直播音訊透過 FFmpeg 與匿名通道交給 mpv，避免播放器開播時嘗試跳轉而卡住
- 修正網站音軌遺漏 HTTP 分段提示的問題，依 mpv 支援設定 libavformat 與 curl。音軌遇到 403、載入或定位失敗時可在重試上限內切換音訊格式，保留原影片畫質。mpv 明確回報 429 或憑證錯誤時停止音訊重試
- FFmpeg 支援分段讀取時採用 yt-dlp 的 HTTP 影像分段提示，保留同畫質備選格式，避免首幀前遇到 HTTP 403 時反覆選回同一份串流。區分頁面與影像遭拒的訊息，解析或解碼明確收到 HTTP 429 時停止自動重試
- 修正部分長片解析超過 15 秒或因完整分段表過大而無法開始播放的問題。設定 HTTP 代理時允許 FFmpeg 的 HTTPS 通道，保留 TLS 驗證

## v0.1.0

### Added

- 可在 Neovim 以 `:VideoPreview` 預覽本機影片，或用 `:AudioPreview` 播放純音訊。支援內嵌封面、曲目資訊與進度條
- 可同時開啟多個播放器，各自控制背景播放、暫停、跳轉、音量與影音偏移
- 影片提供一般、精簡和全螢幕模式，支援縮放、平移可視區、調整解碼解析度和不透明度
- 可用 `keymaps` 自訂、停用或替同一動作指定多個按鍵。按 `?` 查看目前播放器可用的快捷鍵
- 新增 `language` 選項，可在 `setup()` 設定繁體中文、英文或自動偵測，也可在 `open()` 單獨指定一個播放器的語言
- 新增 Neovim 雙語說明，可用 `:help video-preview@zh` 或 `:help video-preview@en` 查閱指令、設定、快捷鍵與 Lua API

### Changed

- 指令說明、播放器提示、錯誤訊息和 `:checkhealth video-preview` 改用共用語系檔。未指定語言時維持繁體中文
- 快捷鍵說明依媒體類型和音訊狀態篩選動作，翻譯文字可獨立調整

### Fixed

- 修正 `setup()` 設定全螢幕後可能改到預設值的問題。設定驗證失敗會保留原設定，再次呼叫空白的 `setup()` 也能回到一般模式
