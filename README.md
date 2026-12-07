# RunPod AI開発環境ワンライナーセットアップ

このリポジトリを Fork / Clone して好みにカスタマイズし、RunPod の **Container Start Command に 1 行貼るだけ** で、Pod 起動直後から **Git / GitHub CLI・CUDA PyTorch・`uv`・LLM ツール・AI コーディングエージェント（Claude Code / Codex / Antigravity CLI `agy`）** がすべて使える状態で立ち上がります。

- **維持費 $0（Network Volume 不要）**: Pod 起動時に GitHub から取得してセットアップするため、Pod を落としている間のストレージ課金（$0.07/GB/月）やデータセンター固定の制約がありません。
- **即ログイン・即プッシュ**: `GH_TOKEN` と `GIT_CONFIG_*` により、`gh auth login` や `git config` を 1 回も叩かずに `git commit` / `git push` / `gh` が通ります。
- **Remote-SSH / 非対話プロセス対応**: `~/.bashrc` 1行目・`~/.ssh/environment`・`/etc/environment`・`/etc/profile.d` へ自動伝播するため、ローカルのエディタ（Antigravity / VS Code / Cursor）から Remote-SSH 接続した直後からすべての環境変数と CLI が認識されます。

---

## クイックスタート（3 ステップ）

### Step 1: リポジトリを Fork（またはそのまま利用）

自分用にパッケージや `tmux.conf` をカスタムしたい場合は、このリポジトリを Fork してください（そのまま使うこともできます）。

### Step 2: RunPod Pod Template に Secrets / 環境変数を設定

トークン類は平文ではなく **RunPod Secrets** に登録し、`{{ RUNPOD_SECRET_<NAME> }}` 形式で Pod Template の Environment Variables に設定します（テンプレート全体は [`config/env.example`](config/env.example) を参照）。

#### Git / GitHub / SSH

| 環境変数名 | 設定値の例 | 役割 |
| --- | --- | --- |
| `GH_TOKEN` | `{{ RUNPOD_SECRET_GH_TOKEN }}` | `gh` 認証トークン（`GITHUB_TOKEN` も自動補完） |
| `GIT_CONFIG_COUNT` | `3` | `GIT_CONFIG_*` 項目数 |
| `GIT_CONFIG_KEY_0` / `VALUE_0` | `user.name` / `Your Name` | Git ユーザー名（Author / Committer 両方） |
| `GIT_CONFIG_KEY_1` / `VALUE_1` | `user.email` / `you@example.com` | Git メールアドレス |
| `GIT_CONFIG_KEY_2` / `VALUE_2` | `credential.helper` / `!gh auth git-credential` | HTTPS `git push` / `clone` を `GH_TOKEN` で自動認証 |
| `GH_PROMPT_DISABLED` | `1` | `gh` の対話待ちハング防止（未指定時もデフォルト `1`） |
| `GIT_TERMINAL_PROMPT` | `0` | Git のパスワード入力待ち防止（未指定時もデフォルト `0`） |
| `PUBLIC_KEY` | `ssh-ed25519 AAAA...` | RunPod 公式イメージの SSH 公開鍵 |

#### ML / LLM / AIエージェント

| 環境変数名 | 設定値の例 | 役割 |
| --- | --- | --- |
| `HF_TOKEN` | `{{ RUNPOD_SECRET_HF_TOKEN }}` | Hugging Face トークン（`HUGGING_FACE_HUB_TOKEN` も自動補完） |
| `WANDB_API_KEY` | `{{ RUNPOD_SECRET_WANDB_API_KEY }}` | Weights & Biases API キー |
| `OPENAI_API_KEY` | `{{ RUNPOD_SECRET_OPENAI_API_KEY }}` | OpenAI / Codex CLI 用 API キー |
| `ANTHROPIC_API_KEY` | `{{ RUNPOD_SECRET_ANTHROPIC_API_KEY }}` | Anthropic / Claude Code 用 API キー |
| `GEMINI_API_KEY` | `{{ RUNPOD_SECRET_GEMINI_API_KEY }}` | Gemini API キー |

### Step 3: Container Start Command を設定

RunPod の Pod Template にある **Container Start Command**（Docker Command）に、以下のいずれか 1 行を設定します（Fork した場合は `nusu-github/runpod-init` をご自身のリポジトリに置き換えてください。失敗時も必ず `/start.sh` へフォールバックして SSH が立ち上がる設計です）。

- **最短ワンライナー（Public リポジトリ・`--async` 高速起動）**
  先に環境変数・SSH 設定だけ数秒で通して `/start.sh` を起動し、ツール導入はバックグラウンド（`/workspace/.runpod-env/setup.log`）で進めます：
  ```bash
  bash -c 'git clone --depth 1 https://github.com/nusu-github/runpod-init.git /tmp/rp-setup && exec bash /tmp/rp-setup/init.sh --async /start.sh; exec /start.sh'
  ```
  ※ すべてのツールが入りきってから起動したい場合は `--async` を外してください。

- **`bootstrap.sh` 経由（`git` 未導入の素の Ubuntu イメージにも対応）**
  ```bash
  bash -c 'curl -fsSL https://raw.githubusercontent.com/nusu-github/runpod-init/main/bootstrap.sh -o /tmp/rp_boot.sh && exec bash /tmp/rp_boot.sh --repo https://github.com/nusu-github/runpod-init.git --async /start.sh; exec /start.sh'
  ```

