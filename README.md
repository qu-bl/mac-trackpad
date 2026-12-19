# 极简触控板 · Mac Trackpad

用 iPhone 或 iPad 作为 Mac 的触控板。此仓库公开手机端、Mac 端和连接代码。项目仍在开发，App Store 购买和试用尚未启用。

## 自行构建

1. 在 Mac 上用与项目兼容的 Xcode 打开 \`TouchPad.xcodeproj\`。当前开发验证使用 Xcode 27.3。
2. 运行 \`sh Scripts/fetch-github-mark.sh\`，从 GitHub 官方下载引导页标志。标志不是项目源码，未随仓库分发。
3. \`TouchPhone\` 是手机端。在 Xcode 中选择自己的签名团队和可用的 Bundle ID，然后选择已信任的实体设备构建安装。免费 Apple 账户的个人团队描述文件通常需在七天后重新签名安装。
4. \`TouchMac\` 是 Mac 端。设置自己的签名团队；在该目标的 Build Settings 中添加用户自定义设置 \`TOUCHPAD_TRUSTED_USB_DEVICE\`，值为自己选定的 iPhone/iPad 硬件 UDID（可从 Xcode 的 Devices and Simulators 查看）。不要把设备标识提交到仓库。Mac 端需要 \`/usr/bin/python3\`，如系统尚未提供，先安装 Apple 命令行开发工具。
5. 第一次请用支持数据传输的线连接，手机应已解锁并信任这台 Mac。运行两端，并在 macOS 设置中为自己的 Mac 端应用允许辅助功能。配对信息保存在本机，不随源码发布。USB 登记后才可尝试无线控制。

构建源码已公开。代码许可证尚未选定；项目未因此授予再分发权。GitHub 标志仍遵循 GitHub 自己的使用规范，见 \`Sources/GitHubLogo-Notice.txt\`。
