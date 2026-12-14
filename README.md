# Wine ARM64EC + FEX builds

非公式の Wine ARM64EC・FEX Linux ARM64 ビルドです。公式ソースから GitHub Actions でビルドし、Tailscale 経由で VPS にデプロイします。

## 初期バージョン

- Wine: `11.23`
- FEX: `FEX-2612.1`
- LLVM-MinGW: `20261202`

## 動作

- 毎時17分に最新安定版を確認
- 定期確認では、Wine または FEX に変更がある場合だけ FEX・LLVM-MinGW・Wine を ARM64 でビルド
- 手動実行も既定では更新時だけビルドし、`force_build=true` の場合は指定タグを強制再ビルド
- Wine は `i386,x86_64,aarch64,arm64ec` を有効化し、32bit x86 アプリにも対応
- FEX ネイティブ実行環境は Ampere A1 / Neoverse N1 向けに最適化し、SVE 非混入を検査
- FEX 公式手順で `libwow64fex`・`libarm64ecfex` もビルド
- GitHub Release に ARM64EC アーカイブと SHA-256 を公開
- VPS1・VPS2 へ順番にデプロイ
- 成功した場合だけ `.wine-fex-versions` を更新
- 現在版と直前版を保持し、失敗時は復旧
- Wine Prefix・FEX 設定・ユーザーアプリは対象外

## 必要な GitHub Secrets

- 1台目: `VPS_HOST`、`VPS_USER`、`VPS_PORT`、`VPS_SSH_KEY`、`VPS_HOST_KEY`
- 2台目: `VPS2_HOST`、`VPS2_USER`、`VPS2_PORT`、`VPS2_SSH_KEY`、`VPS2_HOST_KEY`
- 共通: `TS_OAUTH_CLIENT_ID`、`TS_OAUTH_SECRET`

`VPS_HOST`・`VPS2_HOST` には各 VPS の Tailscale IPv4 アドレスを設定してください。`VPS_HOST_KEY`・`VPS2_HOST_KEY` には、それぞれの `/etc/ssh/ssh_host_ed25519_key.pub` を設定します。

## ファイル

- `.github/workflows/build-wine-fex.yml`: バージョン解決・ビルド・Release・デプロイ
- `scripts/build-wine-fex.sh`: FEX と Wine ARM64EC のビルド・梱包
- `scripts/deploy-wine-fex.sh`: VPS への導入・検証・復旧
- `.wine-fex-versions`: 最後に成功したバージョン

## 注意

- Wine・FEX のプロセス動作中はデプロイを中止します。停止後に再実行してください。
- FEX の一般的な x86-64 Linux 実行には RootFS が必要です。必要な場合は `FEXRootFSFetcher` で取得してください。
- `.wine`・`~/.config/fex-emu`・Windows アプリ・ライセンスキーはアーカイブに含めません。
