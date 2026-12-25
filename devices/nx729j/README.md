# NX729J（红魔 8S Pro）— Droidspaces Armada 适配

本目录是本 fork 新增的 **NX729J / 红魔 8S Pro** 适配实现。它沿用上游
[Droid DRM Takeover](https://github.com/Izziox/droid-drm-takeover) 的核心思路
（容器内 KWin/Plasma 直接接管 DRM/KMS、Android 侧停 SurfaceFlinger + vendor display
composer、root 脚本负责切换与交还），但生命周期脚本针对 **Droidspaces Armada 容器**重写，
并适配了本机特有的音频、按键、电源菜单、电池、WiFi 和 HIDL 蓝牙 HAL。

> 上游 `desk-takeover.sh` / `drm-takeover.sh` / `installer/` 仍只面向 Xiaomi Pad 8 Pro
> （`piano`）。NX729J 请使用本目录的脚本：Android 宿主侧脚本与二进制内置于 KernelSU 模块
> `nx_enter_drm` 的 `android/` 子目录（`/data/adb/modules/nx_enter_drm/android/`），容器侧
> 脚本位于 `/opt/nx-drm`。两者均已作为现役版本在设备上验证。

## 设备情况

| 项目 | 情况 |
|---|---|
| 机型 | Nubia 红魔 8S Pro，型号 `NX729J`，SoC 高通 SM8550 |
| Android | Android 14，`UKQ1.230917.001`（user/release-keys）；KernelSU（`u:r:ksu:s0` root） |
| 内核 | 厂商 5.15.104 树，当前为自编 `5.15.104-gdfdeec336615`（KernelSU + SUSFS + Droidspaces 补丁）。蓝牙桥方案不依赖 r4 的 `hci_qca` 直连补丁，刷回不带蓝牙补丁的同一树内核也可工作 |
| 容器 | Droidspaces 容器 `Armada`（ArmadaOS/Fedora 44 基础，KDE Plasma 6.8.2 + KWin 6.8.2，Wayland + XWayland，`net_mode=host`，完整硬件访问） |
| 宿主部署 | Android 侧脚本与 `aa-bridge`/`nx-bt-bridge` 随 KernelSU 模块 `nx_enter_drm` 安装，位于 `/data/adb/modules/nx_enter_drm/android/`；运行期状态/日志仍在 `/data/local/tmp`（临时数据，可自动重建）。仅 `nx-bt-bridge` 因 Android linker namespace 限制，每次进入时自动复制到 `/data/local/tmp/nx_enter_drm_runtime/` 运行 |
| 显示 | `DSI-1`，原生 1116×2480@120，KWin DRM + XWayland 横屏（2480×1116）；背光 `/sys/class/backlight/panel0-backlight/brightness`（armada 属 `wheel`，可写） |
| 触摸 | `goodix_ts` → `/dev/input/event8`（`mknod` + udev 合成记录） |
| 硬件按键 | Android 重启后 event 编号会变化，由 `nx-input-setup.sh` 按 `/sys/class/input/event*/device/name` 动态发现：`pmic_pwrkey`=KEY_POWER、`gpio-keys`=KEY_VOLUMEUP、`pmic_resin`=KEY_VOLUMEDOWN、`Button Jack`=耳机按键；触摸 `goodix_ts` 同样动态识别 |
| 音频 | 无 AIDL `android.hardware.audio.core.IModule`；改用 **AAudio 路线**（`aa-bridge` + 容器 PipeWire null sink monitor 经 TCP 44777 喂入） |
| 蓝牙 | 仅 **HIDL** `android.hardware.bluetooth@1.{0,1}::IBluetoothHci/default`，无 AIDL 蓝牙 HAL；内核直连 WCN7850 在 NVM 下载阶段 `0xfc00 tx timeout`，改用用户态 HIDL→HCI 桥 |
| WiFi | 容器 `NetworkManager` 直管宿主机 `wlan0`（共享 netns）；需屏蔽容器 udev 的 predictable naming，并加 `ip rule pref 31000 lookup main` |
| 电源/电池 | 原生 Plasma 电池 applet（`org.kde.plasma.battery`，走真实系统总线 UPower）；无悬浮窗 |

## 适配的项目与差异

| 项目 | 在本适配中的用法 | NX729J 差异 |
|---|---|---|
| [Droid DRM Takeover](https://github.com/Izziox/droid-drm-takeover)（本仓库上游） | 接管架构、KWin DRM 交接思想、回滚/交还边界、日志与 `kx` 工具链 | 不走 `desk-takeover.sh`；Android 侧用 `nx_armada_drm_prep.sh` / `nx_armada_drm_restore.sh`，容器侧用 `armada_drm_start.sh` / `armada_drm_stop.sh`；`system_server` 为 `SIGSTOP` 冻结，交还时通过 netd 顺序规避 `zygote_secondary` 卡死 |
| [droid-audio-bridge](https://github.com/Yizhou147/droid-audio-bridge) | AAudio 桥接思路、PipeWire monitor 喂数思路 | 无 AIDL 音频 HAL，不能使用 `argsloop` + `piano` 模板；本适配为 `src/aa-bridge.c`：连续静音保活 AAudio 流 + TCP(44777) 接收 PCM。另修复 NX729J 独立扬声器音量键 `volume_music_speaker`（0..150，150=0 dB，低值会近乎无声）与 2% 音量步进 |
| [droid-bluetooth-bridge](https://github.com/Yizhou147/droid-bluetooth-bridge) | vendor HAL 客户端 → pty `N_HCI` + `HCIUARTSETPROTO(H4)` → 共享内核 `hci0` → 容器 BlueZ 的整体思路 | HAL 从 AIDL 改为 **HIDL 1.1**：`src/nx-bt-bridge.cpp` 运行时 dlopen 设备自带 `libbt-hidlclient.so`（`hidl_client_initialize(0,&fd)`，先启动 hwbinder 线程池），得到 raw H4 流后经 pty 注册 `hci0`。WCN7850 对内核 HCI 初始化的 `0x0c5a`（Read Default Data Reporting）返回 `Command Disallowed`，桥改写该 Command Complete 为成功，否则 mgmt 索引不会出现、BlueZ 看不到控制器 |
| Droidspaces / Armada rootfs | 容器与 KWin/Plasma 运行环境（含 `kwinwrap_nx`、`nxkms`、`nxprobe`、`libnxdrm_shim.so`、`vk-shim` 等既有工具） | 这些预编译工具属于 Armada rootfs 构建产物，不在本目录重复提交；`/opt/nx-drm` 下本目录的脚本为现役版本 |

## 目录结构

```
devices/nx729j/
├── README.md
├── android/                  # Android 宿主辅助脚本（打包进模块的 android/ 子目录）
│   ├── nx_armada_drm_prep.sh       # 冻结 system_server、停 SF/composer、启动音频/蓝牙桥与 WiFi 接管
│   ├── nx_armada_drm_restore.sh    # 停桥 → 起 SF/composer → 停 netd → 重启 zygote → 恢复 WiFi
│   ├── nx_aa_bridge_start.sh       # 启动 Android 侧 AAudio 桥（supervisor）
│   ├── nx_aa_bridge_supervisor.sh
│   ├── nx_aa_bridge_stop.sh
│   ├── nx_and_back_listener_start.sh  # 127.0.0.1:47890，听容器“回到安卓/注销”命令
│   ├── nx_and_back_handler.sh         # back / logout / reboot / shutdown
│   ├── nx_wifi_takeover.sh            # 读取 Android WiFi 配置 → 启动容器 NM
│   ├── nx_bt_bridge_start.sh          # 把桥复制到 tmp runtime 并启动 HIDL HAL → hci0 桥
│   ├── nx_bt_bridge_stop.sh
│   ├── nx_armada_copy.sh              # 宿主机脚本写入容器 helper
│   ├── nx_armada_apply_lang.sh        # 容器中文环境/字体/输入法一次性设置
│   └── bt_fw_setup.sh                 # 可选：为内核固件加载器准备 WCN7850 固件路径
├── module/
│   ├── build-module.sh       # 用编译好的 aa-bridge/nx-bt-bridge 组装 nx_enter_drm-*.zip
│   └── nx_enter_drm/         # KernelSU/ReSukiSU 模块模板
│       ├── module.prop
│       ├── action.sh         # 模块动作入口
│       ├── enter_drm.sh      # 检查模块 android/ 载荷并启动后台 worker
│       ├── worker.sh         # 调 android/ 下的 prep/restore，并启动容器 DRM 会话
│       └── start.png         # 模块动作图标
├── container/                # 部署到容器 /opt/nx-drm
│   ├── armada_drm_start.sh / armada_drm_stop.sh       # Plasma DRM 会话（含动态输入节点发现、Plasma 音量步进 2%）
│   ├── nx-input-setup.sh       # 按 sysfs 名称动态 mknod 输入节点，写 /run/nx-input.env
│   ├── armada_gamemode_start.sh / armada_gamemode_stop.sh  # Steam Game Mode（gamescope）
│   ├── nx-gamemode-supervisor.sh  # 守护 gamescope-session-plus，重启 Steam 后自动重新拉起 Game Mode
│   ├── nx-input-watch.sh       # Game Mode 热插拔监听：为新 USB event/hidraw 自动 mknod 并触发 udev
│   ├── nx-steam-webhelper-fix.sh  # 修正 Steam CEF：启用 Kopper 硬件加速并解除 taskset 0x7c 绑核
│   ├── nx-audio-start.sh / nx-audio-stop.sh / nx-audio-feeder.sh
│   ├── nx-keyd.py              # 按键守护：音量 ±（2% 步进）、电源短按背光、长按电源菜单、电源+音量下截屏
│   ├── nx-power-menu.py / .sh  # PySide6 2×2 田字形菜单：退出 DRM / 注销 / 重启 / 关机
│   ├── nx-ensure-battery-applet.sh  # 确保 Plasma 面板原生电池 applet
│   ├── nx-bt-up.sh             # 等 hci0 出现并 bluetoothctl power on
│   ├── nx-back-to-android.sh / nx-stop-display.sh
│   ├── nx-return-to-gamemode.sh  # 桌面“Return to Game Mode”快捷方式：向宿主请求切到 Steam Game Mode
│   ├── nx-return-to-desktop.sh   # Game Mode 的“切换到桌面模式”：向宿主请求切回 Plasma/KWin DRM 桌面
│   ├── os-session-select         # 部署到容器 /usr/lib/os-session-select：接管 steamos-session-select 会话切换
│   ├── nx-wifi-start.sh / nx-wifi-stop.sh / import_wifi_nm.py
│   ├── nx_mock_logind.py       # KWin 用的 mock logind
│   └── nx-sysbus.conf          # 私有 mock system bus（仅 KWin 用）
└── src/
    ├── aa-bridge.c             # Android AAudio 桥（PCM_I16 / 48000 / 2ch）
    ├── nx-bt-bridge.cpp        # Android HIDL Bluetooth HAL → pty N_HCI/H4 → hci0 桥
    └── nxdrm_shim.c            # gamescope LD_PRELOAD 兼容 shim（DRM modifier/alpha + 触摸内屏关联）
```

## 构建与部署

Android 侧载荷（所有 `android/*.sh` 与 `aa-bridge`、`nx-bt-bridge`）随 KernelSU 模块
`nx_enter_drm` 一起安装，位于 `/data/adb/modules/nx_enter_drm/android/`，不再需要手工部署到
`/data/local/tmp`；清理 tmp 不会丢失入口脚本和二进制。运行期日志、PID、WiFi 接管标记和
交还诊断仍留在 `/data/local/tmp`（纯临时数据，丢失会由下次进入自动重建；放这里也有
SELinux 原因：`cmd`/`settings`/`input` 以 system_server 域运行，需要能写继承的 stdout，
而 `/data/adb` 下的 `adb_data_file` 会被 avc 拒绝）。另外 `nx-bt-bridge` 每次启动会从模块
重新复制到 `/data/local/tmp/nx_enter_drm_runtime/`，因为 Android linker 只对
`/data/local/tmp` 下的可执行文件开放 `unrestricted` namespace，才能 dlopen vendor 的
`libbt-hidlclient.so`。

```sh
# 1) 用 NDK 编译两个 Android 宿主侧二进制
NDK=/path/to/android-ndk
mkdir -p /tmp/nx729j-bin
$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android34-clang \
  -O2 -o /tmp/nx729j-bin/aa-bridge devices/nx729j/src/aa-bridge.c -ldl
# nx-bt-bridge 静态链接 libc++，避免模块目录启动时找不到 libc++_shared.so
$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android34-clang++ \
  -O2 -std=c++17 -static-libstdc++ -o /tmp/nx729j-bin/nx-bt-bridge \
  devices/nx729j/src/nx-bt-bridge.cpp -ldl

# 2) 组装 KernelSU/ReSukiSU 模块 zip（Android 脚本与二进制都打进模块 android/）
devices/nx729j/module/build-module.sh /tmp/nx_enter_drm-2026.12.25.zip /tmp/nx729j-bin

# 3) 在 KernelSU 管理器里安装该 zip（或解压覆盖 /data/adb/modules/nx_enter_drm/ 后重进）
#    模块 zip 内：
#      module.prop, action.sh, enter_drm.sh, worker.sh, start.png
#      android/*.sh, android/aa-bridge, android/nx-bt-bridge, android/bt_fw_setup.sh

# 4) 容器侧（把 devices/nx729j/container/* 放到 /opt/nx-drm/，保持可执行权限）
```

触发入口是 KernelSU 模块 `nx_enter_drm` 的模块动作：`action.sh` → `enter_drm.sh` →
后台 `worker.sh`，worker 调用模块内 `android/nx_armada_drm_prep.sh`，随后执行
`droidspaces -n Armada run -- /opt/nx-drm/armada_drm_start.sh`。
桌面“回到安卓”、电源菜单“退出 DRM / 注销 / 重启 / 关机”通过容器
`nx-back-to-android.sh` 连宿主 `127.0.0.1:47890`，由模块内 `android/nx_and_back_handler.sh` 分发。
运行期状态与日志在 `/data/local/tmp/`（`nx_enter_drm.log`、`nx_restore_stuck/`、
`aa_bridge.log`、`nx_bt_bridge.log` 等）。

Release 资产同时提供：
- `nx729j-armada-aarch64.tar.gz`：脚本、源码、编译好的二进制与模块模板；
- `nx_enter_drm-<version>.zip`：可直接安装的 KernelSU/ReSukiSU 模块（Android 侧自包含）。

## 已验证与已知限制

已验证：

- KWin/Plasma DRM 上屏、触摸、WiFi 接管及返回 Android 后恢复；Steam Game Mode 切换
- AAudio 音频外放（`FMT=PCM_I16`，48000 Hz，双声道；`droid_out` 音量 100%；Android 扬声器音量键修正为 150）
- Game Mode USB 外设：`nx-input-setup.sh`/`nx-input-watch.sh` 为容器动态创建全部 `/dev/input/event*` 与 `/dev/hidraw*` 节点（Droidspaces 不自动热插拔新 USB 节点）；Steam CEF 通过 `nx-steam-webhelper-fix.sh` 启用 Kopper 并获得全核调度
- Game Mode：`libnxdrm_shim.so` 让 gamescope 把 `goodix_ts` 关联到内部 DSI-1 connector，触摸跟随 gamescope 当前方向动态旋转；`armada_gamemode_start.sh` 读取 KWin `kwinoutputconfig.json` 中 DSI-1 的 `transform` 并映射为 `ORIENTATION`（`Rotated270`=right、`Rotated90`=left、`Rotated180`=upsidedown、`Normal`=normal），Game Mode 跟随桌面模式旋转
- 硬件按键：由 `nx-input-setup.sh` 动态发现 input 节点（不再写死 event 编号）；音量 ± 由 `nx-keyd.py` 处理（2% 步进，上限 1.5），启动 Plasma 前把 `kglobalshortcutsrc` 的 `kmix` 音量全局快捷键写成 `none`，避免 keyd 2% 与 Plasma 默认 5%（或 2%）叠加；电源+音量下由 keyd 识别为 chord，只触发 `spectacle` 截屏、不调音量，因此截图画面不会出现音量条/OSD；电源短按息屏/亮屏、电源长按弹出 PySide6 菜单
- Plasma 面板原生电池 applet（真实系统总线 UPower；不启动 PowerDevil/悬浮窗）
- HIDL 蓝牙桥：容器 `btmgmt info` 出现 `hci0`，`bluetoothctl show` 为 `Powered: yes`，`scan on` 可发现附近 BLE 设备；返回 Android 时桥停止、`hci0` 自动注销，Android 正常启动
- 交还路径：重启 zygote 前先停 netd，避免 `netd.rc` 的 onrestart 级联导致 `zygote_secondary` 卡在 init 子进程；失败时日志落 `/data/local/tmp/nx_restore_stuck/` 并自动重启兜底

已知限制：

- 蓝牙配对密钥只保存在容器 BlueZ，不与 Android 共享；接管期内配对的设备回到 Android 后需重新配对
- 蓝牙 HID 鼠标/键盘与 A2DP 音频尚未用实际外设逐一验证；容器已有 `/dev/uhid`（10:239）
- 音频走 AAudio（TCP 44777），不是 AIDL 直连 HAL；`argsloop`/`piano` 模板不适用本机
- 本适配依赖 Armada rootfs 中的既有二进制（`kwinwrap_nx`、`nxkms`、`nxprobe`、`libnxdrm_shim.so`、`vk-shim` 等）；上游 `desk-takeover.sh` / `drm-takeover.sh` / installer 不适用于 NX729J
- 蓝牙桥与 Android 蓝牙栈不能同时运行：只在 DRM 接管轮（SurfaceFlinger 停止）启动；桥内置 `init.svc.surfaceflinger=running` 自熔断，交还脚本也会先停桥
- 不碰 `bt_power` rfkill、`/dev/ttyHS0`、`/dev/bt_cp_ctrl`、BtTpi 或 btpower 电源 ioctl；所有芯片上电/固件下载交给 vendor HAL
