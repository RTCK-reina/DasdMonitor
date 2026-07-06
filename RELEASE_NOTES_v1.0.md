# DasdMonitor v1.0

macOS メニューバー常駐の dasd watchdog、初回リリース。

## 同梱物
- `DasdMonitor-v1.0.zip` — ビルド済み `DasdMonitor.app`（Apple Silicon / ad-hoc 署名）

## インストール
1. `DasdMonitor-v1.0.zip` を展開
2. `DasdMonitor.app` を初回だけ **右クリック → 開く**（未公証のため Gatekeeper が警告する）
   - もしくは `xattr -dr com.apple.quarantine DasdMonitor.app`
3. メニューバーの `dasd NN%` をクリックしてポップオーバー表示

## 機能
CPU（全体%）／ メモリ（phys_footprint）／ Swap ／ CPU% 推移グラフ ／ メモリ内訳バー ／ カテゴリ別メモリ ／ dasd アクティビティのライブフィード ／ 🟢🟡🔴 負荷判定 ／ dasd 再起動ボタン。

## 既知の制限
- **ad-hoc 署名のみ**（未公証）。他機で開くには上記 Gatekeeper 回避が必要。
- カテゴリ別メモリは RSS ベース（圧縮ぶんは過小に出る）。
- 開発・動作確認は macOS 27 / Apple M5 Pro。

MIT © 2026 RTCK
