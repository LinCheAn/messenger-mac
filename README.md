<p align="center">
  <img src="assets/banner.png" alt="Messenger for macOS" width="100%">
</p>

<p align="center">
  <strong>A lightweight, unofficial Facebook Messenger client for macOS.</strong>
</p>

<p align="center">
  <a href="#features">Features</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#accounts--notifications">Accounts &amp; Notifications</a> ·
  <a href="#keyboard-shortcuts">Keyboard Shortcuts</a> ·
  <a href="#faq">FAQ</a> ·
  <a href="#development">Development</a>
</p>

Stay signed in to multiple accounts, receive native notifications, and jump straight into conversations without opening your browser. Keep receiving messages in the background and track unread conversations directly from your Dock.

Built with Swift, AppKit, and WebKit. This project is not affiliated with Meta.

## Features

- **多個 Facebook 帳號同時在線**：例如「工作」與「私人」，各自保存登入資料。
- **標題列帳號切換器**：從視窗右上角的下拉選單直接切換帳號。
- **原生 macOS 通知**：點一下通知就會切換到對應帳號，並優先透過已載入的聊天列表開啟對話，減少整頁重載造成的跳轉延遲。已開啟的對話不重載，列表找不到時改用已驗證的聊天室網址。
- **自動檢查更新**：每 24 小時檢查 GitHub 正式版。查看更新說明並確認安裝後，Messenger 會驗證簽章、安裝並重新啟動。
- **通知內容可調整**：只顯示「收到新訊息」、顯示傳送者，或顯示傳送者與訊息內容。
- **關掉視窗仍在背景收訊**：<kbd>⌘ W</kbd> 只隱藏視窗，<kbd>⌘ Q</kbd> 才會結束 App。
- **Dock 未讀數**：加總所有帳號的未讀聊天數，並扣除一般 Facebook 通知。
- **精簡介面**：隱藏 Facebook 頂部列，畫面只留聊天內容。

## Installation

適用於 **Apple Silicon（M 系列）與 macOS 14 以上版本**。不需安裝 Xcode。

