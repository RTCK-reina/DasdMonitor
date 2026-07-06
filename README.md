# DasdMonitor

macOS のメニューバーに常駐して **dasd（Duet Activity Scheduler）** を実時間監視する軽量ネイティブアプリ。SwiftUI 製・Electron 不使用。

`dasd` は本来アイドル時ほぼ 0% のはずのバックグラウンド・スケジューラだが、特に macOS のベータや Apple Intelligence / Spotlight の再索引が絡むと、1コアを張り付かせたり数十GBのメモリを抱え込んで暴走することがある。DasdMonitor はそれを一目で検知するための watchdog。

## 機能
- **CPU（全体）** — 全コアに対する割合（Windows Task Manager 方式）
- **メモリ** — `phys_footprint`（Activity Monitor の「メモリ」列と一致。`ps rss` の過小表示を回避）
- **Swap / 稼働時間**
- **CPU% 推移スパークライン**（Swift Charts）
- **メモリ内訳バー**（wired / app / 圧縮 / cache / free）
- **カテゴリ別メモリ** — Apple Intelligence / Spotlight / iCloud / Widgets / Siri… システム系プロセスの RSS 合計
- **アクティビティ・ライブフィード** — `log stream` で dasd の SUBMITTED / CANCELED をリアルタイム表示、カテゴリ色分け
- **負荷判定** 🟢🟡🔴 — 1コア占有・スワップ・submit↔cancel 空回りループを自動検知
- **dasd 再起動ボタン**（`killall dasd`）

## 動作環境
- macOS 13 以降（開発・動作確認は macOS 27 / Apple M5 Pro）
- Apple Silicon / Intel

## インストール（リリースから）
1. [Releases](../../releases) から `DasdMonitor-v1.0.zip` をダウンロードして展開
2. `DasdMonitor.app` を初回だけ **右クリック → 開く**（ad-hoc 署名のため Gatekeeper が警告する）
   - もしくは `xattr -dr com.apple.quarantine /path/to/DasdMonitor.app`
3. メニューバーに `dasd NN%` が出れば成功。クリックでポップオーバー

## 自前でビルド
```sh
./build.sh            # build/DasdMonitor.app を生成
open build/DasdMonitor.app
```
Xcode で開く場合は macOS App（SwiftUI）を作り `DasdMonitorApp.swift` を差し替え、**Signing & Capabilities から App Sandbox を外す**（外さないと `ps` / `vm_stat` / `log` を起動できずデータが取れない）。

## 設計メモ
- **CPU 表示は全コア基準**だが、**暴走判定は 1コア基準**で行う。全体 6% 表示でも 1コアを張り付かせていれば 🔴 を出す（watchdog として見逃さないため）。
- **メモリはフットプリント**。`ps rss` は圧縮・swap されたページを数えず、dasd を実際の 1/50 以下に見せることがある。
- **カテゴリ別メモリは RSS ベース**（全プロセスのフットプリント取得は重いので）。圧縮で膨れる系は相対的に小さく出る点に注意。

## 豆知識：dasd の電源ゲーティング
dasd はエネルギー予算でジョブを出し入れする。**電源を挿すと**「電池を気にせず全部やっていい」と判断して重い索引ジョブを一斉ディスパッチ → 消費が膨らみ、**抜くと**省電力モードで遅延・throttle → メモリが一気に解放される。ログの `duetactivityscheduler:energybudgeting` がその証拠。

## License
MIT © 2026 RTCK
