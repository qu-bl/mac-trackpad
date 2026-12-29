<div align="center">

<a href="https://qu-bl.github.io/mac-trackpad/"><img src="docs/assets/icon.png" alt="极简触控板" width="88"></a>

# 极简触控板 · Mac Trackpad

**[GPLv3 开源](LICENSE) · 可自行构建 · [美术素材保留全部权利](ARTWORK.md)**

用 iPhone、iPad、Android 或鸿蒙设备控制 Mac。五指按住说话、十指按住呼出键盘。在 Mac 或 [Linux](Linux/README.md) 上打开安卓镜像，直接用鼠标和键盘操作手机。

> **构建 144**　Mac 可以从安卓系统「文件」拖出文件和文件夹。在桌面或访达松手后才开始复制，进度显示在菜单栏。[开启镜像与拖出文件](Mirror/README.md) · [手势和权限](docs/support.md#常用操作)

**[访问官网，查看 3D 手势演示 →](https://qu-bl.github.io/mac-trackpad/)**

[直接安装](#直接安装) · [自行构建](#自行构建) · [使用帮助](docs/support.md) · [隐私政策](docs/privacy.md) · [反馈问题](https://github.com/qu-bl/mac-trackpad/issues)

</div>

## 直接安装

[Android 144 · APK](https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/MinimalTrackpad-1.0-144.apk)　·　[Mac 144 · ZIP](https://github.com/qu-bl/mac-trackpad/releases/download/v1.0-144/TouchMac-1.0-144.zip)　·　[Linux 144 · DEB](https://github.com/qu-bl/mac-trackpad/releases/tag/v1.0-144)　·　[Mac 136 · 已公证 DMG](https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg)　·　[SHA-256 校验值](docs/downloads/SHA256SUMS.txt)

- **Android** 需要 Android 8.0 或更新版本。直接安装 APK 即可，触控板和键盘永久免费。此包使用发行签名，无法覆盖不同签名的调试包。
- **Mac** 支持 Apple 芯片和 Intel，需 macOS 26.6 或更新版本。镜像功能需要 Mac 和 Android 两端都更新到 144。Mac 144 使用原 Developer ID 签名，尚未公证，macOS 可能阻止首次打开。只用触控板和键盘可选已公证的 136 版。退出旧版后解压 ZIP 或打开 DMG，将 TouchMac 拖入「应用程序」。
- **Linux** 在 Debian 13 上按处理器架构选择 amd64 或 arm64 包。[安装和构建](Linux/README.md) · [136 版安装包和对应源码](downloads/linux/)
- **连接** 打开两端应用，首次用 USB 数据线连接后自动信任。拔线后可自动通过同一局域网或蓝牙重连。Android 8 至 11 支持有线和局域网。Android 和鸿蒙的局域网接收需要 Mac 的 /usr/bin/python3。

[Google Play 封闭测试报名](https://qu-bl.github.io/mac-trackpad/beta/) · Google Play 封测版与上方 APK 分开发布。用同一 Google 账号加入测试群组，再到 Google Play 确认参加。已有资格可直接确认。仅加群或直装 APK 不计入封测。

## 源码版本

四端源码共用 [VERSION](VERSION)。鸿蒙商店包使用三段式版本号，四端构建号保持一致。变更版本后运行 `python3 Scripts/version.py`，同步 iOS、macOS、Android 和鸿蒙的工程配置。运行 `python3 Scripts/version.py --check` 可核对一致性。上方下载链接和封测版本以实际发布的安装包为准。

## 源码目录

| 平台 | 源码与构建入口 |
| --- | --- |
| iOS、iPadOS | [TouchPhone](Apple/Sources/PhoneApp.swift) · [Xcode 工程](Apple/TouchPadTrial.xcodeproj) |
| Android | [客户端与构建说明](Mobile/android/) |
| HarmonyOS NEXT | [客户端与构建说明](Mobile/harmony/) |
| macOS | [TouchMac](Apple/Sources/MacApp.swift) · [USB 接收](Apple/HostTools/aoa_transport.c) · [局域网接收](Apple/Sources/android_wifi.py) |
| Android 镜像 | [Mac 与 Linux 镜像说明](Mirror/README.md) · [Linux 原生接收端](Linux/) |
| 共享组件 | [手势、键盘、3D 渲染和页面](Mobile/shared/) · [手势模型生成脚本](Scripts/prepare.py) |

## 自行构建

在 Mac 上克隆仓库并生成自建版图标和 3D 手势资源。此步骤仅使用 Python 3.9 或更新版本的标准库，可离线完成。

```sh
git clone https://github.com/qu-bl/mac-trackpad.git
cd mac-trackpad
python3 Scripts/prepare.py
open Apple/TouchPadTrial.xcodeproj
```

1. 在 Xcode 中选择自己的签名团队，修改 TouchMac 和 TouchPhone 的 Bundle ID。开发环境使用 Xcode 27.3，Mac 工程的最低系统版本为 macOS 26.6。
2. **Mac** 选择 TouchMac 的 Debug 方案并运行。在系统设置里给自己构建的接收端开启辅助功能。菜单栏只运行一个接收端。Debug 与 Release 均包含多平台接收端。
3. **iOS / iPadOS** 选择 TouchPhone 和已信任的设备运行。首次使用数据线连接，按系统提示允许访问。自建配置免提醒。
4. **Android** 按[安卓说明](Mobile/android/README.md)安装 SDK 和 JDK 后，在仓库根目录执行 `PAD_SELF_BUILT=1 bash Mobile/android/build.sh` 构建免提醒版本。省略环境变量可体验「千机百变」支持页。安卓版没有支付入口。
5. **鸿蒙** 执行 `python3 Mobile/harmony/sync.py`，再用 DevEco Studio 打开 `Mobile/harmony` 并配置自己的签名。触控板和键盘永久免费，与安卓共用可跳过的「千机百变」支持页。自建免提醒版可用 `PAD_SELF_BUILT=1 python3 Mobile/harmony/sync.py`。
6. **安卓与鸿蒙配对** 请使用支持 USB 配件模式的设备和可传输数据的线缆。在 Mac 设备列表点「移除」会立即断开并清除该设备在 Mac 上的凭据。若要再次信任，拔线重插即可。不要公开凭据或签名文件。

### Mac 面板资源

自建版默认使用代码绘制的面板。如有可用的实物图，可在本机 `Apple/Artwork/KeyboardReference/` 放入 `AppleMagicKeyboard-MXCK3.png` 和 `AppleMagicTrackpad-MXK93.png`，也可用 Xcode 构建设置 `TOUCHMAC_PANEL_ARTWORK_DIR` 指定目录。两张图均应为 1200 × 1200 的 PNG，裁切位置应与 `RemoteKeyboard.swift` 一致。该本地目录不提交到 Git。

使用原应用标识打包时，构建会在签名前核验整组图片的校验值。缺图或版本不符会中止构建。Mac 面板与连接逻辑共用同一个 TouchMac 目标。

## 验证

在仓库根目录先执行上面的资源生成命令，再用 Node.js 22.13 或更新版本运行以下检查。

```sh
python3 Scripts/version.py --check
zsh Apple/Tests/run-mobile.zsh
zsh Apple/Tests/mirror-drag.zsh
python3 Apple/Tests/store-access.py
bash Mobile/android/tests.sh
node Scripts/site.mjs
node Mobile/tests/guide.cjs
node Mobile/tests/gestures.cjs
node Mobile/tests/keyboard.cjs
node Mobile/tests/hand-transition.cjs Apple/Artwork/GestureHand
node Mobile/tests/app.cjs
node Mobile/harmony/tests/core.mjs
node Mobile/harmony/tests/dictation.mjs
python3 -B Linux/test_receiver.py
node Mobile/harmony/tests/bridge.mjs
node Mobile/harmony/tests/transport.mjs
python3 Mobile/harmony/tests/loopback.py
```

## 官网维护

官网位于 `docs/`，从仓库根目录运行 `python3 -m http.server --directory docs 8000` 可在本地预览。手势文案跟随移动端，修改后运行 `node Scripts/site.mjs --write`。发布前运行 `node Scripts/site.mjs` 检查手势顺序、页面链接与安装包。官网使用独立的展示图片与视频，不读取 App 手模。

只在 `main` 分支修改官网。维护者将修改推送到 `main` 后可运行 `sh Scripts/publish-site.sh`。脚本比对远端分支，只把已提交的 `docs/` 目录发布到 `gh-pages`，内容相同时跳过。

## 源码和素材

自建版离线生成独立的占位图标和示例 3D 手模，使用代码绘制的键盘。发行版采用授权手模制作的动画，手势逻辑一致，外观有差异。仓库不含第三方原始手模、产品参考照片、签名私钥和个人配对信息。

本项目自有代码按 [GNU GPL 第 3 版](LICENSE)（`GPL-3.0-only`）开源。可以查看、修改和自行构建。对外分发受该许可约束的修改版时，须按 GPLv3 授权，并按许可要求提供对应源码。

**只开放代码，不授权复用官方美术素材。** 图标、手模、动画、图片、视频和品牌不随代码授权。未经许可不得提取、复用或再分发。详见[美术素材与品牌](ARTWORK.md)。

反馈问题时，请注明应用版本、系统版本、连接方式和复现步骤。反馈公开可见，请勿附上设备标识、配对凭据、输入内容或购买收据。
