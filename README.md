<div align="center">

<img src="docs/hero.png" alt="Sky CC" width="100%">

# Sky CC

**为 Intel® NUC 9 Extreme Laptop Kit（LAPQC71 系列）打造的 macOS 硬件控制中心**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B_Intel-black?logo=apple&logoColor=white)](#-安装)
[![Build](https://img.shields.io/badge/Build-3303-5b9bf0)](#-安装)
[![机型](https://img.shields.io/badge/LAPQC71-A_·_B_·_C_·_D_全系-e0a83c)](#-硬件适配)
[![License](https://img.shields.io/badge/License-GPL--2.0-3cc47a)](#-许可)
[![SwiftUI](https://img.shields.io/badge/SwiftUI_原生-无_Electron-9b82e8)](#-架构)

**性能监测 · 设备控制 · 灯光矩阵 · 驱动维护 · 连续互通解锁 —— 一切以硬件真实回读为准**

</div>

---

## ✨ 它能做什么

| | 能力 | 一句话说明 |
|---|---|---|
| 📈 | **性能监测** | 每秒一次快照取全：CPU 实时频率（`IA32_PERF_STATUS`）/ 六核占用 / 封装温度功耗 / dGPU / 内存 / 网络 / NVMe S.M.A.R.T.，90 秒曲线同屏 |
| 🎛 | **设备控制** | 显卡路由热切换（无需注销）、散热模式（安静 / 均衡 / Boost）、风扇手动档位与温控曲线、电池充电阈值、触摸板 / Fn 锁 —— 每个开关都按 EC 位回读确认 |
| ⌨ | **灯光矩阵** | 键盘 RGB 四区独立调色、海岸灯 |
| 🖥 | **驱动组件** | NVIDIA 驱动 / 网卡驱动 / Hackintosh-cuda-llama / Hackintosh-cuda-pytorch 组件版本对照：一键安装、重装、卸载，更新说明卡内直显 |
| 🩺 | **体检中心** | 核显 / NVIDIA 编解码、CUDA 计算栈、无线生态四线体检：真机实测硬编硬解、真跑 GPU 向量加法，明细全程用户视角 |
| 📷 | **连续互通相机解锁** | 无线 iPhone 变黑苹果的无线摄像头：设备白名单多选、一键重启枚举进程 —— 钉死单进程注入，全程用户域零提权 |
| 🗺 | **状态栏** | 菜单栏逐项监控：频率 / 温度 / 风扇转速 / 网速 / 磁盘健康，逐项开关 |
| 🎨 | **皮肤引擎** | 预设纯色 / 自定义图片 + 蒙层 / 玻璃皮肤，切换即时生效全局重绘 |

## 📈 性能监测

- **CPU 实时频率**：直读 MSR `IA32_PERF_STATUS`，不是估算值；六核逐核占用
- **封装温度与功耗**、dGPU 状态、内存压力、网络吞吐、NVMe S.M.A.R.T. 健康度
- 90 秒滚动曲线同屏展示，所有数据**每秒一次**经 XPC 从特权助手取回，app 崩了不碰硬件

## 🎛 设备控制

- **显卡路由热切换**：白名单模式——名单内 app 被注入 `gpu-router.dylib`，Metal 默认设备/设备枚举与 VideoToolbox 硬件编解码（NVDEC/NVENC）路由到独显，名单外 app 完全不受影响；Chromium/Electron/WebKit 等 GPU 与媒体 Helper 自动按最外层 app 归属；系统关键进程自动保护；无需注销、秒级生效、随时可关
- **散热模式**：安静 / 均衡 / Boost 三档，按 EC 位下发并回读确认
- **风扇**：手动档位与温控曲线两种玩法
- **电池充电阈值**：长期插电党可以把充电上限压下来护电池
- **触摸板 / Fn 锁**：小开关也走“写入 → 回读校验”的完整闭环

## 🖥 驱动组件

「驱动组件」页按**驱动 / 组件**两组管理三样东西，统一版本对照、一键安装、重装与卸载（卸载走管理员授权）：

- **NVIDIA 驱动**：自维护 fork 的版本对照表，一键下载安装，支持整体卸载（重启生效）
- **AX200 网卡驱动**：Wi-Fi + 蓝牙二合一驱动包，附带 AirDrop 修复
- **Hackintosh-cuda-llama 组件**：N 卡 AI 环境 · llama.cpp CUDA backend（NVK 用户态 CUDA 兼容层）
- **Hackintosh-cuda-pytorch 组件**：PyTorch 2.8 GPU 版（基于 CUDA 用户态在 sm_75 上全量构建，需 Python 3.13，缺失时安装器自动下载安装官方 Python）

## 🩺 体检中心

四张体检卡，每张都跑真机实测而不是看文件在不在：

- **核显编解码**（VideoToolbox）：H.264 / HEVC / VP9 / AV1 逐格式验证
- **NVENC / NVDEC**（NVIDIA）：NVENC 注册 + 真实码流编码解码往返、VP9 及扩展格式逐格式会话探针——只有确认是 N 卡在编在解才给绿
- **CUDA · NVK 计算栈**：环境对账 → 真跑 GPU 向量加法回读设备身份 → 库冒烟 → NVRM 四层短路检测
- **无线生态**：Wi-Fi 驱动与链路、蓝牙固件、AWDL、隔空投送、接力/连续互通前提；网卡型号由系统 PCI ID 自动解析显示

## 📷 连续互通相机解锁

黑苹果没有 Apple 无线芯片，原厂的相机协商判定（magic / usable / nearby）过不了，附近 iPhone 因此当不了无线相机。Sky CC 的解锁组件把这套判定打开：

- **设备白名单多选**：发现的每台 iPhone 一个勾选框——勾谁翻谁，一个不勾就完全不干预（**没有“默认全翻”**）
- **钉死单进程**：注入只作用于系统相机协商进程（`ContinuityCaptureAgent`）一个目标——把它的 LaunchAgent 定义拷到 App 数据目录、加注入变量后换任务加载；gui 域全局环境保持干净，**其他任何进程不受影响**
- **全程用户域零提权**：开关、勾选、重启枚举全部不需要密码
- **零持久性**：重启电脑后注入自然归零，要开就在卡片里再点一次；关闭按流程撤任务、还原系统原版、删副本，三步都干净
- **设备发现与重启**：设备枚举偶发失败时，卡片上的「重启枚举进程」按钮随时重启相机协商进程再来一轮

## 🏗 架构

```
┌─────────────────────────────────────────────────┐
│  Sky CC.app（SwiftUI）                          │
│  界面 · 皮肤引擎 · 更新器 —— 不碰硬件            │
└──────────────────────┬──────────────────────────┘
                       │ XPC（每秒一次快照）
┌──────────────────────▼──────────────────────────┐
│  SkyCCHelper（唯一特权后台进程）                  │
│  EC / SMC / MSR / HID 全部收口在这里             │
└───┬──────────┬──────────────┬──────────────────┘
    │          │              │
┌───▼──────┐ ┌▼─────────┐ ┌──▼───────────────┐
│ SkyCCEC  │ │ SMC/MSR  │ │ gpu-router       │
│ .kext    │ │ 直读     │ │ .dylib           │
│ EC 通道  │ │ 频率温度 │ │ Metal 默认设备   │
└──────────┘ └──────────┘ └──────────────────┘

（与 Helper 无关的独立注入件）
┌─────────────────────────────────────────────────┐
│  skycc-continuity.dylib                         │
│  注入系统相机协商进程（ContinuityCaptureAgent）  │
│  解锁 magic 判定 → 无线 iPhone 当摄像头          │
└─────────────────────────────────────────────────┘
```

**设计原则**：app 崩了不碰硬件、硬件读不到不猜数、每个写操作必须回读校验；注入类功能钉死目标进程、零提权、零持久性。显卡路由与相机解锁是**两个完全独立**的开关，互不感知、互不影响。

## 📥 安装

下载 `Sky CC-<版本>-LAPQC71x.dmg`，打开后拉起自研安装器，一键完成**主程序 / EC 内核扩展 / GPU 路由库 / 相机解锁组件**部署。安装包支持覆盖安装与降级安装。

> 应用内「检查更新」三条通道自动择优；Release 托管在 **Gitee 与 GitHub 双端**，驱动与主程序每日静默检查，侧边栏「有更新」胶囊直达。

<details>
<summary><b>连续互通相机解锁的前置条件与边界</b></summary>

- 需要 iPhone 与本机登录**同一 Apple ID**，且蓝牙与 Wi-Fi 开着
- 设备白名单多选：勾中的设备才解锁判定，不勾不干预
- 注入钉死系统相机协商进程一个目标，gui 域全局环境保持干净
- 零持久性：重启电脑后注入归零，关闭时撤任务、还原系统原版、删副本
- 解锁组件随安装器部署到 `/Library/Application Support/SkyCC/Continuity/`（带签名校验）

</details>

<details>
<summary><b>从 3.0.x 升级（标识换域注意事项）</b></summary>

3.1.0 起应用标识由 `com.macconsole.*` 换成 `com.skycc.*`（外壳、后台助手、内核扩展、开机自启都换了域）：

- **内核扩展**：旧标识的 kext 仍能继续驱动硬件（驱动里按 IOClass 匹配，不认 bundle id），功能不受影响。想让标识统一、以后卸载更干净，可以在「设备控制」页点一次「立即安装」，脚本会自动卸旧装新
- **开机自动启动**：需要重新打开一次。系统按应用标识记录登录项，换标识后旧记录失效，开关会显示关闭
- **偏好设置与数据目录**：首次启动自动从旧位置迁移，完成后弹一条提示

装完新版本后，旧的 `Sky CC.app` 已被同名覆盖，不需要单独卸载。

</details>

## ❓ 常见问题

<details>
<summary><b>显卡路由开了，但某些 app 还在用核显？</b></summary>

白名单模式的设计如此：只有加入名单的 app 被接管，名单外的 app 完全不干预。把目标 app 加进名单即可；已在运行的 app 及其 Helper 需要退出后重开。GPU/媒体 Helper 位于外层 `.app` 包内时会自动归属到外层 app，不需要单独添加 Helper ID。OpenGL/CGL 与 OpenCL 本机没有 NVIDIA renderer，无法路由；系统 `VTDecoderXPCService` 不由 DYLD 直接注入，VideoToolbox codec 会话仍在发起调用的 app/Helper 侧判定。QuickLook 等系统扩展不属于外层视频 app，默认不按文件来源强行路由。
</details>

<details>
<summary><b>连续互通的设备列表是空的？</b></summary>

设备发现发生在相机协商进程内部：确保 iPhone 在附近、蓝牙与 Wi-Fi 都开着、登录同一 Apple ID，然后点卡片上的「重启枚举进程」等一两秒。第二台设备出现后同样用这个按钮重新发现。
</details>

<details>
<summary><b>重启电脑后连续互通开关没了？</b></summary>

设计如此。注入零持久性：重启后归零，卡片里再点一次即可，秒级完成、全程无弹窗。
</details>

<details>
<summary><b>更新检查一直不提示？</b></summary>

每日静默检查有 24 小时节流（失败 2 小时后重试），不是每次启动都跑。想立刻查：驱动组件页各卡片右上角的刷新图标、设置页都有手动「检查更新」。
</details>

## 🔧 硬件适配

| 机型 | 出厂独显 | 判定（device-id） |
|---|---|---|
| LAPQC71 | RTX 1660 Ti Max-Q | `0x2182` |
| LAPQC71B | RTX 2070 Max-Q | `0x1F11` |
| LAPQC71C | RTX 2060 Mobile | `0x1F51` |
| LAPQC71D | RTX 2070 Super Max-Q | `0x1E34` |

CPU 全系 i7-9750H + HM370；机型按出厂独显 device-id 自动判定子型号。

## 🛠 从源码构建

```bash
git clone https://gitee.com/skyone021396/Sky-CC.git
cd Sky-CC
./build-swift.sh
```

一条龙完成全部组件编译（app、特权助手、内核扩展、两个注入库）并产出 `.pkg` 与 `.dmg`，产物名带机型标识（`Sky CC-<版本>-LAPQC71x.*`）。构建需要 macOS 上的 Xcode Command Line Tools；注入库产物自动完成签名校验。

## 🧹 文件落点

| 路径 | 内容 |
|---|---|
| `/Applications/Sky CC.app` | 主程序 |
| `/Library/GPUBundles/gpu-router.dylib` | 显卡路由注入库 |
| `/Library/Application Support/SkyCC/Continuity/` | 相机解锁组件（签名 dylib） |
| `/Library/SkyOneCode/hackintosh-cuda-sm75/` | Hackintosh-cuda-llama 组件（组件包自行安装，装了才有） |
| `/Library/SkyOneCode/pytorch-sm75/` | Hackintosh-cuda-pytorch 组件（组件包自行安装，装了才有） |
| `~/Library/Application Support/SkyCC/` | 策略文件、相机解锁的任务定义副本 |

## 📜 许可

本项目整体以 **GPL-2.0** 发布。

## ⚠️ 声明

本程序为社区驱动项目，与 **英特尔（Intel）** 官方无关，也不获得其任何支持或背书。
`Intel`、`Intel® NUC` 是 Intel Corporation 的商标；`NVIDIA` 是 NVIDIA Corporation 的商标。

直接操作 EC / MSR / SMC 意味着绕过厂商保护层——**使用本软件的一切风险由使用者自行承担**。

---

<div align="center">
<sub>Sky CC · 为老硬件续一秒 🚀</sub>
</div>
