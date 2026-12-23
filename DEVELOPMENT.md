# Development

## Build from Source

需要 **macOS 14 或以上版本**及 **Xcode Command Line Tools**。如果還沒裝過開發工具，請先在「終端機」執行 `xcode-select --install`，等安裝完成後再繼續。

```bash
git clone https://github.com/LinCheAn/messenger-mac.git
cd messenger-mac
./build.sh
open build.noindex
```

如果已經下載專案，直接在專案目錄執行最後兩行即可。每次建置都會清空並重建 `build.noindex/`。

首次建置會下載並校驗 Sparkle 2.11.0，快取在 `.sparkle/`。

## Packaging & Release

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

工作流程優先採用 releases/v版本號.md，未提供時由 GitHub 產生說明，驗證簽章後同時發布 DMG 和 appcast.xml。正式版依標籤換算 CFBundleVersion，次版本號和修訂號各限三位數。本機測試可執行 `./package.sh`，將說明存到 `build.noindex/notes.txt` 後執行 `bash appcast.sh`。第一次含 appcast.xml 的正式版上線前，檢查更新可能會回報找不到清單。

執行 `./package.sh` 產生 `build.noindex/Messenger-arm64.dmg`。預設使用本機簽章。若已設定 Developer ID Application 憑證及 notarytool 鑰匙圈描述檔，請設定環境變數 `SIGN_IDENTITY` 和 `NOTARY_PROFILE` 再執行。

推送格式為 `v1.0.0` 的版本標籤後，GitHub Actions 會執行測試、打包並建立 GitHub Release。預設發布未公證版本。若需公證，請在推送標籤前設定下列 Actions secrets，並將 Actions 變數 `APPLE_SIGNING` 設為 `true`。啟用後簽章或公證失敗會中止發布。

- `CERT_P12_BASE64` 和 `CERT_PASSWORD` 為含私鑰的 Developer ID Application 憑證檔（Base64 編碼的 .p12）與匯出密碼。
- `APPLE_ID`、`APPLE_TEAM_ID` 和 `APPLE_APP_PASSWORD` 為 Apple 帳號、團隊 ID 和 App 專用密碼。

## Testing & Architecture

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
