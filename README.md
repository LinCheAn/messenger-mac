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
  <a href="#changelog">Changelog</a>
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

## Changelog

<details>
<summary><strong>v1.9.2</strong> · 修正懸浮泡泡的圖片檢視</summary>

開啟圖片時會顯示關閉按鈕。在懸浮泡泡中關閉圖片後，不再出現色塊，也能正常捲動聊天室。

</details>

<details>
<summary><strong>v1.9.1</strong> · 加快懸浮泡泡開啟速度</summary>

釘選的聊天室會先在背景載入，其他泡泡共用已載入的頁面切換對話。這個版本也移除了泡泡左上角的「跳到主要內容」按鈕，並改善訊息預覽的外觀與穩定度。

</details>

<details>
<summary><strong>v1.9.0</strong> · 懸浮泡泡訊息預覽</summary>

在「設定」的「懸浮泡泡」下方勾選「收合時在泡泡旁預覽新訊息，取代系統通知」。預覽沿用「通知內容」設定，點一下即可展開對話，5 秒後自動消失。

</details>

<details>
<summary><strong>v1.8.0</strong> · 懸浮泡泡（Beta）與聊天室側欄設定</summary>

在設定中啟用懸浮泡泡，用主視窗的圖釘加入最多 5 個聊天室。首次開啟時會等對話就緒再顯示，收合後保留草稿。聊天室側欄也會記住上次的顯示設定。

</details>

<details>
<summary><strong>v1.7.0</strong> · 自動檢查更新、加快通知跳轉</summary>

每天自動檢查新版，也可以從「Messenger」選單手動檢查。點通知時會優先從已載入的聊天列表開啟對話，若已在該聊天室，畫面會保持不變。

</details>

<details>
<summary><strong>v1.6.1</strong> · 修正通知漏顯示表情符號</summary>

收到訊息回應時，通知預覽會顯示對方使用的表情符號。

</details>

<details>
<summary><strong>v1.6.0</strong> · 可指定主要帳號</summary>

設為主要帳號後，該帳號的通知會隱藏帳號名稱，其他帳號仍會顯示。這個版本也改善了訊息預覽。

</details>

<details>
<summary><strong>v1.4.0</strong> · 在標題列切換帳號與開啟設定</summary>

從視窗右上角的下拉選單切換帳號，或點齒輪開啟獨立的設定視窗。

</details>

<details>
<summary><strong>v1.3.0</strong> · 調整通知隱私、減少重複通知</summary>

可以控制通知預覽要顯示多少訊息內容，也減少了同一則訊息重複跳出通知的情況。

</details>

<details>
<summary><strong>v1.0.0</strong> · 提供 Apple Silicon 安裝檔</summary>

下載 DMG 後，將 Messenger 拖到「應用程式」即可安裝。

</details>

[查看所有 GitHub Releases](https://github.com/LinCheAn/messenger-mac/releases) · [建置、測試與發布指南](DEVELOPMENT.md)
