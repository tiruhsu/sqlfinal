# macOS MySQL 開發環境建置指南

這份指南整理了在 macOS 上一次裝好 **Git CLI、GitHub CLI (`gh`)、Docker Desktop、VS Code** 與 **SQLTools（MySQL/MariaDB 驅動）** 的完整指令，並包含 **GitHub 登入、SSH 設定、專案初始化、`.gitignore` 規範與日常 `pull` / `push` 流程**。

## 1. 安裝核心開發工具

打開 macOS 終端機（Terminal），依序執行以下指令：

```bash
# 1. 若尚未安裝 Homebrew，先安裝（按提示輸入密碼並完成 Xcode Command Line Tools）
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# 2. 安裝 Git CLI、GitHub CLI、Docker Desktop、VS Code
brew install git gh
brew install --cask docker visual-studio-code

# 3. 安裝 VS Code 的 SQLTools 與 MySQL/MariaDB 驅動
code --install-extension mtxr.sqltools
code --install-extension mtxr.sqltools-driver-mysql
```

### 驗證安裝

```bash
git --version && gh --version && code --version && docker --version && docker compose version
code --list-extensions | grep -i sqltools
```

* **預期結果**：所有工具皆能印出版本號，且最後一行會列出 `mtxr.sqltools` 與 `mtxr.sqltools-driver-mysql`。

> **若出現 `code: command not found`**：打開 VS Code，按 `Cmd + Shift + P`，執行 `Shell Command: Install 'code' command in PATH`，再重新執行擴充安裝指令。

---

## 2. 設定 Git 使用者資訊

將引號內的內容替換成你的實際資訊：

```bash
git config --global user.name "你的名字"
git config --global user.email "你的GitHub註冊信箱"
git config --global init.defaultBranch main
```

### 驗證設定

```bash
git config --global --list
```

* **預期結果**：清單中顯示你剛設定的 `user.name`、`user.email` 與 `init.defaultbranch=main`。

---

## 3. 登入 GitHub

### 方法 A：使用 GitHub CLI（推薦，最省事）

```bash
gh auth login
```

依互動畫面選擇：
1. **Account**: `GitHub.com`
2. **Preferred protocol**: `HTTPS`（最穩）或 `SSH`
3. **Authenticate Git with your GitHub credentials**: `Yes`
4. **How would you like to authenticate**: `Login with a web browser`
5. 記下終端機顯示的 8 碼 One-time code，按 `Enter` 開啟瀏覽器，貼上並點選 **Authorize**。

### 驗證登入

```bash
gh auth status
```

* **預期結果**：顯示 `Logged in to github.com` 且已授權 `git` 操作。

### 方法 B：（選用）設定 SSH 金鑰登入

若未來想使用 `git@github.com:...` 免輸密碼連線：

```bash
# 產生 SSH 金鑰（一路按 Enter 即可，或自行設定 passphrase）
ssh-keygen -t ed25519 -C "你的GitHub註冊信箱"

# 啟動 ssh-agent 並加入金鑰到 macOS 鑰匙圈
eval "$(ssh-agent -s)"
ssh-add --apple-use-keychain ~/.ssh/id_ed25519

# 複製公鑰到剪貼簿
pbcopy < ~/.ssh/id_ed25519.pub
```

接著前往 **GitHub Settings → SSH and GPG keys → New SSH key**，貼上剪貼簿內容並儲存。

### 驗證 SSH 連線

```bash
ssh -T git@github.com
```

* **預期結果**：看到 `Hi <你的帳號>! You've successfully authenticated...`。

---

## 4. 啟動 Docker 與 SQLTools 連線參數對照

### 啟動 Docker Desktop

```bash
open -a Docker
```

等待選單列的鯨魚圖示停止動畫後，即可在專案目錄執行 `docker compose up -d`。

### VS Code SQLTools 連線欄位（對應 `mysql-dev` / `app_db`）

| 欄位 | 填寫內容 | 備註 |
| :--- | :--- | :--- |
| **Driver** | MySQL / MariaDB | 需先安裝驅動套件 |
| **Server / Host** | `127.0.0.1` | 建議用 IP 而非 `localhost` |
| **Port** | `3306`（若避埠則填 `3307`） | 對應 `compose.yaml` 對外映射埠 |
| **Username** | `root` 或 `app_user` | 建表改結構建議先用 `root` |
| **Password** | `.env` 內的密碼 | 需與容器首次初始化時一致 |
| **Database** | `app_db` | 填寫後可省略每次手動 `USE app_db;` |

填寫完成後點擊 **Test Connection**，即可在 VS Code 側邊欄展開 `app_db` → `Tables`，並在 `.sql` 檔中框選語句直接執行測試。

---

## 5. Git 專案初始化、同步（Pull / Push）與 `.gitignore`

### 5.1 建立 `.gitignore`（排除敏感設定與系統暫存檔）

在推上 GitHub 前，務必排除 `.env` 與資料庫本地暫存，避免密碼外洩：

```bash
cat <<'EOF' > .gitignore
# 環境變數與帳密（僅保留範本檔）
.env
.env.*
!.env.example

# macOS 系統檔
.DS_Store

# 本機編輯器與暫存
.vscode/*.log
EOF
```

### 5.2 首次初始化並推送到 GitHub

> 執行前請確認已完成 `gh auth login`。

```bash
# 初始化 Git 並建立第一次 commit
git init
git add .
git commit -m "chore: init mysql-dev compose and sql scripts"

# 在 GitHub 建立私有 repo 並直接推送
gh repo create mysql-dev --private --source=. --remote=origin --push
```

* **驗證方式**：執行 `git remote -v` 確認有看到 `origin`，且 GitHub repo 網頁中沒有出現 `.env`。

### 5.3 日常開發：先拉再推（`pull` → `push`）

```bash
# 1. 拉取遠端最新變更（使用 rebase 保持歷史線性）
git pull --rebase origin main

# 2. 檢查狀態、加入變更、提交並推送
git status
git add .
git commit -m "feat: add students table and seed sql"
git push -u origin main
```

* **驗證方式**：`git status` 顯示 `Your branch is up to date with 'origin/main'` 且無未追蹤或未提交的檔案。

### 5.4 常用補充指令

* **只查看遠端進度、暫不合併**：
  ```bash
  git fetch origin
  git log --oneline -n 5 origin/main
  ```
* **建立並推送新分支**：
  ```bash
  git switch -c feat/students-schema
  git push -u origin feat/students-schema
  ```
* **解完 `pull --rebase` 衝突後繼續**：
  ```bash
  git add .
  git rebase --continue
  git push
  ```