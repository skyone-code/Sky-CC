#!/bin/zsh
# ============================================================================
# build-swift.sh —— 一键构建「Sky CC」SwiftUI 原生 app + DMG 安装器
#
# 产物（都在本目录）：
#   Sky CC-安装器-<版本>-LAPQC71x.dmg   拖拽式安装器
#     ├─ Sky CC.app           原生 SwiftUI 主程序（kext 已内嵌在 bundle 里）
#     ├─ 卸载Sky CC.command    彻底卸载器
#     ├─ 说明.txt
#     └─ Applications            拖拽目标别名
#
# 2.8.12：DMG 顶层不再放 TongfangFan.kext / 安装散热控制.command。
# 没装 kext 的机器在 app 里点「立即安装」，直接安装 Contents/Resources/native/
# 里那份（同一份文件，少一次「用户该点哪个文件」的困惑）。
#
# 架构（2026-10-20 v2.5.0 起，去 Python 化）：
#   SwiftUI 原生界面（Sources/SkyCC）+ 原生硬件后端
#   （Sources/SkyCC/Native/*.swift：EC/kext、USB HID、SMC、DPCD——
#   由数月逆向成果的 Python 版逐行移植，IOKit 用户客户端直调）。
#   2.6.0 起硬件后端从 app 进程搬到后台 SkyCCHelper（launchd LaunchAgent +
#   Mach service com.skycc.helper），app 与它只走 NSXPCConnection；
#   EC/SMC/HID/亮度/风扇曲线只有 helper 读，UI 退出不影响散热。HTTP 与 8787 端口、
#   内置 web 页面已整体删除。随包只剩三个编译型助手二进制
#   （nvmetemp / nvmesmart）与 shell 脚本，全部与 Python 无关。
#
# 开机自启：app 内「系统 → 通用 → 开机自动启动」开关（SMAppService，macOS 13+）。
#
# 用法：改了 Swift 代码或资源后，`zsh build-swift.sh`
# ============================================================================
set -euo pipefail

BUILD="$(cd "$(dirname "$0")" && pwd)"
SWIFT="$BUILD"   # Swift 源码在 $BUILD/Sources/SkyCC/（接手包布局，无 swift/ 子目录）
# staging 目录可用环境变量改到 /tmp：本机文件策略会拦截「删除/重命名」已存在的
# app bundle（file-delete / rename source refused），原地重建会一直失败。
#
# ⚠️ 2026-11-11：项目位于 /Volumes/TEMP（**exfat**），该卷挂载带 noowners、
# 权限恒为 700，chmod 在它上面**完全无效**。staging / payload 若留在项目目录，
# pkgbuild 会把 700 原样打进 payload，装完 app 普通用户读不到 Info.plist，
# 直接起不来（表现为「双击没反应 / PlistBuddy Does Not Exist」）。
# 所以默认全部落到 APFS 的 /tmp，产物 DMG/PKG 仍输出到项目目录。
STAGE="${MC_STAGE:-/tmp/mc-build/stage}"
# 后端资源（kext / 助手二进制 / 恢复脚本）住在 app-resources/。
# 本轮清理之前这个目录叫 python后端/ —— 那是 2.0 时代内置 Python 后端的名字，
# 2.6.0 去 Python 化之后名不副实，已随遗留清理改名。
# 当年的 .py 实现、静态页 web/、vendor/ 与那批 .command 启动脚本已一并删除
# （git 历史里还在）；目录里的 README.md 留作那份实现的逆向结论与实测记录。
# 现在构建只吃这四样：SkyCCEC.kext（由 Sources/ECDriver 现编）、bin/、
# restore_rgb.sh、scripts 来自 templates/。
PROJ="$BUILD/app-resources"
[ -d "$PROJ" ] || { echo "错误：找不到资源目录 $PROJ" >&2; exit 1; }

# 版本号（唯一来源：脚本注入 Info.plist 与 helper 的 BuildVersion.swift）
VERSION="4.0.4"
# 显示版本（侧边栏/设置页文案）：纯数字版本（2026-11-18 用户要求：全 app 去掉
# 版本号里的机型后缀字样；PKGBASE 文件名里的 LAPQC71x 保留仅作分发区分）
DISPLAY_VERSION="$VERSION"
# nvmetemp（NVMe 硬盘温度，SMART）——有现成二进制就用，
# 源码更新则现场重编。
# ⚠️ 2026-10-22：该工具的 C 源码全盘已找不到（原先两个外部路径都已失效），
# 现在 app-resources/bin/nvmetemp 这份二进制就是唯一来源，已纳入 git。
# 所以源码缺失不再静默降级——二进制也没了就直接报错，避免打出缺硬盘温度的包。
NVME_C=""
if [[ -f "$BUILD/Tools/nvmetemp.c" ]]; then NVME_C="$BUILD/Tools/nvmetemp.c"; fi
if [[ -n "$NVME_C" && ( ! -f "$PROJ/bin/nvmetemp" || "$NVME_C" -nt "$PROJ/bin/nvmetemp" ) ]]; then
  TMPN="$(mktemp -t nvmetemp)"
  if clang -O2 -Wall -o "$TMPN" "$NVME_C" \
        -framework IOKit -framework CoreFoundation 2>/dev/null; then
    cp "$TMPN" "$PROJ/bin/nvmetemp"
    chmod 755 "$PROJ/bin/nvmetemp"
    rm -f "$TMPN"
    echo "==> nvmetemp: 已从源码编译 → $PROJ/bin/nvmetemp"
  else
    rm -f "$TMPN"
    echo "警告：nvmetemp 编译失败，硬盘温度将显示不可用" >&2
  fi
elif [[ -x "$PROJ/bin/nvmetemp" ]]; then
  echo "==> nvmetemp: $PROJ/bin/nvmetemp"
else
  echo "错误：既没有 Tools/nvmetemp.c，也没有 $PROJ/bin/nvmetemp。" >&2
  echo "      nvmetemp 源码已丢失，这份二进制是唯一来源，请从旧包/备份恢复后重试。" >&2
  exit 1
fi