- **Private フォークで利用する場合**
  ```bash
  bash -c 'curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" https://raw.githubusercontent.com/nusu-github/runpod-init/main/bootstrap.sh -o /tmp/rp_boot.sh && exec bash /tmp/rp_boot.sh --repo https://github.com/nusu-github/runpod-init.git --async /start.sh; exec /start.sh'
  ```

---

## お好みのカスタマイズ方法

### 1. 環境変数だけで切り替える（Fork なしでも可）

Pod Template の Environment Variables を変えるだけで挙動を調整できます：

| 環境変数名 | デフォルト | 説明 |
| --- | --- | --- |
| `RUNPOD_SETUP_MODULES` | `base,ml,llm,agents` | 有効にするモジュール（`base`, `ml`, `llm`, `agents`, `all`, `none`） |
| `RUNPOD_EXTRA_ENV_VARS` | `""` | 追加で各シェル・SSH へ伝播したい環境変数名（カンマ区切り） |
| `RUNPOD_INSTALL_VLLM` | `0` | `1` にすると分離 venv に `vllm` を導入 |
| `RUNPOD_INSTALL_WANDB` | `1` | `0` にすると `wandb` CLI をスキップ |
| `RUNPOD_INSTALL_CLAUDE` | `1` | `0` にすると Claude Code をスキップ |
| `RUNPOD_INSTALL_CODEX` | `1` | `0` にすると OpenAI Codex CLI をスキップ |
| `RUNPOD_INSTALL_ANTIGRAVITY` | `1` | `0` にすると Antigravity CLI (`agy`) をスキップ |
| `RUNPOD_PIP_BREAK_SYSTEM_PACKAGES` | `1` | Ubuntu 24.04 の PEP 668 対策（`0` で無効） |

### 2. Fork したリポジトリを編集して自分仕様にする

- **入れたい apt パッケージを増やす**: [`modules/10-base.sh`](modules/10-base.sh) の `apt_install_if_missing` に追記
- **tmux のキーバインドを変える**: [`config/tmux.conf`](config/tmux.conf) を編集
- **独自のセットアップを足す**: `modules/` や [`init.sh`](init.sh) を編集して push するだけで、次回の Pod 起動から即反映されます

---

## Network Volume（任意オプション）

普段は Network Volume なし（維持費 $0）で運用できますが、巨大なモデルキャッシュや Claude/Codex/Antigravity の対話ログイン状態（`~/.claude`, `~/.codex`, `~/.gemini`）を Pod 削除後も残したい場合は、Network Volume を `/workspace` にマウントしてください。**同じスクリプトのまま**、自動的に `/workspace/.runpod-env` へキャッシュ・ツール・設定が永続化されます。

---

## モジュール一覧

```text
.
├── init.sh                 # メインエントリーポイント（同期 / --async 対応）
├── bootstrap.sh            # git 未導入環境対応のクローン＆起動ラッパー
├── verify.sh               # 起動後の環境・認証・CUDA・CLI 一括チェック
├── config/
│   ├── env.example         # Pod Template 用 環境変数・Secrets リファレンス
│   └── tmux.conf           # デフォルト tmux 設定
├── lib/common.sh           # PID 1 回収、冪等ブロック更新、apt 管理など共通処理
├── modules/
│   ├── 00-env.sh           # 環境変数回収・トークン相互補完・多経路書き出し・sshd 設定
│   ├── 10-base.sh          # git, gh, tmux, ripgrep, fd, jq, htop など基本 CLI
│   ├── 20-ml.sh            # uv 導入、PEP 668 対応、システム PyTorch 継承 mkvenv
│   ├── 30-llm.sh           # hf CLI, wandb, (任意) 分離 venv の vLLM
│   └── 40-agents.sh        # Node.js 22+ LTS, Codex, Claude Code, Antigravity CLI (`agy`), 設定永続化
└── scripts/
    └── install_vllm.sh     # vLLM を独立 venv へ導入するスタンドアロンスクリプト
```

---

## 起動後の確認とトラブルシューティング

Pod 起動後、ターミナルで以下を実行するとすべての項目を一括チェックできます：

```bash
/tmp/rp-setup/verify.sh
# (bootstrap.sh 経由で /workspace にクローンされた場合は /workspace/runpod-setup/verify.sh)
```

### よくある落とし穴と対策

- **Windows で編集したスクリプトが `bad interpreter` / `\r` エラーになる**
  - 本リポジトリは [`.gitattributes`](.gitattributes) で `*.sh` を `LF` 固定にしています。エディタの改行設定も `LF` にしておくと安全です。
- **Ubuntu 24.04 の `pip install` が `externally-managed-environment` で失敗する**
  - `20-ml.sh` が `PIP_BREAK_SYSTEM_PACKAGES=1` を設定するため回避されます。プロジェクトごとに分けたい場合は `mkvenv /workspace/my-venv` を使うと、システム上の CUDA 対応 PyTorch を再ダウンロードせずに仮想環境を作れます。
- **PAM `/etc/environment` で `#` や `"` を含む環境変数が切れる**
  - Linux-PAM の `pam_env` は `#` 以降をコメントとして扱い、`\"` エスケープにも対応していません。`00-env.sh` は `#` や `"` を含む変数を `/etc/environment` から自動除外し、`~/.runpod_env` および `~/.ssh/environment` 経由で安全に読み込ませます。
- **`sshd_config` の `Match` ブロックによる SSH 起動失敗**
  - `00-env.sh` は `PermitUserEnvironment yes` を `sshd_config` の **1行目** に挿入し、`sshd -t` で事前検証して失敗時は自動ロールバックします。
