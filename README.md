# Messenger for macOS（自製版）

把 facebook.com/messages 包成原生 Mac App：多帳號、系統通知、Dock 未讀數、關掉視窗仍在背景收訊息。需要 macOS 14 以上。

## 建置
1. 需要 Xcode Command Line Tools：`xcode-select --install`
2. 在這個資料夾執行 `./build.sh`
3. 安裝：`cp -R build/Messenger.app /Applications/`

第一次開啟會要你登入 Facebook 和允許通知。

## 功能
- 多帳號：選單列「帳號」→「新增帳號…」，每個帳號的登入資料各自獨立、同時在線；⌥⌘1、⌥⌘2… 切換，所有帳號的通知都會收到（通知副標題會顯示是哪個帳號）
- 網頁通知 → macOS 通知（附對方大頭貼），點通知會跳到該聊天
- Dock 圖示顯示未讀數
- ⌘W 只是隱藏視窗，App 繼續在背景收訊息；⌘Q 才是真的結束
- 精簡介面：隱藏 Facebook 頂部列（App 選單可開關）
- 外部連結用預設瀏覽器開、下載存到「下載項目」、支援視訊通話
- ⌘R 重新載入、⌘= / ⌘- / ⌘0 縮放、⌘⇧H 回聊天首頁

## 注意
- 如果沒有通知：先用 App 選單的「傳送測試通知」確認系統通知有開，再到 Facebook 的訊息設定確認桌面通知是開啟的。
- 未讀數讀自網頁標題的「(N)」，Facebook 可能把一般通知也算進去。
- 每次重新 build 簽章都會改變，macOS 可能會再問一次通知或相機權限。
- 想開機自動啟動：系統設定 → 一般 → 登入項目，加入 Messenger。
