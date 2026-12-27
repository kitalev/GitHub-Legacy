![GitHub Legacy アイコン](Resources/Icon@2x.png)

# GitHub Legacy

![Platform](https://img.shields.io/badge/platform-iOS%202%2B-lightgrey)
![Arch](https://img.shields.io/badge/arch-armv6%20%7C%20armv7%20%7C%20arm64-lightgrey)
![Language](https://img.shields.io/badge/language-Objective--C-blue)
![Build](https://img.shields.io/badge/build-Theos-orange)
[![Release](https://img.shields.io/github/v/release/kitalev/GitHub-Legacy)](https://github.com/kitalev/GitHub-Legacy/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-kitalev-26A5E4?logo=telegram&logoColor=white)](https://t.me/kitalev)

[English](README.md) · [Русский](README.ru.md) · **日本語**

---

iOS 2.0 以降に対応した軽量なネイティブ GitHub クライアントです。リポジトリ、README、issue、プルリクエスト、コミット、リリースを、Safari も、古いバージョンではもう動作しない公式アプリも使わずに閲覧できます。

## 機能

- リポジトリの閲覧、トレンドプロジェクトの探索、名前・トピック・ユーザーによる検索
- レンダリングされた README、issue、プルリクエスト、完全なコミット履歴の表示
- 写真やファイルを添付した issue の作成
- コードファイル内の検索
- 検索画面での最近開いたリポジトリの表示
- リリースアセット（`.deb`、`.ipa`、ソースアーカイブなど）をデバイスに直接ダウンロード
- リポジトリへのスター付けとユーザーのフォロー、スター付きリポジトリのリリース情報をまとめた専用タブ
- ユーザー名とパスワード、Google アカウント、GitHub デバイスログイン、またはトークンによるサインイン
- ライトテーマとダークテーマ、アプリ内での英語／ロシア語の切り替え
- Unicode 絵文字フォントを持たない iOS 5 より前のバージョンでの絵文字表示：README、issue、コミット内の絵文字を [Twemoji](https://github.com/jdecked/twemoji) の画像で表示

## 対応デバイス

| アーキテクチャ | iOS | デバイス |
|---|---|---|
| `armv6`（32 ビット） | 2.0–4.2.1 | iPhone 2G、3G · iPod touch 第 1・第 2 世代 |
| `armv7`（32 ビット） | 3.0–10.x | iPhone 3GS、4、4S、5、5c · iPod touch 第 3・第 4・第 5 世代 · iPad 1、2、3、4、iPad mini |
| `arm64`（64 ビット） | 7.0 以降 | iPhone 5s およびそれ以降のすべての iPhone · iPod touch 第 6・第 7 世代 · iPad Air 以降、iPad mini 2 以降、すべての iPad Pro |

インストールするパッケージ：

| パッケージ | 脱獄の種類 | 主な iOS | 内容 |
|---|---|---|---|
| `GitHubLegacy_*_rootful_iOS2-14.deb` | rootful（Cydia、unc0ver、checkra1n、Taurine、palera1n rootful） | 2.0–14.x（iPhone 12 まで）、A8–A11 の rootful 15–16 にも対応 | `armv6` + `armv7` + `arm64`、Safari Tweak は `arm64e` にも対応 |
| `GitHubLegacy_*_rootless_iOS15+.deb` | rootless（Dopamine、palera1n rootless） | 15.0 以降 | `arm64`、Safari Tweak は `arm64e` にも対応 |
| `GitHubLegacy_*.ipa` | なし（TrollStore、AltStore、Sideloadly、Plume Impactor） | 対応するすべてのバージョン | `armv6` + `armv7` + `arm64`、Safari Tweak なし |

## インストール

### リポジトリから（推奨）

Cydia、Sileo、Zebra、または Installer にリポジトリを追加します：

```
https://kitalev.github.io/repo/
```

- **Cydia：** ソース → 編集 → 追加
- **Sileo / Zebra：** ソース → `+`

その後、**GitHub Legacy** を検索してインストールします。アップデートは、ほかのパッケージと同じようにパッケージマネージャーを通じて配信されます。

### 最新リリースから（.deb）

1. [最新リリース](https://github.com/kitalev/GitHub-Legacy/releases/latest)から、脱獄の種類に合った `.deb`（`rootful` または `rootless`、上の表を参照）をダウンロードします。
2. `.deb` ファイルをデバイスに置きます（例：`/var/mobile/`）。
3. iFile または Filza で `.deb` を見つけてタップし、`Install` を押します。

またはターミナルから：

```bash
dpkg -i GitHubLegacy_2.2_rootful_iOS2-14.deb    # rootful
dpkg -i GitHubLegacy_2.2_rootless_iOS15+.deb    # rootless
```

### 最新リリースから（.ipa）

[最新リリース](https://github.com/kitalev/GitHub-Legacy/releases/latest)から `.ipa` をダウンロードし、TrollStore、AltStore、Sideloadly、Plume Impactor、または AppSync Unified を導入した Filza / iFile でインストールします。サイドロードツールを使う場合、脱獄は不要です。

- iOS 16 以降では、サイドロードしたアプリにデベロッパモードが必要です：設定 → プライバシーとセキュリティ → デベロッパモード。
- `.ipa` は独自のバンドル ID（`com.githublegacy.ipa`）を使用するため、`.deb` 版と並べてインストールできます。サインイン情報はそれぞれ個別に保持されます。

> **注意：** 一部の iOS 10.x デバイスでは、`.ipa` のインストール中に Filza がクラッシュすることがあります。その場合は、代わりに `.deb` をインストールする（上記参照）か、`.ipa` に別のサイドロードツールを使用してください。

## ビルド

**Theos** が必要です。`THEOS` にインストール先のパスを設定してください：

```bash
export THEOS=/opt/theos
```

さらに、以下も必要です：

- iOS をターゲットとする Clang ツールチェーン（例：`$THEOS/toolchain/linux/iphone/bin`）
- `$THEOS/sdks/` 以下の `iPhoneOS9.3.sdk` — Makefile はこれを使ってビルドし、`armv6` 対応のコピーを自動的に生成します
- 各パッケージ用のバイナリ形式の `Info.plist` を準備するための Python 3

`Info.plist` の `MinimumOSVersion` により、アプリの実行は iOS 2.0 以降に制限されます。

```bash
# rootful .deb (iphoneos-arm: armv6 + armv7 + arm64)
make clean
make package FINALPACKAGE=1 PACKAGE_VERSION=2.2

# rootless .deb (iphoneos-arm64, installs under /var/jb)
make clean
make package FINALPACKAGE=1 PACKAGE_VERSION=2.2 THEOS_PACKAGE_SCHEME=rootless

# .ipa (regular app, sideloadable)
make clean
make ipa FINALPACKAGE=1 PACKAGE_FORMAT=ipa
```

ビルドされた `.deb` と `.ipa` は `.theos/packages/` に出力されます。
rootful 版の `.deb` は、インストール時にホーム画面のアイコンを選択します。
IPA のビルドでは、対応するすべての iOS バージョン向けに、光沢のあるアイコンを使った `GitHubLegacy_2.2.ipa` が生成されます。

## アンインストール

### Cydia、Sileo、または Zebra から

ほかのパッケージと同じように削除するだけです。

### ターミナルから

```bash
dpkg -r com.githublegacy.app
```

## ライセンス

[MIT](LICENSE)

絵文字画像：[Twemoji](https://github.com/jdecked/twemoji)、© Twitter, Inc およびその他のコントリビューター、[CC-BY 4.0](https://creativecommons.org/licenses/by/4.0/) ライセンス。iOS 5 より前のバージョンでのみ、jsDelivr から読み込まれます。
