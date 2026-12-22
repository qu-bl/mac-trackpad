# 极简触控板 · HarmonyOS NEXT

首次构建请在仓库根目录运行 `python3 Scripts/prepare.py`。Mac 端使用 [Apple](../../Apple/) 中 TouchMac 的 Debug 方案。

应用采用 Stage 工程，手机和平板共用一个入口。ArkTS 负责屏幕、连接、配对、触感和生命周期，ArkWeb 从 HAP 内加载与 Android 一致的本地界面、键盘和实时 3D 小手。包名为 `io.bolin.minimaltrackpad`，内部版本号为 133。

## 构建

1. 保留相邻的 `shared` 目录，在 `harmony` 目录执行 `python3 sync.py`。它复制本地页面、18 个教学动作与 OK 手势共用的模型、渲染脚本和启动图。桌面图标使用 AppScope 中的 1024 × 1024 分层资源，前景沿用原版小手，背景由银色底座和白色触摸面组成。`python3 sync.py --check` 会逐文件比对。
2. 用 DevEco Studio 打开 `harmony`，目标 SDK 为 HarmonyOS 6.1.1（API 24），最低为 5.0.2（API 14）。运行真机前在工程签名设置中绑定自己的调试证书和设备。
3. 也可运行 `./build.sh`。macOS 下可将 `DEVECO_HOME` 设为 DevEco Studio 应用包内的 `Contents` 路径，或将 `COMMANDLINE_TOOL_DIR` 设为华为命令行套件的根目录。脚本会同步资源、安装工程依赖并执行 `assembleHap`。编译结果位于 `entry/build`。默认编译未签名包。不要复制或提交 .sign 目录、证书或签名口令。

## 使用

在 Mac 上打开 TouchMac。首次使用时，用数据线将手机或平板连接至 Mac，在 Mac 端选中并信任设备，按系统提示授权 USB 配件。设备需要支持 USB 配件模式。调试数据线接通并不代表信任已建立。

完成有线登记后，优先通过 USB 连接。拔线后，同一局域网内可通过 Bonjour 发现已信任的 Mac 并自动重连。局域网不可用时，授权蓝牙后可自动通过低功耗蓝牙重连。恢复局域网或插回数据线时自动切换到优先级更高的连接。无法确认登记方式的旧版凭据不再使用，升级后需重新用数据线信任一次。

应用只加载包内页面。有线登记凭据保存在系统关键资产服务中。局域网连接会先用有线登记的指纹验证 Bonjour 证书，再核验实际 TLS 证书，匹配后才发送凭据。蓝牙通过随机挑战验证 Mac，并使用会话密钥加密输入。进入后台时发送释放帧并关闭连接，只有在前台且已连接时才保持亮屏。

## 屏幕布局

- 折叠外屏使用手机布局，顶部滑入键盘。
- 展开和半展开按 Duo 处理。横折痕时上方是键盘，下方是触控板。竖折痕时键盘在左，触控板在右。键盘一侧多出的留白不能操作触控板。
- 系统未报告可用折痕时，按显示区域中线分成两半。旋转和切换姿态时重新计算安全区域和触控坐标。
- 普通平板使用顶部键盘和下方居中的带边框触控区。

## 买断定价

「永久关闭支持提醒」为非消耗型商品，基准价为 **2.99 美元**。商品 ID 和目标基准价保存在 `iap-product.json5`。请在 AppGallery Connect 核对实际商品与地区定价。运行 `python3 configure_iap.py --check` 仅检查本地配置。

应用显示华为 IAP Kit 返回的当地价格，购买前会再次查询。若价格变化，用户需要再次确认。没有有效报价时不发起购买。免费功能不受影响。

## 验证范围

使用 Node.js 22.13 或更新版本运行以下命令。

    node tests/core.mjs
    node tests/bridge.mjs
    node tests/store.mjs
    node tests/transport.mjs
    python3 tests/loopback.py
    node ../tests/app.cjs
    node ../tests/hand-transition.cjs

这些测试覆盖折叠布局、原生桥接、手势练习、模型切换、购买状态、证书校验、有线信任、蓝牙鉴权与分片、USB 接管和断线重连。loopback.py 仅使用本机临时证书和回环地址。蓝牙与 USB 使用模拟系统接口，需另行验证真机连接和商店交易。

## 真机验收

- 使用多平台 Mac 接收端。首次有线登记之前应保持离线，且不请求蓝牙权限。完成登记后，依次验证拔线后局域网重连、局域网断开后蓝牙重连、恢复局域网及重新插线时的切换。
- 真机测试时，检查接收端是否能依次收到移动、点击、滚动、按下、抬起和释放。HarmonyOS 7.0 的 TLS 接收回调需在连接建立后、首次发送前注册。
- 使用 USB 配件时应核对实际配件接口和心跳。HDC 转发只用于开发测试，不代表普通插线功能已验证。
- 真实付费由 IAP Kit 处理。未配置华为商店标识时保持 OFF，免费使用且隐藏不可用的购买入口。通过 configure_iap.py --check 核对本机构建配置。
- 公开工程使用由 Scripts/prepare.py 生成的独立手势模型。