**[下載 Messenger-arm64.dmg](https://github.com/LinCheAn/messenger-mac/releases/latest/download/Messenger-arm64.dmg)** · [查看發布紀錄](https://github.com/LinCheAn/messenger-mac/releases)

首次安裝或從 v1.6.1 或更早版本升級時，請先結束舊版，打開 DMG，將 Messenger 拖到「應用程式」。從 v1.7.0 起，可選「Messenger → 檢查更新…」，也可以在「設定 → 一般」關閉每日自動檢查。

請查看發布紀錄中的公證狀態。未經 Apple 公證的版本可能被 macOS 阻擋。

開啟 Messenger，登入 Facebook 並允許 macOS 通知。點視窗右上角的齒輪（或按 <kbd>⌘ ,</kbd>）打開設定，按 **傳送測試通知**，確認能收到一則測試訊息通知。通知要顯示多少內容，可以在同一頁的「通知內容」選擇。

## Accounts & Notifications

| 想做什麼 | 操作方式 |
| --- | --- |
| 同時使用兩個帳號 | 選擇「帳號 → 新增帳號…」，取名為「工作」或「私人」，再登入另一個 Facebook 帳號。每個帳號各自保存登入資料。 |
| 辨認訊息來自哪個帳號 | 有多個帳號時，通知副標題會顯示帳號名稱。點一下通知即可切換帳號。 |
| 只看聊天內容 | 預設會隱藏 Facebook 頂部列。需要用到它時，到「設定 → 一般」取消勾選「精簡介面」。 |
| 登出或移除帳號 | 「登出」會清除登入資料並保留帳號位置。「移除」也會從選單刪除該項目，至少會保留一個帳號位置。 |

一般外部連結會交給預設瀏覽器開啟，下載的附件會存到「下載項目」。視訊或語音通話需要相機或麥克風權限，請依提示允許。

## Keyboard Shortcuts

| 快捷鍵 | 功能 |
| --- | --- |
| <kbd>⌥ ⌘ 1</kbd> 至 <kbd>⌥ ⌘ 9</kbd> | 依選單順序切換前九個帳號 |
| <kbd>⌘ 1</kbd> | 叫回主視窗 |
| <kbd>⇧ ⌘ H</kbd> | 回到聊天首頁 |
| <kbd>⌘ R</kbd> | 重新載入目前帳號的頁面 |
| <kbd>⌘ =</kbd> / <kbd>⌘ -</kbd> / <kbd>⌘ 0</kbd> | 放大、縮小、恢復原始大小，套用到所有帳號 |
| <kbd>⌘ W</kbd> | 隱藏主視窗，保留背景收訊 |
| <kbd>⌘ Q</kbd> | 結束 App，停止背景收訊 |

## FAQ

<details>
<summary><strong>測試通知和聊天通知都收不到，該從哪裡檢查？</strong></summary>

先在「設定 → 一般」按「傳送測試通知」。

- **測試通知也沒出現**：到「系統設定 → 通知 → Messenger」確認允許通知，並檢查專注模式。
- **只有聊天通知沒出現**：檢查 Facebook 訊息設定中的桌面通知，然後按 <kbd>⌘ W</kbd> 收起視窗再測試。當你正在使用該帳號的主視窗時，App 會略過這個帳號的聊天通知。

需要進一步排查時，可從「設定 → 一般 → 打開診斷紀錄」查看通知權限與送出狀態。

</details>

<details>
<summary><strong>為什麼點通知有時只會切換帳號？</strong></summary>

網頁提供的通知通常能透過原本的點擊事件開啟對話。重新整理後，若事件已失效，App 會嘗試使用通知提供的有效聊天網址。

如果網頁沒有送出通知，App 會等待約兩秒，再依標題或未讀數變化補發提醒。這類提醒沒有聊天室連結。若經常收到重複提醒，可以到「設定 → 一般」取消勾選「補發通知」。

</details>

<details>
<summary><strong>Dock 數字為什麼和聊天室不一致？</strong></summary>

App 從網頁標題讀取數字，再扣除能辨識的一般 Facebook 通知。頁面語言、網頁改版或背景更新延遲都可能影響結果。可以先切換到該帳號，按 <kbd>⌘ R</kbd> 重新載入。

</details>

<details>
<summary><strong>如何在登入 Mac 後自動啟動？</strong></summary>

在「系統設定 → 一般」中找到「登入項目」，將「應用程式」裡的 Messenger 加入登入時開啟的清單。

</details>

## Privacy & Permissions

- **診斷紀錄**存放在 `~/Library/Logs/Messenger/events.log`，記錄啟動、權限與通知狀態，不寫入帳號名稱或訊息內文。舊版的 `debug.log` 可能仍含私人訊息，新版不會讀取或刪除它。回報問題時請勿直接上傳舊紀錄。
- **網頁通知**只接受指定 Facebook 與 Messenger 網域的 HTTPS 主頁面。大頭貼只從限定來源下載，逾時就改送純文字通知。
- **影音權限**由 WebKit 提示。嵌入頁面或未列入允許清單的網域可能無法使用通話功能。

## Development

### Build from Source

需要 **macOS 14 或以上版本**及 **Xcode Command Line Tools**。如果還沒裝過開發工具，請先在「終端機」執行 `xcode-select --install`，等安裝完成後再繼續。



```bash
git clone https://github.com/LinCheAn/messenger-mac.git
cd messenger-mac
./build.sh
open build
```

如果已經下載專案，直接在專案目錄執行最後兩行即可。每次建置都會清空並重建 `build/`。

### 檢查更新

從 1.7.0 起，選「Messenger → 檢查更新…」查看最新正式版及發布說明。預設每 24 小時由 Sparkle 自動檢查，可在「設定 → 一般」關閉。確認安裝後由 Sparkle 替換程式並重新啟動。舊版需先手動安裝一次。首次建置會下載並校驗 Sparkle 2.11.0，快取在 `.sparkle/`。

### Packaging & Release

發布前須先在 GitHub Actions 設定 repository secret `SPARKLE_PRIVATE_KEY`，對應 Info.plist 的 SUPublicEDKey。私鑰保存在本機登入鑰匙圈，帳號為 `local.linchean.messenger-mac`。在已登入並有管理權限的 GitHub CLI 環境，可用以下指令設定。請勿將私鑰貼到聊天、提交到版本庫或寫入日誌。

```bash
(
  set -e
  umask 077
  tmp=$(mktemp -d)
  trap 'rm -f "$tmp/key"; rmdir "$tmp"' EXIT
  .sparkle/2.11.0/bin/generate_keys --account local.linchean.messenger-mac -x "$tmp/key"
  gh secret set SPARKLE_PRIVATE_KEY --repo LinCheAn/messenger-mac < "$tmp/key"
)
```

工作流程優先採用 releases/v版本號.md，未提供時由 GitHub 產生說明，驗證簽章後同時發布 DMG 和 appcast.xml。正式版依標籤換算 CFBundleVersion，次版本號和修訂號各限三位數。本機測試可執行 `./package.sh`，將說明存到 `build/notes.txt` 後執行 `bash appcast.sh`。第一次含 appcast.xml 的正式版上線前，檢查更新可能會回報找不到清單。

執行 `./package.sh` 產生 `build/Messenger-arm64.dmg`。預設使用本機簽章。若已設定 Developer ID Application 憑證及 notarytool 鑰匙圈描述檔，請設定環境變數 `SIGN_IDENTITY` 和 `NOTARY_PROFILE` 再執行。

推送格式為 `v1.0.0` 的版本標籤後，GitHub Actions 會執行測試、打包並建立 GitHub Release。預設發布未公證版本。若需公證，請在推送標籤前設定下列 Actions secrets，並將 Actions 變數 `APPLE_SIGNING` 設為 `true`。啟用後簽章或公證失敗會中止發布。

- `CERT_P12_BASE64` 和 `CERT_PASSWORD` 為含私鑰的 Developer ID Application 憑證檔（Base64 編碼的 .p12）與匯出密碼。
- `APPLE_ID`、`APPLE_TEAM_ID` 和 `APPLE_APP_PASSWORD` 為 Apple 帳號、團隊 ID 和 App 專用密碼。

### Testing & Architecture

在專案根目錄執行 `./test.sh`，即可測試網頁來源、聊天網址、未讀加總、通知去重與 JavaScript 點擊事件。實際背景收訊和通話仍需登入後驗證。

| 檔案 | 用途 |
| --- | --- |
| [main.swift](Sources/main.swift) | 視窗、帳號、選單、通知與 Dock 徽章 |
| [Settings.swift](Sources/Settings.swift) | 標題列帳號切換、齒輪按鈕與設定視窗 |
| [Scripts.swift](Sources/Scripts.swift) | 網頁通知、標題監聽與精簡介面 |
| [Policy.swift](Sources/Policy.swift) | 來源驗證、聊天網址與補發通知規則 |
| [Avatar.swift](Sources/Avatar.swift) | 通知大頭貼下載與附件處理 |
| [Tests/main.swift](Tests/main.swift) | 自動化測試 |

標題改變時會立即更新未讀數，另每 5 秒核對一次。一般通知數會在標題變動時及每 15 秒檢查。為維持背景收訊，專案仍使用一項非公開的 WebKit 偏好設定，更新 macOS 後可能失效。