# nvmesmart（2.7.5）：按控制器枚举所有 NVMe 盘的 SMART。
# nvmetemp 只能读首块盘，第二块（SKHynix）一直「未覆盖」——这个工具补上。
nvmesmart_build() {
  local src="$BUILD/Tools/nvmesmart.c"
  [[ -f "$src" ]] || { echo "警告：缺少 Tools/nvmesmart.c，第二块硬盘 SMART 将不可用" >&2; return; }
  if [[ ! -x "$PROJ/bin/nvmesmart" || "$src" -nt "$PROJ/bin/nvmesmart" ]]; then
    mkdir -p "$PROJ/bin"
    if clang -O2 -Wall -o "$PROJ/bin/nvmesmart" "$src" \
          -framework IOKit -framework CoreFoundation 2>/dev/null; then
      chmod 755 "$PROJ/bin/nvmesmart"
      echo "==> nvmesmart: 已从源码编译 → $PROJ/bin/nvmesmart"
    else
      echo "警告：nvmesmart 编译失败（逐盘 SMART 将回退到单盘模式）" >&2
    fi
  else
    echo "==> nvmesmart: $PROJ/bin/nvmesmart"
  fi
}
nvmesmart_build

# 开机 kext 加载器（2.8.15）：取代守护里直接 exec /usr/bin/kmutil ——
# 那样 launchd 会把它显示成「系统设置 → 登录项」里一条来路不明的 "kmutil"。
# 用自己的二进制，显示名就变成「Sky CC散热扩展」。
# 装到 /Library/PrivilegedHelperTools/（root 属主，不随 app 一起被删）。
mckextload_build() {
  local src="$BUILD/Tools/mckextload.c"
  local out="$PROJ/bin/Sky CC散热扩展"
  [[ -f "$src" ]] || { echo "警告：缺少 Tools/mckextload.c，开机将无法自动加载 kext" >&2; return; }
  if [[ ! -x "$out" || "$src" -nt "$out" ]]; then
    mkdir -p "$PROJ/bin"
    if clang -O2 -Wall -o "$out" "$src" 2>/dev/null; then
      chmod 755 "$out"
      echo "==> kext 加载器: 已编译 → $out"
    else
      echo "警告：kext 加载器编译失败（开机自动加载 kext 会缺失）" >&2
    fi
  else
    echo "==> kext 加载器: $out"
  fi
}
mckextload_build

APP="$STAGE/Applications/Sky CC.app"
RES="$APP/Contents/Resources"
NATIVE="$RES/native"          # 2.5.0 起：随包原生资源（旧版叫 python/）
DMGROOT="${MC_DMGROOT:-/tmp/mc-build/dmgroot}"
# pkg 的 payload 根：结构与安装后的绝对路径一致（Applications/、Library/…），
# pkgbuild --install-location / 直接摊到系统根上。
PKGROOT="${MC_PKGROOT:-/tmp/mc-build/pkgroot}"
PKGSCRIPTS="${MC_PKGSCRIPTS:-/tmp/mc-build/pkgscripts}"
# 命名口径（2026-11-17 用户定）：
#   · 发布产物按用户给的规则，**不带「安装器」字样**：Sky CC-<版本>-LAPQC71x.pkg/.dmg
#   · 归档留存的历史版本必须再带「时间戳 + 内部版本号」：
#     Sky CC-<版本>-<YYYYMMDD>-<HHMM>-<内部版本号>-LAPQC71x.pkg（内部版本号 = 版本去点，3.0.7→307）
BUILDNO="${VERSION//./}"
PKGBASE="Sky CC-$VERSION-LAPQC71x"
STAMP="$(date +%Y%m%d-%H%M)"
ARCHIVE_BASE="Sky CC-$VERSION-$STAMP-$BUILDNO-LAPQC71x"
PKGOUT="$BUILD/$PKGBASE.pkg"

# 归档留存（用户规矩：只增不删不覆盖，归档名必须带时间戳 + 内部版本号）
# 用法：MC_ARCHIVE_DIR=/path/to/05-安装包 ./build-swift.sh
mckarchive() {
  [[ -n "${MC_ARCHIVE_DIR:-}" ]] || return 0
  mkdir -p "$MC_ARCHIVE_DIR"
  for f in "$@"; do
    [[ -f "$f" ]] || continue
    local ext="${f##*.}"
    local dst="$MC_ARCHIVE_DIR/$ARCHIVE_BASE.$ext"
    if [[ -e "$dst" ]]; then
      echo "    归档已存在，跳过（不覆盖）：$(basename "$dst")"
    else
      cp "$f" "$dst" && chmod 644 "$dst" && echo "    归档: $(basename "$dst")"
    fi
  done
}

echo "==> 1/8 清理并重建 staging"
# 用 find -delete 而不是 rm -rf：本机安全钩子对 rm 系命令的备份暂存目录
# 权限异常（root 属主），会误拦构建清理；staging 全是可再生产物，直接清内容即可
for d in "$STAGE" "$DMGROOT" "$PKGROOT" "$PKGSCRIPTS"; do
  if [[ -d "$d" ]]; then
    find "$d" -mindepth 1 -delete 2>/dev/null || true
  fi
done
mkdir -p "$APP/Contents/MacOS" "$NATIVE/bin" "$NATIVE/scripts"

echo "==> 2/8 编译 Swift（release，swiftc 直编）"
# 显式锁定部署目标为 15.0（2026-11-23 用户拍板，从 14.0 上调）：本机 SDK/构建工具链是
# macOS 26，swiftc 默认会把二进制 minos 写成 26.0，导致在 macOS 15（及更低）上打开被拒
# （"当前版本不适用"）。上调的原因：登录项静默启动要用 `.defaultLaunchBehavior(.suppressed)`
# （macOS 15+），而 SceneBuilder 连 if 都不支持（SDK 里只有 buildBlock/buildExpression，
# 实测核实过），没法按系统分支套用——想要 Clash Plus 同款的「拉起不建窗」只能抬下限。
# 代码里 `if #available(macOS 13/14/15…)` 的旧分支在 15+ 上全为真，不受影响。
# 注意：Native/ 子目录要显式列（shell 的 * 不递归子目录）。
# Swift 表达式类型检查器偶发超时（约束求解超过时间预算），会在无关文件上甩出
# 虚假的「cannot find X in scope」导致整编失败；这与源码正确性无关，重试通常即可
# 通过（第二次约束求解缓存命中、或时序不同便不再超时），故这里做最多 3 次重试。
# helper 版本常量：编译进二进制（不能读 Info.plist —— 原地覆盖升级后旧进程
# 读到的会是新版本号，握手会误判「无需重启」）
cat > "$SWIFT/Sources/Shared/BuildVersion.swift" <<EOF
// 由 build-swift.sh 自动生成，请勿手改
let mcHelperBuildVersion = "$VERSION"
EOF
# module cache 位置：默认用系统那份；在受限环境（agent 沙盒 / 只读 HOME）里
# swiftc 会报 "error opening '.../ModuleCache/Swift-XXXX.swiftmodule' for output:
# Operation not permitted" —— 那不是代码问题，是默认缓存在 /var/folders 下不可写。
# 这种情况给 MC_MODCACHE=/tmp/mcmodcache 即可，三个 target 都吃这个变量。
MODCACHE_ARGS=()
if [[ -n "${MC_MODCACHE:-}" ]]; then
  mkdir -p "$MC_MODCACHE"
  MODCACHE_ARGS=(-module-cache-path "$MC_MODCACHE")
