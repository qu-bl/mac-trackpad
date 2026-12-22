# 极简触控板 · Mac Trackpad

用 iPhone、iPad、Android 或鸿蒙设备控制 Mac，支持触控板手势和键盘输入。

[使用帮助](docs/support.md) · [隐私政策](docs/privacy.md) · [反馈问题](https://github.com/qu-bl/mac-trackpad/issues)

## 直接安装

[下载 Android 1.0（132）](https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/MinimalTrackpad-1.0-132.apk)　·　[下载 Mac 0.1.96（90）](https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/TouchMac-0.1.96-90.zip)　·　[SHA-256 校验值](downloads/SHA256SUMS.txt)

- **Android** 需要 Android 8.0 或更新版本。直接安装 APK 即可，触控板和键盘永久免费。此包使用发行签名，无法覆盖不同签名的调试包。
- **Mac** 支持 Apple 芯片和 Intel，需 macOS 26.6 或更新版本。已使用 Developer ID 签名并通过 Apple 公证。解压后把 TouchMac 拖入「应用程序」，启动并授予辅助功能权限。
- **连接** 首次使用请用数据线连接，在 Mac 菜单栏核对并登记设备。拔线后可自动通过同一局域网或蓝牙重连。Android 8 至 11 支持有线和局域网。Android 和鸿蒙的局域网接收需要 Mac 的 /usr/bin/python3。

<details>
<summary>保留给 iPhone 和 iPad 的旧版配套端</summary>

[下载 Mac 配套端 0.1.93（87）](https://raw.githubusercontent.com/qu-bl/mac-trackpad/70080a661c5a59715508c58bacb6a8b3150653c6/downloads/TouchMac-0.1.93-87.zip) · [SHA-256](https://raw.githubusercontent.com/qu-bl/mac-trackpad/70080a661c5a59715508c58bacb6a8b3150653c6/downloads/TouchMac-0.1.93-87.zip.sha256)。需要 macOS 26.6 或更高版本，支持 Apple 芯片和 Intel。已通过 Apple 公证。

</details>

| 平台 | 源码与构建入口 |
| --- | --- |
| iOS、iPadOS | [TouchPhone](Apple/Sources/PhoneApp.swift) · [Xcode 工程](Apple/TouchPadTrial.xcodeproj) |
| Android | [客户端与构建说明](Mobile/android/) |
| HarmonyOS NEXT | [客户端与构建说明](Mobile/harmony/) |
| macOS | [TouchMac](Apple/Sources/MacApp.swift) · [USB 和无线连接](Apple/HostTools/) |
| 共享组件 | [手势、键盘、3D 渲染和页面](Mobile/shared/) · [手势模型生成脚本](Scripts/prepare.py) |

## 自行构建

在 Mac 上克隆仓库并生成 3D 手势资源。此步骤仅使用 Python 3.9 或更新版本的标准库，可离线完成。

```sh
git clone https://github.com/qu-bl/mac-trackpad.git
cd mac-trackpad
python3 Scripts/prepare.py
open Apple/TouchPadTrial.xcodeproj
```

1. 在 Xcode 中选择自己的签名团队，修改 TouchMac 和 TouchPhone 的 Bundle ID。开发环境使用 Xcode 27.3，Mac 工程的最低系统版本为 macOS 26.6。
2. **Mac** 选择 TouchMac 的 Debug 方案并运行。在系统设置里给自己构建的接收端开启辅助功能。菜单栏只运行一个接收端。Debug 与 Release 均包含多平台接收端。
3. **iOS / iPadOS** 选择 TouchPhone 和已信任的设备运行。首次使用数据线连接，在 Mac 菜单栏登记设备。自建配置免提醒。
4. **Android** 按[安卓说明](Mobile/android/README.md)安装 SDK 和 JDK 后，在仓库根目录执行 `PAD_SELF_BUILT=1 bash Mobile/android/build.sh` 构建免提醒版本。省略环境变量可体验「千机百变」支持页。安卓版没有支付入口。
5. **鸿蒙** 执行 `python3 Mobile/harmony/sync.py`，再用 DevEco Studio 打开 `Mobile/harmony` 并配置自己的签名。默认关闭商店接入，免费使用且免提醒。
6. **安卓与鸿蒙配对** 请使用支持 USB 配件模式的设备和可传输数据的线缆。升级到有线信任版本后需重新插线登记一次。不要公开凭据或签名文件。

## 验证

在仓库根目录先执行上面的资源生成命令，再用 Node.js 22.13 或更新版本运行以下检查。

```sh
node Mobile/tests/guide.cjs
node Mobile/tests/gestures.cjs
node Mobile/tests/keyboard.cjs
node Mobile/tests/hand-transition.cjs Apple/Artwork/GestureHand
node Mobile/tests/app.cjs
node Mobile/harmony/tests/bridge.mjs
node Mobile/harmony/tests/store.mjs
```

## 源码和素材

公开版本使用独立生成的 3D 手势模型和代码绘制的键盘，外观与发行版本可能有差异。仓库不含第三方原始手模、产品参考照片、签名私钥和个人配对信息。

仓库根目录的 `TouchPad.xcodeproj` 与 `Sources` 保留早期 Apple 版，当前多平台开发请使用 [Apple](Apple/) 和 [Mobile](Mobile/)。旧版构建方式见[原说明](https://github.com/qu-bl/mac-trackpad/blob/ca6abcbeee6e54b41344dd7fb169319f11100129/README.md)。

构建源码已公开。代码许可证尚未选定，项目未因此授予再分发权。GitHub 标志仍遵循 GitHub 自己的使用规范，见[GitHub 标志使用声明](Mobile/shared/GitHubLogo-Notice.txt)。

反馈问题时，请注明应用版本、系统版本、连接方式和复现步骤。反馈公开可见，请勿附上设备标识、配对凭据、输入内容或购买收据。
