# 极简触控板 · Android 1.0（133）

[下载安装包](https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/MinimalTrackpad-1.0-133.apk) · [Mac 配套端](https://raw.githubusercontent.com/qu-bl/mac-trackpad/main/downloads/TouchMac-0.1.96-90.zip)

首次构建请在仓库根目录运行 `python3 Scripts/prepare.py`。Mac 端使用 [Apple](../../Apple/) 中 TouchMac 的 Debug 方案。

支持 Android 8.0 及以上，建议保持 Android System WebView 为最新版本。包名为 io.bolin.trackpadusb，使用已有测试签名构建时可以原位更新同签名的调试版。

## 连接

1. 在 Mac 上启动 TouchMac 0.1.96（90），首次使用请允许辅助功能。
2. 用支持数据传输的 USB 线连接手机和 Mac。在 Mac 的设备管理中登记手机，并在 Android 提示连接 USB 配件时允许。首次使用或从旧版升级，均需插线完成一次信任。设备必须支持 Android Open Accessory。
3. 拔线后优先通过同一局域网的 Wi‑Fi 自动重连。Android 12 及以上还可在 Wi‑Fi 不可用时自动尝试低功耗蓝牙，首次使用蓝牙时请允许「附近的设备」。拒绝后可在系统设置中为本应用开启该权限。Android 8 至 11 仅支持 USB 和 Wi‑Fi。
4. 根据屏幕指引练习手势，五指同时按住可呼出键盘。展开并跨越 Surface Duo 的两块屏幕时，键盘独占一半，另一半才响应触控板输入。单屏使用手机布局，平板使用带边框的收窄触控区。

安卓版无商店商品和支付渠道，不能扣款或产生买断订单。

## 构建与自测

用 `PAD_SELF_BUILT=1 bash build.sh` 构建免提醒的自用版。默认构建保留「千机百变」支持页，应用内没有永久关闭选项。

手势教学使用本地 WebGL 2 实时绘制软陶小手，18 个动作与 OK 手势共用一套网格。使用 node ../tests/hand-transition.cjs 检查动作插值、前后台、横竖屏和图形上下文恢复。公开工程使用由 Scripts/prepare.py 生成的独立手势模型。

需要 JDK、Android SDK Platform 36、Build Tools 36.0.0、Bash、zip、shasum。默认从 Android Studio 的 JBR 目录读取 JDK，或设置 JAVA_HOME。SDK 使用 ANDROID_SDK_ROOT，也可分别指定 PAD_ANDROID_JAR 和 PAD_BUILD_TOOLS。

在本目录运行 bash build.sh。脚本打包 ../shared 中的界面、手势模型和开源声明。构建时会将支持页替换为安卓专用页面。输出 build/MinimalTrackpad-1.0-133-debug.apk。默认在 ~/.android/bolin-pad 生成独立的本地调试密钥，不能用于商店发行。设置 PAD_KEYSTORE 后可通过标准输入提供已有测试密钥的口令。请勿将密钥放进源码包或提交到仓库。

运行 bash tests.sh 需 Python 3、OpenSSL 及仓库里的 Apple 工程。测试覆盖帧编码、越界输入、媒体分段、USB 登记报文、局域网 TLS 验证与重连，以及蓝牙认证、加密和分片。测试使用临时证书和本机回环地址，不控制电脑。蓝牙射频、USB 拔插、铰链和系统多指冲突需在真机上验证。

## 发行构建

通过本机私密环境提供 PAD_KEYSTORE、PAD_ALIAS 和 PAD_SIGNING_PASSWORD。运行 `PAD_RELEASE=1 bash build.sh` 生成发行 APK。配置 BUNDLETOOL 指向本机的 bundletool.jar 时，还会生成并验证签名 AAB。密钥、口令和 AAB 请留在本地。使用自己的签名构建的版本无法覆盖其他签名的同名安装包。