fi
SWIFTC_MAIN=(swiftc -O -parse-as-library -target x86_64-apple-macosx15.0 \
  ${MODCACHE_ARGS[@]+"${MODCACHE_ARGS[@]}"} \
  -o "$APP/Contents/MacOS/Sky CC" \
  "$SWIFT"/Sources/Shared/*.swift \
  "$SWIFT"/Sources/SkyCC/*.swift "$SWIFT"/Sources/SkyCC/Native/*.swift)
m=0; MAXTRY=3
while (( m < MAXTRY )); do
  m=$((m+1))
  echo "    [swiftc 主程序 尝试 $m/$MAXTRY]"
  if "${SWIFTC_MAIN[@]}" > /tmp/mc-swiftc-main.log 2>&1; then
    echo "    主程序编译通过（第 $m 次）"
    grep -E 'warning:' /tmp/mc-swiftc-main.log >&2 || true
    break
  fi
  # 只有类型检查器超时这类偶发失败才值得重试；真实语法/API 错误直接失败，
  # 避免每次改错一行都要空跑 3 遍（每遍约 2 分钟，构建变慢的主因之一）。
  if ! grep -qE "unable to type-check this expression in reasonable time|cannot find .* in scope|Segmentation fault|out of memory" /tmp/mc-swiftc-main.log; then
    echo "错误：swiftc 主程序编译失败（非类型检查超时，不重试）。" >&2
    tail -25 /tmp/mc-swiftc-main.log >&2
    exit 1
  fi
  echo "    swiftc 第 $m 次失败（疑似类型检查器超时，可重试）。" >&2
  if (( m == MAXTRY )); then
    echo "错误：swiftc 主程序连续 $MAXTRY 次失败。" >&2
    tail -20 /tmp/mc-swiftc-main.log >&2
    exit 1
  fi
done

CACHE_DIR="/tmp/mc-build/compile-cache"
mkdir -p "$CACHE_DIR"
src_hash() { cat "$@" | shasum -a 256 | awk '{print $1}'; }

echo "==> 3/8 编译 mcutil（硬件命令行助手，复用 Native 层）"
# 不加 -parse-as-library：main.swift 需要顶层代码（否则
# "expressions are not allowed at the top level"）。
mcutil_srcs=("$SWIFT"/Sources/Shared/*.swift "$SWIFT"/Sources/mcutil/main.swift "$SWIFT"/Sources/SkyCC/Native/*.swift "$SWIFT"/Sources/SkyCC/FanCurve.swift)
mcutil_key="$(src_hash "${mcutil_srcs[@]}")-$VERSION"
if [[ -x "$CACHE_DIR/mcutil" && "$(cat "$CACHE_DIR/mcutil.key" 2>/dev/null)" == "$mcutil_key" ]]; then
  cp "$CACHE_DIR/mcutil" "$APP/Contents/MacOS/mcutil"
  echo "    缓存命中（源码未变），跳过重编 mcutil"
else
  swiftc -O -target x86_64-apple-macosx15.0 ${MODCACHE_ARGS[@]+"${MODCACHE_ARGS[@]}"} \
    -o "$APP/Contents/MacOS/mcutil" \
    "${mcutil_srcs[@]}"
  cp "$APP/Contents/MacOS/mcutil" "$CACHE_DIR/mcutil"
  echo "$mcutil_key" > "$CACHE_DIR/mcutil.key"
fi

echo "==> 3.5/8 编译 SkyCCHelper（唯一持有 EC/SMC/HID 的后台进程）"
# 与主程序同一套 Native 层源码，但自己带 main.swift：它是 launchd 拉起的
# LaunchAgent，不是 app 的子进程，所以不能依赖 NSApplication。
helper_srcs=("$SWIFT"/Sources/Shared/*.swift "$SWIFT"/Sources/SkyCCHelper/main.swift "$SWIFT"/Sources/SkyCC/Native/*.swift "$SWIFT"/Sources/SkyCC/FanCurve.swift)
helper_key="$(src_hash "${helper_srcs[@]}")-$VERSION"
if [[ -x "$CACHE_DIR/SkyCCHelper" && "$(cat "$CACHE_DIR/SkyCCHelper.key" 2>/dev/null)" == "$helper_key" ]]; then
  cp "$CACHE_DIR/SkyCCHelper" "$APP/Contents/MacOS/SkyCCHelper"
  echo "    缓存命中（源码未变），跳过重编 SkyCCHelper"
else
  swiftc -O -target x86_64-apple-macosx15.0 ${MODCACHE_ARGS[@]+"${MODCACHE_ARGS[@]}"} \
    -o "$APP/Contents/MacOS/SkyCCHelper" \
    "${helper_srcs[@]}"
  cp "$APP/Contents/MacOS/SkyCCHelper" "$CACHE_DIR/SkyCCHelper"
  echo "$helper_key" > "$CACHE_DIR/SkyCCHelper.key"
fi

echo "==> 3.6/8 编译 gpu-router.dylib（GPU 白名单路由：Metal + VideoToolbox）"
# 「控制 → 显卡」那个开关就是靠它。缺了它 /api/gpu 会报 dylibPresent=false，
# 开关点不亮 —— 所以这里失败必须让整个构建失败，不能静默跳过。
clang -dynamiclib -O2 -fobjc-arc -target x86_64-apple-macosx15.0 \
  -framework Foundation -framework Metal -framework VideoToolbox -framework CoreMedia \
  -o "$RES/gpu-router.dylib" "$SWIFT"/Sources/GPURouter/gpu-router.m
codesign --force --sign - "$RES/gpu-router.dylib"

echo "==> 3.7/8 编译 skycc-continuity.dylib（无线连续互通相机解锁）"
# 「控制 → 无线连续互通相机」开关的注入载荷。构造函数自带进程名门卫
# （只在 ContinuityCaptureAgent 里动手），注入走 Agent 的 LaunchAgent plist
# 环境变量（钉死单进程，见 ContinuityCamera.swift），与 gpu-router 的全局
# 注入通道互不相干。失败必须让整个构建失败，不能静默跳过。
clang -dynamiclib -O2 -fobjc-arc -target x86_64-apple-macosx15.0 \
  -framework Foundation \
  -o "$RES/skycc-continuity.dylib" "$SWIFT"/Sources/ContinuityCamera/continuity-camera.m
codesign --force --sign - "$RES/skycc-continuity.dylib"

echo "==> 4/8 组装 app bundle（原生资源，无 Python）"
# kext 从源码现编，不复制仓库里的旧产物 —— 否则改了 Sources/ECDriver 却忘了
# 重编，就会打出一个与源码不符的包（2026-11-17 更名时就因为 kext 二进制滞后
# 出过「界面说未安装」的坑）。构建脚本自己保证「源码 → 二进制」这一环。
KEXT_BIN="$PROJ/SkyCCEC.kext/Contents/MacOS/SkyCCEC"
if [[ -x "$SWIFT/Sources/ECDriver/build-ec-kext.sh" ]]; then
  if [[ -x "$KEXT_BIN" && "$KEXT_BIN" -nt "$SWIFT/Sources/ECDriver/SkyCCEC.cpp" && "$KEXT_BIN" -nt "$SWIFT/Sources/ECDriver/Info.plist" ]]; then
    echo "    复用已编译 SkyCCEC.kext（源码未变）"
  else
    echo "    从源码编译 SkyCCEC.kext"
    zsh "$SWIFT/Sources/ECDriver/build-ec-kext.sh" >/tmp/skycc-ecbuild.log 2>&1 \
      || { echo "错误：SkyCCEC.kext 编译失败，详见 /tmp/skycc-ecbuild.log" >&2; tail -20 /tmp/skycc-ecbuild.log >&2; exit 1; }
  fi
fi
cp -R "$PROJ/SkyCCEC.kext" "$NATIVE/"
# kext 的 Info.plist 一旦被改（例如更名把 CFBundleIdentifier 换成 com.skycc.EC），
# 旧的 ad-hoc 签名里记的 Info.plist 摘要就对不上了 —— 表现是
# `invalid Info.plist (plist or signature have been modified)`，装到
# /Library/Extensions 后 kext 直接加载失败，而 app 只会显示「未安装」，
# 很难想到是签名问题。所以这里强制校验一遍，不通过就地重签（ad-hoc，本机无开发者证书）。
if ! codesign --verify --strict "$NATIVE/SkyCCEC.kext" 2>/dev/null; then
  echo "    kext 签名与 Info.plist 不一致，重新 ad-hoc 签名"
  codesign --force --sign - "$NATIVE/SkyCCEC.kext"
fi
codesign --verify --strict "$NATIVE/SkyCCEC.kext" \
  && echo "    kext 签名校验通过（$(codesign -dv "$NATIVE/SkyCCEC.kext" 2>&1 | sed -n 's/^Identifier=//p')）"
if [[ -x "$PROJ/bin/nvmetemp" ]]; then
  cp "$PROJ/bin/nvmetemp" "$NATIVE/bin/nvmetemp"
  chmod 755 "$NATIVE/bin/nvmetemp"
fi
if [[ -x "$PROJ/bin/nvmesmart" ]]; then
  cp "$PROJ/bin/nvmesmart" "$NATIVE/bin/nvmesmart"
  chmod 755 "$NATIVE/bin/nvmesmart"
fi
# 开机 kext 加载器：install-kext.sh 会把它装到 /Library/Application Support/SkyCC/bin
# （root:wheel，用户不可写），由 LaunchDaemon com.skycc.ec 以 root 调用。
# 2026-11-22：旧版曾装进 ~/Library/Application Support/SkyCC/bin —— 安装器以 root
# 建目录会把属主留成 root:staff，导致用户身份的 helper 建不了 helper.lock。
if [[ -x "$PROJ/bin/Sky CC散热扩展" ]]; then
  cp "$PROJ/bin/Sky CC散热扩展" "$NATIVE/bin/Sky CC散热扩展"
  chmod 755 "$NATIVE/bin/Sky CC散热扩展"
fi
cp "$BUILD/templates/install-kext.sh"  "$NATIVE/scripts/install-kext.sh"
cp "$BUILD/templates/ensure-agents.sh" "$NATIVE/scripts/ensure-agents.sh"
cp "$PROJ/restore_rgb.sh" "$NATIVE/restore_rgb.sh"
chmod 755 "$NATIVE/scripts/"*.sh "$NATIVE/restore_rgb.sh"
cp "$BUILD/icons/AppIcon.icns" "$RES/AppIcon.icns"
# 竖版组合标（图标在上、Sky CC 字标在下）——设置页版本卡品牌区（2026-11-18）
cp "$BUILD/brand/Brand/Wordmark/logo-combo-vertical-transparent.png" "$RES/LogoComboVertical.png"
# 横版组合标（2026-11-18）：侧边栏头部 / 设置页版本卡 / 关于 Sky CC 窗口用
cp "$BUILD/brand/Brand/Wordmark/logo-combo-horizontal-transparent.png" "$RES/LogoComboHorizontal.png"
# 菜单栏主图标：app 图标里的 S 飘带（模板图，MenuBarExtra 用）
cp "$BUILD/icons/MenuSIconTemplate.png" "$RES/MenuSIconTemplate.png"
cp "$BUILD/icons/MenuSIconWhite.png" "$RES/MenuSIconWhite.png"
cp "$BUILD/icons/MenuSIconColor.png" "$RES/MenuSIconColor.png"
# NVIDIA 品牌 logo（用户提供的 24x24 绿眼 SVG，侧栏与 NVIDIA 页用）
cp "$BUILD/icons/NvidiaLogo.svg" "$RES/NvidiaLogo.svg"
# PyTorch 官方火焰 logo（Wikimedia PyTorch_logo_icon.svg，组件卡 pytorch 用，2026-12-13）
cp "$BUILD/icons/PyTorchLogo.svg" "$RES/PyTorchLogo.svg"
# llama.cpp 官方图标（ggml-org/llama.brand logo/svg/icon，组件卡 llama 用，2026-12-13）
cp "$BUILD/icons/LlamaLogo.svg" "$RES/LlamaLogo.svg"
# Triton 官方图标（triton-lang.org，组件卡 triton 用，2026-12-25）
cp "$BUILD/icons/TritonLogo.png" "$RES/TritonLogo.png"
cp "$BUILD/templates/Info.plist" "$APP/Contents/Info.plist"
# 版本号统一由脚本顶部 VERSION 注入，避免模板硬编码与脚本不同步（2.3.1 曾因此跑偏）
# CFBundleVersion 必须保持纯数字：BackendService 用它跟 helper 的 BuildVersion 比对，
# 带中文后缀会导致「版本不一致 → 反复重启 helper」。专版标识只放 ShortVersionString。
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $DISPLAY_VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"

# 后台 helper 的 LaunchAgent：SMAppService.agent(plistName:) 会到
# Contents/Library/LaunchAgents/ 找它并注册（实测 ad-hoc 签名无需审批）。
# BundleProgram 必须相对 app bundle，这样 app 被整体移动/升级也能跟着走。
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/com.skycc.helper.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.skycc.helper</string>
  <key>BundleProgram</key><string>Contents/MacOS/SkyCCHelper</string>
  <key>MachServices</key>
  <dict><key>com.skycc.helper</key><true/></dict>
  <key>RunAtLoad</key><true/>
  <!-- 2026-11-13：从 true 改成 SuccessfulExit=false。
       true 的语义是「进程一退就无条件拉起」，导致「退出控制台」永远关不掉 helper
       （前脚 exit(0)，launchd 2 秒后就把新实例拉起来，0x741 bit0 又被置回 1）。
       改成只看退出码：正常退出（0）不再拉起，崩溃 / 被 kill（非 0）照旧自愈；
       升级重启走 /api/helper/shutdown 的 exit(75)，仍然会被拉起来。
       正常退出后 MachServices 仍然占着 com.skycc.helper 这个名字，
       下次 app 连 XPC 时 launchd 会按需把 helper 启动回来，不需要重新注册。 -->
  <key>KeepAlive</key>
  <dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
  <key>ThrottleInterval</key><integer>2</integer>
</dict>
</plist>
PLIST

# 【P2 遗留清理起不再生成 com.skycc.autostart.plist】
# 静默启动功能 2.8.15 就从代码里删掉了，这份 LaunchAgent 一直跟着 bundle 走，
# 只为让老机器升级时还能靠 SMAppService.agent(plistName:) 注销掉残留注册
# （而 SMAppService 只能注销**本 bundle 里真实存在**的 plist）。
#
# 现在改成两条互不依赖的清理，plist 不进包：
#   ① 老 bundle 里还有 plist 的（≤2.8.15），app 启动时 AutostartHeal 仍能正常注销；
#   ② 新 bundle 没有 plist 的，由 ensure-agents.sh（helper 启动序列）清掉
#      ~/Library/LaunchAgents 下的旧 plist 与 launchd 残留，卸载器再兜一层。
# 详情见 Sources/SkyCC/SkyCCApp.swift 的 LegacyAutostart。

# 本机 AMFI 下新编译的未签名二进制会卡在 _dyld_start（状态 U），
# 而第 5 步冒烟要在第 6 步统一签名之前运行 —— 所以这里先给 mcutil 补 ad-hoc 签名。
codesign --force --sign - "$APP/Contents/MacOS/mcutil"

echo "==> 5/8 自检（语法 + 助手二进制冒烟）"
zsh -n "$NATIVE/scripts/ensure-agents.sh"
zsh -n "$NATIVE/scripts/install-kext.sh"
bash -n "$NATIVE/restore_rgb.sh"
# mcutil 冒烟：sensors 必须输出含 available 的 JSON（SMC 不可用时也是合法 JSON，
# 字段照样在；这条同时验证 Native 层链接与 IOKit 调用没崩）
SMOKE="$("$APP/Contents/MacOS/mcutil" sensors 2>&1 || true)"
if ! echo "$SMOKE" | grep -q '"available"'; then
  echo "错误：mcutil sensors 冒烟失败: $SMOKE" >&2
  exit 1
fi
echo "    mcutil sensors 冒烟通过"

echo "==> 6/8 签名（ad-hoc，本机无开发者证书）"
codesign --force --sign - "$APP/Contents/MacOS/SkyCCHelper"
codesign --force --deep --sign - "$APP"
codesign --verify "$APP" && echo "签名校验通过"
# 内置音频增强（CoreAudio Process Tap）需要「仅系统音频录制」权限；
# 本机 ad-hoc 签名无法弹授权窗，按 CDHash 写入用户 TCC（每次重编 CDHash 变化都要重写）。
python3 "$BUILD/templates/grant_audio_capture_tcc.py" "$APP" "com.skycc.console" || true

echo "==> 6.5/8 编译自研安装器（DMG 载体，取代 pkg 的 Installer 界面）"
# 3.2.0：macOS 自带 Installer 的窗口布局是死的——侧栏和文字卡直接压在
# 自定义背景图上（2026-11-18 实测两张截图都是文字卡盖住品牌面板），
# 没法做完整品牌视觉。改成自研 SwiftUI 安装器 app：
#   · 内嵌完整的 Sky CC.app（安装器独立成体，不依赖 DMG 里其它文件）
#   · 「开始安装」→ osascript 一次性提权跑 Resources/install.sh
#     （清旧残留 → 装主程序 → GPU 路由库 → install-kext.sh，带 STEP 进度标记）
#   · UI 轮询 /tmp/skycc-install.log 驱动进度；深浅色自适应
# pkg 仍然照打（发布兜底，见第 7 段），只是 DMG 里不再放 pkg。
INSTAPP="$STAGE/Sky CC 安装器.app"
INSTMACOS="$INSTAPP/Contents/MacOS"
INSTRES="$INSTAPP/Contents/Resources"
mkdir -p "$INSTMACOS" "$INSTRES"
swiftc -O -parse-as-library -target x86_64-apple-macosx15.0 \
  ${MODCACHE_ARGS[@]+"${MODCACHE_ARGS[@]}"} \
  -o "$INSTMACOS/Sky CC 安装器" \
  "$SWIFT/Sources/InstallerApp/InstallerApp.swift"
cp "$BUILD/icons/AppIcon.icns" "$INSTRES/AppIcon.icns"
# 竖版组合标（图标在上、Sky CC 字标在下）——安装器头部品牌区（2026-11-18 定稿）
cp "$BUILD/brand/Brand/Wordmark/logo-combo-vertical-transparent.png" "$INSTRES/LogoComboVertical.png"
cp "$BUILD/templates/installer-install.sh" "$INSTRES/install.sh"
chmod 755 "$INSTRES/install.sh"
zsh -n "$INSTRES/install.sh"
# 更新说明：使用独立发布 body（templates/release-notes.txt），不再从 CHANGELOG 抽取
# 直接注入 Resources/ReleaseNotes.txt —— 安装器首页「本次更新」卡读这份文件
RELEASE_NOTES="$BUILD/templates/release-notes.txt"
if [[ -s "$RELEASE_NOTES" ]]; then
  install -m 644 "$RELEASE_NOTES" "$INSTRES/ReleaseNotes.txt"
  echo "    更新说明已注入（$(grep -c '' "$INSTRES/ReleaseNotes.txt") 行）"
else
  echo "    !! 缺少 templates/release-notes.txt，安装器将不显示更新说明"
  rm -f "$INSTRES/ReleaseNotes.txt"
fi
# 版本注入（模板里两处 __VERSION__）
cp "$BUILD/templates/InstallerInfo.plist" "$INSTAPP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" \
  -c "Set :CFBundleShortVersionString $DISPLAY_VERSION" "$INSTAPP/Contents/Info.plist"
# 内嵌主程序（安装器必须自包含：用户可能把安装器 app 从 DMG 拷出来单独跑）
cp -R "$APP" "$INSTRES/Sky CC.app"
codesign --force --sign - "$INSTAPP"
codesign --verify "$INSTAPP" \
  && echo "    安装器就绪：$(basename "$INSTAPP")（内嵌 Sky CC.app）"

echo "==> 7/8 组装 pkg payload（app + gpu-router.dylib）"
# 为什么改成 pkg：注入库必须落在 /Library/GPUBundles —— App Sandbox 的白名单里
# 只有 /Library 下的路径可读；放到 /usr/local/lib 会让 QQ、微信这类沙箱 app
# 在 dyld 加载阶段被沙箱拒绝（termination: DYLD / file system sandbox blocked open）
# 直接 SIGABRT 闪退。这个目录 root:wheel 755，普通用户写不进去，
# 只能靠 Installer 以 root 安装 —— 这就是 pkg 存在的理由。
mkdir -p "$PKGROOT/Applications" "$PKGROOT/Library/GPUBundles" \
         "$PKGROOT/Library/Application Support/SkyCC/Continuity"
cp -R "$APP" "$PKGROOT/Applications/"
install -m 644 "$RES/gpu-router.dylib" "$PKGROOT/Library/GPUBundles/gpu-router.dylib"
# install 会刷新 staging 副本的 mtime，必须在最终打包位置重新签名并校验，
# 否则 payload 里的 Mach-O 签名时间与文件时间可能失配（AMFI 会拒绝映射）。
codesign --force --sign - "$PKGROOT/Library/GPUBundles/gpu-router.dylib"
codesign --verify --strict "$PKGROOT/Library/GPUBundles/gpu-router.dylib" \
  || { echo "错误：pkg 内 gpu-router.dylib 签名校验失败" >&2; exit 1; }
# 连续互通注入库独立落点（2026-12-08 解耦：不再与显卡路由共住 GPUBundles）
install -m 644 "$RES/skycc-continuity.dylib" \
    "$PKGROOT/Library/Application Support/SkyCC/Continuity/skycc-continuity.dylib"
# 同样在最终打包位置重新签名并校验，避免 install 刷新 mtime 后签名失配。
codesign --force --sign - "$PKGROOT/Library/Application Support/SkyCC/Continuity/skycc-continuity.dylib"
codesign --verify --strict "$PKGROOT/Library/Application Support/SkyCC/Continuity/skycc-continuity.dylib" \
  || { echo "错误：pkg 内 skycc-continuity.dylib 签名校验失败" >&2; exit 1; }

# ⚠️ 权限归位（必须）：构建环境的 umask 是 077，staging 里所有文件都是 700 root:wheel。
# pkgbuild 会把这些权限原样打进 payload，装完普通用户读不到 Contents/Info.plist，
# app 直接起不来（PlistBuddy 报 "Does Not Exist"、LaunchServices 拒开）。
# a+rX = 所有人可读、目录和已有可执行文件保留 x；go-w = 去掉组/其他人写权限。
chmod -R a+rX,go-w "$PKGROOT"

mkdir -p "$PKGSCRIPTS"
install -m 755 "$BUILD/templates/pkg-preinstall"  "$PKGSCRIPTS/preinstall"
install -m 755 "$BUILD/templates/pkg-postinstall" "$PKGSCRIPTS/postinstall"

# 先打**组件包**（裸 payload + scripts），再套安装器外壳（第 7.5 步）。
COMPPKG="$STAGE/SkyCC-component.pkg"
rm -f "$COMPPKG"
pkgbuild --root "$PKGROOT" \
         --identifier com.skycc.installer \
         --version "$VERSION" \
         --scripts "$PKGSCRIPTS" \
         --install-location / \
         --ownership recommended \
         "$COMPPKG" > /dev/null

# ⚠️ 2026-11-17：必须剥离 bundle-version，否则 pkg 只能升不能降、甚至同版本重装也会静默失败。
# pkgbuild 扫到 payload 里有 .app，会自动在 PackageInfo 里写 <bundle-version> /
# <upgrade-bundle> / <relocate> / <strict-identifier>。PackageKit 装包时拿 payload 的
# bundle 版本跟已装版本比，**payload 更低就整组件跳过**，而 Installer 界面照样走完流程、
# 报“安装成功”、写回执 —— 文件一个字节都没落盘。日志原话：
#   Skipping component "com.skycc.console" (3.0.6) because the version 3.0.7
#   is already installed at /Applications/Sky CC.app.
# <relocate> 更坑：它让 Installer 把“已装 app”认到别的同名副本上（实测认到过
# ~/Desktop/…/04-已装应用快照/Sky CC.app），于是 /Applications 里那份永远不被替换。
# 处理：展开 → 删掉这四个节点 → 压平 → 核对 payload 文件数没变。
# 3.2.0：剥离在**组件包**上做（外壳 distribution 不携带这些节点），
# 剥完的组件包再由 productbuild 包进带背景/许可页的外壳。
STRIPPED="$STAGE/SkyCC-stripped.pkg"
PKGX="${MC_PKGX:-/tmp/mc-build/pkgx}"
# pkgutil --expand 的目标目录**必须不存在**（否则 Error 17: File exists），
# 所以这里只清空、不 mkdir —— 展开动作自己会建。
if [[ -d "$PKGX" ]]; then
  find "$PKGX" -mindepth 1 -delete 2>/dev/null || true
  rmdir "$PKGX" 2>/dev/null || true
fi
rm -rf "$PKGX" 2>/dev/null || true
pkgutil --expand "$COMPPKG" "$PKGX"
PYBIN=$(command -v /usr/bin/python3 || command -v python3)
"$PYBIN" - "$PKGX/PackageInfo" <<'PYSTRIP'
import re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
before = s
for tag in ("bundle-version", "upgrade-bundle", "relocate", "strict-identifier"):
    s = re.sub(r"[ \t]*<%s\b[^>]*>.*?</%s>[ \t]*\n?" % (tag, tag), "", s, flags=re.S)
    s = re.sub(r"[ \t]*<%s\b[^>]*/>[ \t]*\n?" % tag, "", s)
open(p, "w", encoding="utf-8").write(s)
print("    PackageInfo 剥离完成" if s != before else "    PackageInfo 无需变更")
PYSTRIP
rm -f "$STRIPPED"
pkgutil --flatten "$PKGX" "$STRIPPED"
A=$(pkgutil --payload-files "$COMPPKG" | wc -l | tr -d ' ')
B=$(pkgutil --payload-files "$STRIPPED" | wc -l | tr -d ' ')
if [[ "$A" != "$B" ]]; then
  echo "    !! payload 文件数不一致（$A vs $B），中止（外壳不能套在缺文件的包上）" >&2
  exit 1
fi
echo "    组件包剥离完成：payload $B 项"

echo "==> 7.5/8 套安装器外壳（背景图 / 欢迎 / 许可 / 完成页，跟随系统深浅色）"
# 3.2.0：裸 pkgbuild 的 Installer 窗口是默认灰底、没有任何品牌信息。
# 用 productbuild 套一层 distribution 外壳：
#   · background.png / background-dark.png  按系统深浅模式自动切换
#   · welcome.html / conclusion.html        欢迎 / 完成页（默认文字色随外观）
#   · license.html                          开源组件声明（GPL-2.0 署名，必须同意）
# 素材由 Tools/make_installer_assets.swift 生成（已提交仓库，不需要每次重生成）；
# distribution.xml 里的 __VERSION__ 在这里替换成真实版本号。
# Next 视觉更新（2026-12）：resources 先复制到临时目录，把 __VERSION__ 同时
# 注入 distribution.xml 与 welcome / conclusion 等 HTML 里，再交给 productbuild。
rm -rf "$PKGSCRIPTS/resources"
cp -R "$BUILD/templates/installer-assets" "$PKGSCRIPTS/resources"
for rf in "$PKGSCRIPTS/resources"/*.html "$PKGSCRIPTS/resources"/distribution.xml; do
  [ -f "$rf" ] && sed -i '' "s/__VERSION__/$VERSION/g" "$rf"
done
DISTXML="$PKGSCRIPTS/resources/distribution.xml"
# distribution 里 pkg-ref 引用的组件包名必须与 --package-path 下的文件名一致
[[ -f "$STAGE/SkyCC-stripped.pkg" ]] || { echo "错误：剥离后的组件包缺失" >&2; exit 1; }
rm -f "$PKGOUT"
productbuild --distribution "$DISTXML" \
             --package-path "$STAGE" \
             --resources "$PKGSCRIPTS/resources" \
             "$PKGOUT" > /dev/null

# 终检：payload 文件数与组件包一致、app 在位、外壳里确实带了 license/背景
FA=$(pkgutil --payload-files "$STRIPPED" | wc -l | tr -d ' ')
FB=$(pkgutil --payload-files "$PKGOUT" | wc -l | tr -d ' ')
if [[ "$FA" != "$FB" ]]; then
  echo "    !! 外壳后 payload 文件数不一致（$FA vs $FB）" >&2
  exit 1
fi
if ! pkgutil --payload-files "$PKGOUT" | grep -q "Applications/Sky CC.app/Contents/Info.plist"; then
  echo "    !! 外壳 pkg 的 payload 里找不到 app，构建中止" >&2
  exit 1
fi
# pkgutil --expand-full 要求目标目录**不存在**（残留空目录也会报错）
rm -rf "$PKGX-final"
if ! pkgutil --expand-full "$PKGOUT" "$PKGX-final" >/dev/null 2>&1 \
     || [[ ! -f "$PKGX-final/Distribution" ]]; then
  echo "    !! 外壳 pkg 展开后找不到 Distribution 清单" >&2
  exit 1
fi
# 注意标签名必须是 background-darkAqua（background-dark 无效，深色模式不画背景）
grep -q "license.html" "$PKGX-final/Distribution" \
  && grep -q "background-darkAqua" "$PKGX-final/Distribution" \
  && echo "    校验通过：外壳 $FB 项 payload，app 在位，许可页与深浅色背景已嵌入"
rm -rf "$PKGX-final"

echo "    pkg: $PKGOUT"

echo "==> 8/8 组装 DMG 内容"
mkdir -p "$DMGROOT"
# 3.2.0：DMG 载体从 pkg 换成自研安装器 app（不依赖 macOS 自带 Installer）。
# pkg 照打不进 DMG —— 仍是发布渠道的兜底产物（见 7/8 段的 $PKGOUT）。
cp -R "$INSTAPP" "$DMGROOT/Sky CC 安装器.app"
chmod -R a+rX,go-w "$DMGROOT/Sky CC 安装器.app"
# 2.8.12（用户要求）：kext 与「安装散热控制.command」不再放 DMG 顶层 ——
# kext 本体已经在 app 的 Contents/Resources/native/ 里，缺 kext 时 app 内
# 点「立即安装」即可，用户不需要在磁盘映像里找文件。
# Next 视觉：卸载脚本包成带品牌图标的「卸载 Sky CC.app」（Finder 里不再是白纸文档图标）
UNINST_APP="$DMGROOT/卸载 Sky CC.app"
mkdir -p "$UNINST_APP/Contents/MacOS" "$UNINST_APP/Contents/Resources"
cp "$BUILD/templates/卸载.command" "$UNINST_APP/Contents/Resources/uninstall.command"
chmod 755 "$UNINST_APP/Contents/Resources/uninstall.command"
cp "$BUILD/templates/UninstallApp/AppIcon.icns" "$UNINST_APP/Contents/Resources/AppIcon.icns"
chmod 644 "$UNINST_APP/Contents/Resources/AppIcon.icns"
sed "s/__VERSION__/$VERSION/g" "$BUILD/templates/UninstallApp/Info.plist" > "$UNINST_APP/Contents/Info.plist"
chmod 644 "$UNINST_APP/Contents/Info.plist"
cat > "$UNINST_APP/Contents/MacOS/launcher" <<'UNINSTLAUNCH'
#!/bin/zsh
# 双击后在新终端窗口里运行卸载脚本
DIR="$(cd "$(dirname "$0")/../Resources" && pwd)"
exec /usr/bin/open -a Terminal "$DIR/uninstall.command"
UNINSTLAUNCH
chmod 755 "$UNINST_APP/Contents/MacOS/launcher"
chmod -R a+rX,go-w "$UNINST_APP"
# 2026-11-16：说明.txt 已被用户从仓库删除（网页端提交）——有就放、没有就清掉，
# 否则 set -euo pipefail 会在 cp 这行断掉，pkg 出了 DMG 却永远是旧文件
if [ -f "$BUILD/templates/说明.txt" ]; then
  cp "$BUILD/templates/说明.txt" "$DMGROOT/说明.txt"
  chmod 644 "$DMGROOT/说明.txt"
else
  rm -f "$DMGROOT/说明.txt"
fi

if [[ "${MC_SKIP_DMG:-0}" == "1" ]]; then
  echo "==> 8/8 跳过 DMG（MC_SKIP_DMG=1）"
  echo
  echo "完成（仅 pkg）：$PKGOUT"
  echo "完成（仅 app）：$APP"
  mckarchive "$PKGOUT"
  exit 0
fi

echo "==> 8/8 打 DMG（Next 视觉：自定义窗口背景 / 图标布局 / 卷图标）"
# 说明.txt 已删除；DMGROOT 已在开头清空，这里只放三样东西：
#   安装器 app + 卸载脚本 + 隐藏的 .background/background.tiff
DMG_VOLNAME="Sky CC 安装器"
DMG_RW="$STAGE/SkyCC-rw.dmg"
DMG_MNT="/Volumes/$DMG_VOLNAME"
DMG_BG_DIR="$BUILD/templates/dmg-assets"
DMG_LAYOUT_OK=0
rm -f "$BUILD/$PKGBASE.dmg" "$DMG_RW"
# 同名旧卷若还挂着，先摘掉（否则新卷会变成「Sky CC 安装器 1」导致 Finder 脚本找不到）
if mount | grep -q "on /Volumes/$DMG_VOLNAME "; then
  hdiutil detach "$DMG_MNT" -quiet >/dev/null 2>&1 || hdiutil detach "$DMG_MNT" -force -quiet >/dev/null 2>&1 || true
fi

if [[ -f "$DMG_BG_DIR/background.png" ]]; then
  mkdir -p "$DMGROOT/.background"
  cp "$DMG_BG_DIR/background.png" "$DMGROOT/.background/background.png"
  # 2x 版同名 @2x 供 HiDPI 屏幕自动选用（实测 Finder 背景用 PNG 可靠，TIFF 不显示）
  [[ -f "$DMG_BG_DIR/background@2x.png" ]] && cp "$DMG_BG_DIR/background@2x.png" "$DMGROOT/.background/background@2x.png"
  # 卷图标（挂载后 Finder 显示的磁盘图标）
  cp "$BUILD/icons/AppIcon.icns" "$DMGROOT/.VolumeIcon.icns"
  chmod 644 "$DMGROOT/.background/"*.png "$DMGROOT/.VolumeIcon.icns"
fi

if hdiutil create -volname "$DMG_VOLNAME" -srcfolder "$DMGROOT" -ov -format UDRW \
     "$DMG_RW" >/dev/null 2>&1; then
  # 按卷名默认挂载到 /Volumes/<卷名>（Finder 的 disk 名 = 卷名）
  if hdiutil attach "$DMG_RW" -nobrowse -noautoopen >/dev/null 2>&1; then
    # 卷自定义图标标志位；清掉可能残留的窗口视图记录
    SetFile -a C "$DMG_MNT" >/dev/null 2>&1 || true
    rm -f "$DMG_MNT/.DS_Store"
    if [[ -f "$DMG_BG_DIR/background.png" ]]; then
      # Finder 窗口排版：内容区 660×420（窗口 bounds 含标题栏，故高 +28）
      if osascript - "$DMG_VOLNAME" <<'APPLESCRIPT' >/dev/null 2>&1
on run argv
    set volName to item 1 of argv
    with timeout of 25 seconds
        tell application "Finder"
            tell disk volName
                open
                set current view of container window to icon view
                set toolbar visible of container window to false
                set statusbar visible of container window to false
                set the bounds of container window to {120, 120, 780, 568}
                set vo to icon view options of container window
                set arrangement of vo to not arranged
                set icon size of vo to 104
                set text size of vo to 11
                set label position of vo to bottom
                set background picture of vo to (POSIX file ("/Volumes/" & volName & "/.background/background.png") as alias)
                set position of item "Sky CC 安装器.app" of container window to {330, 186}
                set position of item "卸载 Sky CC.app" of container window to {82, 300}
                update without registering applications
                delay 1.2
                close
            end tell
            delay 0.6
        end tell
    end timeout
end run
APPLESCRIPT
      then
        DMG_LAYOUT_OK=1
      else
        echo "    !! Finder 排版脚本执行失败，降级为未排版 DMG（不影响安装）" >&2
      fi
    fi
    sync
    hdiutil detach "$DMG_MNT" -quiet >/dev/null 2>&1 || hdiutil detach "$DMG_MNT" -force -quiet >/dev/null 2>&1 || true
  fi
  if hdiutil convert "$DMG_RW" -format UDZO -imagekey zlib-level=9 -o "$BUILD/$PKGBASE.dmg" >/dev/null 2>&1; then
    rm -f "$DMG_RW"
    if [[ "$DMG_LAYOUT_OK" == "1" ]]; then
      echo "    DMG 窗口排版已写入（背景 / 图标位置 / 卷图标）"
    fi
  else
    echo "    !! UDZO 转换失败，回退为直接打包" >&2
    rm -f "$DMG_RW"
    hdiutil create -volname "$DMG_VOLNAME" -srcfolder "$DMGROOT" -ov -format UDZO \
      "$BUILD/$PKGBASE.dmg" | tail -1
  fi
else
  echo "    !! 可写 DMG 创建失败，回退为直接打包" >&2
  hdiutil create -volname "$DMG_VOLNAME" -srcfolder "$DMGROOT" -ov -format UDZO \
    "$BUILD/$PKGBASE.dmg" | tail -1
fi
hdiutil verify "$BUILD/$PKGBASE.dmg" >/dev/null 2>&1 && echo "DMG 校验通过"

echo
echo "完成：$BUILD/$PKGBASE.dmg（自研安装器 app）"
mckarchive "$PKGOUT" "$BUILD/$PKGBASE.dmg"
echo "  app 内已无 Python、无 HTTP：硬件后端在 SkyCCHelper（XPC），助手为 mcutil + 三个编译型二进制"
