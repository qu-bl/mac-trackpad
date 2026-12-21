# 极简触控板 · Mac Trackpad

用 iPhone 或 iPad 操控 Mac。首次连接需要一条支持数据传输的 USB 线。

[使用帮助](docs/support.md) · [隐私政策](docs/privacy.md) · [反馈问题](https://github.com/qu-bl/mac-trackpad/issues)

## 版本与下载

- iOS 1.0 正在准备上架。触控板与键盘可以免费使用，没有时间限制。一次性买断可关闭偶尔出现的支持提醒。
- [下载 Mac 配套端 0.1.93（87）](https://raw.githubusercontent.com/qu-bl/mac-trackpad/70080a661c5a59715508c58bacb6a8b3150653c6/downloads/TouchMac-0.1.93-87.zip) · [SHA-256](https://raw.githubusercontent.com/qu-bl/mac-trackpad/70080a661c5a59715508c58bacb6a8b3150653c6/downloads/TouchMac-0.1.93-87.zip.sha256)。需要 macOS 26.6 或更高版本，支持 Apple 芯片和 Intel。已通过 Apple 公证。
- 本仓库提供较早的自行构建版本。下方说明适用于这里的源码，界面、功能和设备登记方式可能与商店版不同。

反馈问题时，请注明应用版本、系统版本、连接方式和复现步骤。反馈公开可见，请勿附上设备标识、配对凭据、输入内容或购买收据。

## 自行构建

1. 在 Mac 上用与项目兼容的 Xcode 打开 `TouchPad.xcodeproj`。当前开发验证使用 Xcode 27.3。
2. 运行 `sh Scripts/fetch-github-mark.sh`，从 GitHub 官方下载引导页标志。标志不是项目源码，未随仓库分发。
3. `TouchPhone` 是手机端。在 Xcode 中选择自己的签名团队和可用的 Bundle ID，然后选择已信任的实体设备构建安装。免费 Apple 账户的个人团队描述文件通常需在七天后重新签名安装。
4. `TouchMac` 是 Mac 端。设置自己的签名团队；在该目标的 Build Settings 中添加用户自定义设置 `TOUCHPAD_TRUSTED_USB_DEVICE`，值为自己选定的 iPhone/iPad 硬件 UDID（可从 Xcode 的 Devices and Simulators 查看）。不要把设备标识提交到仓库。Mac 端需要 `/usr/bin/python3`，如系统尚未提供，先安装 Apple 命令行开发工具。
5. 第一次请用支持数据传输的线连接，手机应已解锁并信任这台 Mac。运行两端，并在 macOS 设置中为自己的 Mac 端应用允许辅助功能。配对信息保存在本机，不随源码发布。USB 登记后才可尝试无线控制。

构建源码已公开。代码许可证尚未选定；项目未因此授予再分发权。GitHub 标志仍遵循 GitHub 自己的使用规范，见 `Sources/GitHubLogo-Notice.txt`。
