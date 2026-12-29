# 极简触控板 · Linux 被控端

Debian 13 图形桌面，提供 amd64 和 arm64 安装包。搭配构建 136 或更新的 Android、鸿蒙、iPhone 或 iPad 主控端使用。C++17 原生程序内置 Rive 运行库和界面资源。安装后不用运行脚本，也不用安装 Rive 编辑器、Qt、浏览器或语音模型。

## 安装和连接

从[构建 144 的发布页](https://github.com/qu-bl/mac-trackpad/releases/tag/v1.0-144)选择 amd64 或 arm64。下载后，在下载目录中运行以下命令，或用图形软件安装器打开对应架构的 deb 文件。

```sh
sudo apt install "./minimal-trackpad_1.0.144-1_$(dpkg --print-architecture).deb"
```

1. 从应用菜单打开「极简触控板」。请以当前桌面用户运行。Wayland 会话需先点「授权控制」并在系统窗口里同意键盘和指针访问。
2. 打开手机端并解锁，使用数据线连接。Android 和鸿蒙需要 USB 配件模式，按提示允许访问。若 USB 权限不足，重新插线并选择文件传输模式。Apple 设备需要在手机上信任电脑。
3. 默认临时连接，不替换原有 Mac 配对。构建 136 手机端的 Linux 提示仍写着「支持文字输入」，首次引导可能跳到键盘练习，日常触控板仍会发送指针和手势。
4. 需要无线时先开启「无线配对」并确认，再插线。确认建立连接后拔线。此时现有手机端可能把 Linux 显示为 Mac。鸿蒙只保存一组无线凭据，会替换旧配对。重新插线到原电脑即可重新配对。
5. 关闭「允许控制」可暂停输入，重启后仍保持暂停。「设备管理」支持重新扫描、查看当前通道对应的设备和移除配对。设备显示的是本机标识摘要。移除后请先拔线，等待列表刷新再插线。关闭窗口会最小化，支持 StatusNotifierItem 的桌面也可用托盘图标打开。点「退出」停止接收。

### 按需安装的系统服务

| 用途 | 桌面能力或 Debian 包 |
| --- | --- |
| X11 | XTest，安装包自动声明所需动态库 |
| Wayland | XWayland 显示面板，xdg-desktop-portal 和支持 RemoteDesktop 键鼠授权的桌面后端负责控制 |
| 手机本地听写 | at-spi2-core，目标应用需提供可编辑文本接口 |
| iPhone 或 iPad 有线 | usbmuxd、libusbmuxd-2.0-7 |
| Android 或鸿蒙有线 | Linux usbfs、udev，安装包包含当前桌面用户的 USB 访问规则 |
| Android 或鸿蒙局域网 | avahi-daemon，同一局域网，允许 mDNS 发现和应用的 TCP 入站连接 |
| 蓝牙 | bluez 和支持低功耗外围模式及广播的适配器。Android 需 12 或更新版本 |

只安装所需功能对应的服务。例如给 iPhone 使用 USB 连接时运行 `sudo apt install usbmuxd libusbmuxd-2.0-7`。iOS 和 iPadOS 现有 Wi-Fi 通道依赖 Apple MultipeerConnectivity，Linux 版提供 USB 和蓝牙。某些蓝牙适配器同时只支持一个广播。

## 用电脑控制 Android

请将电脑和 Android 客户端都更新至构建 144。按[镜像说明](../Mirror/README.md)安装 scrcpy 与 adb。在安卓上允许自己电脑的 USB 调试后，将极简触控板留在前台，打开电脑的「设备管理」，点击该手机旁的「开启镜像」。不会随插线或重连自动启动。无线镜像还需在系统中单独配对无线调试。

镜像时，手机可以切回桌面。关闭镜像窗口、暂停控制、移除设备、在手机最近任务中划掉极简触控板都将结束本次镜像。退出镜像不会撤销开发者选项中的系统调试授权。

## 操作

- 支持移动、左右键、连续点击、拖动、横纵滚动、触点显示、按键高亮及组合键。十指按住呼出手机键盘。Command 对应 Super，Option 对应 Alt，Control 对应 Ctrl。断线、暂停、切换通道时释放远程按键和拖动。
- 五指按住说话，松手后手机只发送最终文字。先收起手机键盘并点入电脑上的普通文本框。单次上限 336 个 UTF-8 字节。跳过密码框、已有选区、未聚焦或不支持 AT-SPI 的输入框，不改剪贴板。
- 桌面手势按 GNOME 常用快捷键映射。通知中心用 Super+V，应用列表用 Super+A，概览用 Super，显示桌面用 Super+D，工作区用 Super+PageUp／PageDown。同应用窗口用 Alt+`，查询映射到应用内查找。浏览器前进和后退用 Alt+方向键。缩放和智能缩放使用当前应用的缩放快捷键。旋转限能识别到的 X11 [Eye of GNOME](https://github.com/GNOME/eog/blob/master/src/eog-application.c) 和 [Evince](https://github.com/GNOME/evince/blob/master/shell/ev-application.c) 窗口。各桌面和应用可自行改键，效果会随配置变化。

## 数据与卸载

USB 临时模式不发放无线凭据。无线配对成功后，凭据和设备标识摘要存放在 `$XDG_DATA_HOME/minimal-trackpad`，默认位于 `~/.local/share/minimal-trackpad`。目录权限 0700，凭据文件权限 0600。应用不保存按键、触点、音频或听写记录。关闭无线会停止监听并保留已有配对。移除设备会删除该设备在本机的凭据，手机记录可在手机端清除。

运行 `sudo apt remove minimal-trackpad` 卸载。卸载不会清理用户目录，删除全部凭据前可在应用中逐台移除设备。

## 从源码构建

使用 Git 仓库或 GitHub 自动生成的源码包构建时，先将 [rive-runtime 对应版本](https://github.com/rive-app/rive-runtime/tree/02989e8f70ffebff16977de5ce281327debbb45b) 放到仓库根目录，或为 make 指定 RIVE 的绝对路径。

```sh
sudo apt install build-essential clang pkg-config libglib2.0-dev libatspi2.0-dev libcairo2-dev libx11-dev libxtst-dev libssl-dev libusbmuxd-dev python3-fonttools fonts-noto-cjk
/usr/bin/python3 -B Linux/art/panel.py /usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc
make -C Linux -j4 CXX=clang++ all test deb
```

产物在 Linux/build。Rive 用于渲染图形、文字轮廓和动画，Cairo 负责软件光栅化，Xlib 负责窗口，GIO 接入桌面服务。程序直接编入 art/TouchPad.riv。从源码首次构建或更新界面时需要 Python、fontTools 和 Noto Sans CJK SC 字体，运行 `python3 art/panel.py /path/to/font.otf`。Rive 和字体许可分别见 art/Rive-LICENSE 与 art/OFL.txt。

`make test` 在临时目录和回环网络中检查协议、USB 分包、无线认证、输入仲裁、撤销配对和 Rive 页面。仅在隔离的虚拟 X11 桌面上运行 `PAD_ISOLATED_X11=1 xvfb-run -a build/check` 测试系统输入。设定 PAD_PREVIEW 为已有目录可输出测试状态的界面预览。

桌面接口参考 [RemoteDesktop](https://github.com/flatpak/xdg-desktop-portal/blob/main/data/org.freedesktop.portal.RemoteDesktop.xml)、[StatusNotifierItem](https://specifications.freedesktop.org/status-notifier-item/latest-single/)、[BlueZ GATT](https://bluez.readthedocs.io/en/latest/gatt-api/) 和 [BlueZ 广播](https://bluez.readthedocs.io/en/latest/advertising-api/)。
