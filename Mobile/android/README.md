# 极简触控板 · Android

[Android 144 · APK](https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/MinimalTrackpad-1.0-144.apk) · [Mac 144 · 镜像版 ZIP](https://github.com/qu-bl/mac-trackpad/releases/download/v1.0-144/TouchMac-1.0-144.zip) · [Mac 136 · 已公证 DMG](https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg)

首次构建请在仓库根目录运行 `python3 Scripts/prepare.py`。Mac 端使用 [Apple](../../Apple/) 中 TouchMac 的 Debug 方案。

支持 Android 8.0 及以上，建议保持 Android System WebView 为最新版本。包名为 io.bolin.trackpadusb，使用已有测试签名构建时可以原位更新同签名的调试版。

## 连接

使用[安卓镜像](../../Mirror/README.md)请下载 144 版电脑端。手机内复制的 Mac 下载地址仍指向已公证的 136 版。Mac 144 已用 Developer ID 签名，尚未公证。

1. 在 Mac 上启动同一版本源码构建的 TouchMac，首次使用请允许辅助功能。
2. 用支持数据传输的 USB 线连接手机和 Mac。若 Android 提示连接 USB 配件，请允许访问。两端应用建立有线连接后自动信任。设备必须支持 Android Open Accessory。
3. 拔线后优先通过同一局域网的 Wi‑Fi 自动重连。Android 12 及以上还可在 Wi‑Fi 不可用时自动尝试低功耗蓝牙，首次使用蓝牙时请允许「附近的设备」。拒绝后可在系统设置中为本应用开启该权限。Android 8 至 11 仅支持 USB 和 Wi‑Fi。
4. 根据屏幕指引练习手势，十指按住呼出键盘，五指按住说话、松手输入。已发布的 135 安装包仍用五指呼出键盘。展开并跨越 Surface Duo 的两块屏幕时，键盘独占一半，另一半才响应触控板输入。单屏使用手机布局，平板使用带边框的收窄触控区。

安卓版无商店商品和支付渠道，不能扣款或产生买断订单。连接后在触控板和教学页自动请求侧边防误触，系统保留的返回桌面和通知栏区域仍可使用。

听写需要 Android 12 或更新版本、系统提供的端侧中文识别服务和麦克风权限。授权后请重新按住。接收文字时，请使用[Mac 配套端 1.0（136）](https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg)或 [Linux USB 接收端](../../Linux/README.md)。

## 构建与自测

用 `PAD_SELF_BUILT=1 bash build.sh` 构建免提醒的自用版。默认构建保留「千机百变」支持页，应用内没有永久关闭选项。

手势教学使用本地 WebGL 2 实时绘制软陶小手，18 个动作与 OK 手势共用一套网格。使用 node ../tests/hand-transition.cjs 检查动作插值、前后台、横竖屏和图形上下文恢复。公开工程使用由 Scripts/prepare.py 生成的独立手势模型。

需要 JDK、Android SDK Platform 36、Build Tools 36.0.0、Bash、zip、shasum。默认从 Android Studio 的 JBR 目录读取 JDK，或设置 JAVA_HOME。SDK 使用 ANDROID_SDK_ROOT，也可分别指定 PAD_ANDROID_JAR 和 PAD_BUILD_TOOLS。

在本目录运行 bash build.sh。脚本打包 ../shared 中的界面、手势模型和开源声明。安卓和鸿蒙默认共用免费支持页。APK 文件名使用清单中的版本号和构建号。默认在 ~/.android/bolin-pad 生成独立的本地调试密钥，不能用于商店发行。设置 PAD_KEYSTORE 后可通过标准输入提供已有测试密钥的口令。请勿将密钥放进源码包或提交到仓库。

运行 bash tests.sh 需 Python 3、OpenSSL 及仓库里的 Apple 工程。测试覆盖帧编码、越界输入、USB 连接报文、局域网 TLS 验证与重连，以及蓝牙认证、加密和分片。测试使用临时证书和本机回环地址，不控制电脑。蓝牙射频、USB 拔插、铰链和系统多指冲突需在真机上验证。

## 发行构建

通过本机私密环境提供 PAD_KEYSTORE、PAD_ALIAS 和 PAD_SIGNING_PASSWORD。运行 `PAD_RELEASE=1 bash build.sh` 生成发行 APK。配置 BUNDLETOOL 指向本机的 bundletool.jar 时，还会生成并验证签名 AAB。密钥、口令和 AAB 请留在本地。使用自己的签名构建的版本无法覆盖其他签名的同名安装包。
