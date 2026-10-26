# Wand 设计（2026-10-26）

把 Apple TV Siri Remote（A2854）变成 Mac 上任何应用都能选用的实时麦克风。一次下载、一次管理员批准、一次辅助功能授权，之后零操作。本文记录决策与进程间契约。

## 目标 / 非目标

- 本阶段目标（基础版，开源）：按住 Siri 键，Wispr Flow 等应用从「Wand」输入设备收到实时语音，松开即停；未配对时应用内引导配对，不进系统设置。能装到另一台 Apple Silicon Mac 上。
- 主窗口（macOS 26 Liquid Glass 风格）：毛玻璃背景（窗口透明，系统模糊桌面，叠一层淡蓝），中间是悬浮的 A2854 平面图，按键可点击、悬停有反馈、真遥控器按下时对应键亮起；已映射的键用标注线连到玻璃标签；按住 Siri 时出现聆听光环与「正在聆听」胶囊。顶部玻璃状态栏，右侧玻璃卡片：首次设置清单（后台服务、辅助功能、配对、选择麦克风，全部完成后收起）和按键设置。低于 macOS 26 时退回毛玻璃材质。
- 最简按键映射：每个键可选一个键盘键（回车、Esc、空格、Tab、删除、方向键），默认确认键 = 回车；音量/静音/播放键映射后系统动作仍会触发。
- 下一阶段（用户已搁置）：其余按键映射为键盘按键，并用 CGEventTap 吞掉遥控器触发的系统音量 / 媒体动作（非 root 的 IOHID seize 不生效，已验证）。
- 非目标：多只遥控器、触控板手势、Intel 机器、Developer ID 签名与公证（发布前再做）。
- 反目标：依赖 PacketLogger.app、Karabiner、DriverKit；复用任何 GPL 代码（含 BlackHole 派生驱动）；把 HCI 原始数据写进日志。

## 组件

| 组件 | 进程 / 权限 | 职责 |
|---|---|---|
| `wand-helper`（Swift） | root LaunchDaemon，经 SMAppService 从应用包内注册 | 自愈 `HCILiveTraces` 偏好与授权规则；采集并解码语音为 Float32 48 kHz；写入共享内存环 `WandAudioRing`；把应用包内 `Contents/Resources/Wand.driver` 装到 `/Library/Audio/Plug-Ins/HAL`（内容不同才重启 coreaudiod）；每秒写状态文件 |
| `Wand.driver`（C） | coreaudiod 内加载的 AudioServerPlugIn | 发布输入设备「Wand」（UID `Wand:Input`，mono Float32 48 kHz）；从 `WandAudioRing` 读样本；helper 不在时输出静音 |
| `Wand.app`（Swift，菜单栏） | 用户态，需辅助功能 + 蓝牙 | 注册并显示守护进程状态；读遥控器 HID 按键报告，Siri 键按住期间按住听写热键（默认 fn）；配对窗口：按 Apple proximity-pairing 型号字段 0x0315 识别并连接处于配对模式的遥控器，系统自动绑定 |

## 进程间契约

1. **共享内存**：`Sources/CAudioRing/include/AudioRing.h`（POSIX shm `/dev.vibest.wand.audio`，单写者）。布局冻结；改动需同步驱动与 helper。
2. **守护进程**：Label `dev.vibest.wand.helper`，plist 在 `Contents/Library/LaunchDaemons/dev.vibest.wand.helper.plist`，`BundleProgram Contents/MacOS/wand-helper`，`AssociatedBundleIdentifiers dev.vibest.wand`。plist 模板在 `Packaging/dev.vibest.wand.helper.plist`。
3. **状态文件**：`/Library/Application Support/Wand/status.json`，helper 每秒刷新，world-readable。键：`pid`、`hciConnected`、`driverInstalled`、`voiceFramesTotal`、`lastVoiceAt`（ISO8601 或 null）、`lastError`（string 或 null）、`updatedAt`。应用只读这个文件，不读日志。
4. **Siri 键边沿**：应用自己从 HID 报告取（页 0x0C 用法 1，报告 0xFB，位 5）；helper 不发布 Siri 事件。按键位：0 返回、1 音量+、2 音量−、3 确认、4 电源、5 Siri、6 TV、7 静音、8 播放/暂停、9–12 上/右/下/左。
5. **应用包布局**（`Scripts/build.sh` 产出）：
   ```
   Wand.app/Contents/
     MacOS/Wand                      菜单栏应用（SwiftPM product WandApp）
     MacOS/wand-helper               root 守护进程（swift build -c release --product wand-helper）
     Library/LaunchDaemons/dev.vibest.wand.helper.plist
     Resources/Wand.driver           Scripts/build-driver.sh 的产物
     Info.plist                           Packaging/Info.plist（含 NSBluetoothAlwaysUsageDescription）
   ```

## 已定决策

1. 采集走直连 XPC，不走 PacketLogger.app：后者要求 Apple 开发者账号下载，无法一键。
2. root 守护进程而不是用户态 Touch ID：root 拿 `com.apple.PacketLogger.HCI` 不弹提示，才能做到「之后零操作」。
3. Siri 键边沿来自 HID 按键报告，语音 / 按键两条链路互不阻塞。
4. 驱动由 helper 安装，应用永远不需要 sudo；唯一的管理员交互是 SMAppService 的「登录项」批准。
5. libopus（BSD）静态链接进 helper，来源是源码构建的 arm64 静态库（`Vendor/Opus/build.sh` 下载 opus 1.6.1，校验 sha256 后编译到 `Vendor/Opus/lib`，git 忽略）；编译和运行都不依赖 Homebrew。
6. 签名：开发期用本机自签名证书「Wand Development」（`Scripts/signing.sh` 自动检测，缺省回退临时签名）。签名身份稳定，重新打包后登录项批准和辅助功能授权仍然有效；临时签名每次都变，launchd 会拒绝启动已注册的 helper（退出码 78）。发布前换 Developer ID 并公证。bundle 标识 `dev.vibest.wand` 不变。
8. 驱动增量构建：重新签名会改变驱动字节，helper 会因此重装驱动并重启 coreaudiod，正在使用「Wand」的应用（如 Wispr Flow）会丢失设备。`Scripts/build-driver.sh` 只在驱动源码变化时重编，改界面打包不会触发音频服务重启。
7. 热键用 `flagsChanged` 事件模拟 fn（Wispr Flow 接受，已验证）；可在菜单改为右 Option / 右 Command / 右 Control。120 s 安全计时器防止松开边沿丢失后热键卡住。

## 安装与首次运行流程

1. 用户把 `Wand.app` 拖进「应用程序」并启动。
2. 应用调用 `SMAppService.daemon(plistName:)` 注册 helper；系统弹「登录项与扩展」批准，用户输一次密码。
3. helper 以 root 启动：写 `HCILiveTraces`、确保授权规则、安装驱动并重启 coreaudiod、开始采集、写状态文件。
4. 应用请求辅助功能权限（用于热键）。
5. 3 秒内没发现遥控器 HID 接口 → 自动打开配对窗口（只在首次）。配对：按住 返回 + 音量加 5 秒 → 点「开始搜索」→ 自动连接绑定 → HID 接口出现即成功。
6. 用户在听写软件里把麦克风选为「Wand」。

升级：bundle 内 helper 变化后 launchd 仍持有旧 plist，菜单会显示「已启用但未运行」，点「重新注册后台服务」即可。

## 仓库布局

见 `README.md`。
