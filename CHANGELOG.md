# Changelog

本檔記錄 video-preview.nvim 對使用者有影響的變更，格式參考 [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)，正式發行時採用 [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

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
