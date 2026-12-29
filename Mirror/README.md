# 在电脑上控制 Android

这是功能分支，官网现有安装包不包含镜像。电脑和安卓手机都需要使用这个分支。

## 使用

1. 在自己的安卓手机上打开极简触控板，首次仍用 USB 连接。按系统提示确认配件和这台电脑的调试授权。只用触控板时不需要打开调试。
2. 在 Mac 设备列表里点手机旁的「开启镜像」。Linux 打开下方的 USB 面板，选择手机对应的端口，点「连接」，再点「开启镜像」。刚开始镜像时请让极简触控板在手机前台，之后可以返回主屏幕，打开其他应用。
3. 在电脑上直接使用键鼠操作安卓。用鼠标中键回到安卓桌面，右键返回。镜像期间该手机的触控板输入暂停，避免双向操作互相影响。关闭镜像窗口或在电脑端点「停止镜像」即可结束。
4. 手机端可直接从最近任务中划掉极简触控板，或强行停止应用。也可以点手机应用里的停止按钮，或使用系统允许显示的通知。重新打开应用、插线或无线重连都不会自动启动镜像。

**连接范围**　Mac 可沿用已配对的触控板连接。无线镜像还需要手机和电脑已在 Android 系统中配对无线调试，且 adb 能找到该手机。蓝牙只传触控板数据，不能单独传画面。这个分支的 Linux 面板沿用仓库内的 USB 文字接收端。

**授权范围**　Android 调试权限允许受信任的电脑执行比镜像更多的操作。仅授权自己的电脑。结束极简触控板会停止本应用启动的会话，其他程序单独启动的 adb 和 scrcpy 不由本应用管理。要撤销电脑的系统调试权限，在开发者选项中撤销 USB 调试授权、移除无线调试配对或关闭相应调试开关。移除触控板设备不会更改系统调试设置。

## 构建

从本分支根目录运行。仅镜像功能需要 scrcpy 和 adb。可自行安装这两项，或运行下方可选脚本。脚本从 [scrcpy 官方发行页](https://github.com/Genymobile/scrcpy/releases/tag/v5.2) 下载并验证 5.2 版，支持 Apple 芯片、Intel Mac 与 x86_64 Linux。工具安装在当前用户的 `~/.local/share/minimal-trackpad/scrcpy-5.2`，不会更改系统 PATH。其他架构请使用系统软件源。

```sh
bash Mirror/install-tools.sh
```

- Android 依照[安卓构建说明](../Mobile/android/README.md)准备 SDK、JDK，运行 `python3 Scripts/prepare.py` 和 `bash Mobile/android/build.sh`。调试签名与商店签名不同，请勿为覆盖安装而清除正式版数据。
- macOS 运行 `python3 Scripts/prepare.py`，用 Xcode 构建 `Apple/TouchPadTrial.xcodeproj` 的 TouchMac 目标。编译时会生成 mirror-guard。也支持在 Homebrew 的默认 bin 目录中查找 scrcpy 与 adb。
- Linux 需要 C++17、Python 3 和 Tk，Debian 系可安装 g++ 和 python3-tk。要同时接收文字请按 [Linux 说明](../Linux/README.md)安装 AT-SPI。使用普通用户运行，同一手机只打开一个接收端。

```sh
bash Mirror/build-linux.sh
python3 Linux/mirror.py
```

## 会话和测试

已连接的手机在心跳帧里发送短期标识。点击镜像后，电脑通过本机 adb 服务在已授权设备中查找同一个标识，安卓前台应用经本地套接字确认并启动连接设备前台服务。电脑只为这次操作启动指定序列号的 scrcpy，关闭自动剪贴板同步，不启动录制，不通过公网中转。手机声音留在手机上。断开信号或心跳超时会使监护进程结束自己的窗口。异常强杀监护进程本身、单独运行 adb 工具等情况超出监护范围。

```sh
python3 -B Mirror/test_guard.py -v
python3 -B Linux/test_receiver.py
bash Mobile/android/tests.sh
```

模拟器测试只在一次性 CI 环境运行。测试目录内的 USB 替身和移除任务指令只会进入独立的测试副本，正常构建不会打包它们。
