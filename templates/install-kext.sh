#!/bin/zsh
# ============================================================================
# install-kext.sh —— Sky CC.app 内置的内核扩展安装脚本
#
# 调用方式：由 launcher 经
#   osascript -e "do shell script \"bash <本脚本>\" with administrator privileges"
# 以 root 身份运行（用户机器上会弹出系统密码框；沙箱/已提权环境直接通过）
#
# 特性：
#   - 幂等：kext 已加载且与包内二进制 / Info.plist 一致 → 直接退出；升级替换安全
#   - 日志：/tmp/skycc-kext-install.log（同时保留 stdout，供 app 读取失败原因）
#   - 非 root 调用时内部自动套 sudo（例如有人手动 bash 它）
#
# 2026-11-17：kext 从 TongfangFan.kext（第三方二进制、无源码）换成 SkyCCEC.kext
#（Sources/ECDriver 自维护，同时提供 EC 通道与 APERF/MPERF 实时频率）：
#   - 服务类名不同：TongfangFanDriver → SkyCCECDriver
#   - 装完会把旧 kext 与旧 LaunchDaemon 一并摘掉，免得两个驱动同时挂在同一个
#     PNP0C14 设备上抢 EC 邮箱
#   - macOS 26 起第三方 kext 不能热加载：新二进制先写入内核集合，重启后生效。
#     `kmutil load -p` 此时只会回 "requires a reboot"，脚本按这个分支正常退出。
# ============================================================================
set -u

HERE="$(cd "$(dirname "$0")/.." && pwd)"     # Resources/native
KEXT_SRC="$HERE/SkyCCEC.kext"
KEXT_DST="/Library/Extensions/SkyCCEC.kext"
KEXT_ID="com.skycc.EC"
SERVICE_CLASS="SkyCCECDriver"
DAEMON_LABEL="com.skycc.ec"
DAEMON_PLIST="/Library/LaunchDaemons/$DAEMON_LABEL.plist"

# 要彻底退役的旧东西（TongfangFan 时代 + MacConsole 时代 + 被合并掉的 MSR 驱动）
OLD_KEXTS=(
  "/Library/Extensions/TongfangFan.kext"
  "/Library/Extensions/SkyCCMSR.kext"
)
OLD_LABELS=(
  "com.skycc.TongfangFan"
  "com.macconsole.TongfangFan"
)

# 2.8.15：开机加载器用我们自己的二进制，不再让守护直接 exec /usr/bin/kmutil
# （那样「系统设置 → 登录项」里会显示成一条来路不明的 "kmutil"）。
#
# 2026-11-22（安装器大 bug 修正）：加载器原先放控制台用户的
# ~/Library/Application Support/SkyCC/bin，本脚本以 root 跑，
# `mkdir -p` 把该目录建成了 root:staff —— 而 helper 是用户身份跑的，
# 进去建 helper.lock 直接 EACCES，于是每 2 秒重启一次，全量功能离线。
# 现在改放系统级 /Library/Application Support/SkyCC/bin（root:wheel，
# 用户不可写——加载器会被 root 守护执行，绝不能给用户写入权），
# 顺便解决 FileVault 开启时开机读不到 home 下加载器的老问题。
LOADER_SRC="$HERE/bin/Sky CC散热扩展"
CONSOLE_USER="$(stat -f %Su /dev/console 2>/dev/null)"
USER_HOME=""
if [[ -n "$CONSOLE_USER" && -d "/Users/$CONSOLE_USER" ]]; then
  USER_HOME="/Users/$CONSOLE_USER"
else
  USER_HOME="${HOME:-/var/root}"
fi
LOADER_DIR="/Library/Application Support/SkyCC/bin"
LOADER_DST="$LOADER_DIR/Sky CC散热扩展"
# 旧位置（≤3.2.4）：加载器曾经放在用户支持库，升级时清走
LOADER_OLD_USER="$USER_HOME/Library/Application Support/SkyCC/bin/Sky CC散热扩展"
USER_SUPPORT="$USER_HOME/Library/Application Support/SkyCC"
LOG="/tmp/skycc-kext-install.log"

# 既写日志又把输出留给调用方（osascript 只回传 stdout，全导进日志的话
# app 拿不到任何原因，只能报「未知」）
exec > >(tee -a "$LOG") 2>&1
echo "=== $(date '+%Y-%m-%d %H:%M:%S') install-kext 开始 (euid=$(id -u)) ==="

if [[ ! -d "$KEXT_SRC" ]]; then
  echo "✗ app 内找不到 kext：$KEXT_SRC（安装包可能不完整，请重新拷贝 app）"
  exit 1
fi

kext_running() { ioreg -r -c "$SERVICE_CLASS" 2>/dev/null | grep -q "$SERVICE_CLASS"; }

# 磁盘上的 kext 是否和包内这份完全一致（二进制 + Info.plist）。
# 只比 CFBundleIdentifier 会漏掉旧版本（同 ID 不会触发替换），X15 这类
# 需要新 kext 才能识别 INOU 的升级就会被跳过。
kext_payload_same() {
  [[ -f "$KEXT_DST/Contents/MacOS/SkyCCEC" && -f "$KEXT_DST/Contents/Info.plist" ]] || return 1
  cmp -s "$KEXT_SRC/Contents/MacOS/SkyCCEC" "$KEXT_DST/Contents/MacOS/SkyCCEC" || return 1
  cmp -s "$KEXT_SRC/Contents/Info.plist" "$KEXT_DST/Contents/Info.plist" || return 1
  return 0
}

# 内核里跑着的实例是否已经是带 SkyCCTransport 的新版 kext（旧版只有
# PNP0C14/WMI，没有这个属性；磁盘已替换但还没重启时也会是 false）。
kext_kernel_current() {
  ioreg -r -c "$SERVICE_CLASS" -l 2>/dev/null | grep -q '"SkyCCTransport"'
}

SUDO=""
[[ "$(id -u)" -ne 0 ]] && SUDO="sudo"

# 升级兼容（≤3.2.4 → 3.2.5）——必须在**幂等提前退出之前**执行：
#   ① 清掉旧位置（用户支持库）里的开机加载器，否则两份并存容易跑错版本
#   ② 把用户支持库目录属主修回控制台用户——≤3.2.4 的安装器以 root 建了这个
#      目录，存量用户升级后也还是 root，helper 照样建不了锁。
# 这个函数会被单独调用（不仅 5/5），因为 app 内「立即安装」只跑本脚本。
fix_user_support_owner() {
  if [[ -e "$LOADER_OLD_USER" ]]; then
    $SUDO rm -f "$LOADER_OLD_USER" && echo "    已清旧位置加载器（用户支持库）"
  fi
  if [[ -d "$USER_SUPPORT" && -n "$CONSOLE_USER" ]]; then
    local owner
    owner="$(stat -f %Su "$USER_SUPPORT" 2>/dev/null)"
    if [[ "$owner" != "$CONSOLE_USER" ]]; then
      $SUDO chown -R "$CONSOLE_USER:staff" "$USER_SUPPORT" 2>/dev/null \
        && echo "    已修正用户支持库属主（$owner → $CONSOLE_USER）"
    fi
  fi
}

# 已加载且磁盘上这份与包内完全一致 → 剩下的只做属主修正（幂等）
CURRENT_ID=""
if [[ -d "$KEXT_DST" ]]; then
  CURRENT_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \
                  "$KEXT_DST/Contents/Info.plist" 2>/dev/null || true)"
fi
if kext_running && [[ "$CURRENT_ID" == "$KEXT_ID" ]] && kext_payload_same && kext_kernel_current; then
  fix_user_support_owner
  echo "✓ $SERVICE_CLASS 已在内核运行且与包内版本一致（$KEXT_ID），无需重装"
  exit 0
fi

# 旧版内容 / 标识不对 → 先卸下，避免同名 bundle 被两个驱动争用；
# 若旧实例卸不掉，新 kext 要等重启后才能替换内核里的版本。
OLD_STILL_RUNNING=false
if kext_running; then
  if [[ "$CURRENT_ID" == "$KEXT_ID" ]] && kext_payload_same; then
    echo "→ 0/5 内核里运行的是旧版 kext（磁盘已是包内版本但尚未生效），先尝试卸下"
  elif [[ "$CURRENT_ID" == "$KEXT_ID" ]]; then
    echo "→ 0/5 内核里运行的是旧版 kext（与包内二进制 / Info.plist 不一致），先卸下"
  else
    echo "→ 0/5 内核里跑着的版本与预期不符（磁盘上是 ${CURRENT_ID:-空}），先卸下"
  fi
  $SUDO kmutil unload -p "$KEXT_DST" >/dev/null 2>&1 || true
  sleep 1
  kext_running && OLD_STILL_RUNNING=true
fi

# SIP 提示（只提示，不阻断；本机此前检查为 disabled）
csrutil status 2>/dev/null | grep -q "Kext Signing: disabled" || \
  echo "⚠ SIP「Kext Signing」未关闭，kmutil load 大概率失败"

echo "→ 1/5 拷贝 kext 到 $KEXT_DST"
$SUDO rm -rf "$KEXT_DST"
$SUDO cp -R "$KEXT_SRC" "$KEXT_DST"
$SUDO chown -R root:wheel "$KEXT_DST"
$SUDO chmod -R go-w "$KEXT_DST"

echo "→ 2/5 重建内核集合"
# --update-all 是把 /Library/Extensions 的变化并进集合，本身不加载。
# 少了这一步，下一步的 kmutil load 会报 "kext is not in the kernel collection"。
$SUDO kmutil install --volume-root / --update-all -z 2>&1 | tail -3 | sed 's/^/    /'

echo "→ 3/5 立即尝试加载"
LOAD_OUT="$($SUDO kmutil load -z -p "$KEXT_DST" 2>&1)"
echo "$LOAD_OUT" | sed 's/^/    /'
NEED_REBOOT=false
echo "$LOAD_OUT" | grep -qi "reboot" && NEED_REBOOT=true

echo "→ 4/5 摘掉旧驱动与旧守护（TongfangFan / MacConsole 时代）"
for old in "${OLD_KEXTS[@]}"; do
  if [[ -d "$old" ]]; then
    echo "    卸载并删除 $old"
    $SUDO kmutil unload -p "$old" >/dev/null 2>&1 || true
    $SUDO rm -rf "$old"
  fi
done
for label in "${OLD_LABELS[@]}"; do
  if [[ -e "/Library/LaunchDaemons/$label.plist" ]] || \
     launchctl print "system/$label" >/dev/null 2>&1; then
    echo "    清理守护 $label"
    $SUDO launchctl bootout "system/$label" 2>/dev/null || true
    $SUDO launchctl disable "system/$label" 2>/dev/null || true
    $SUDO rm -f "/Library/LaunchDaemons/$label.plist"
  fi
done

echo "→ 5/5 安装开机自动加载（LaunchDaemon + 自有加载器）"
if [[ -x "$LOADER_SRC" ]]; then
  $SUDO mkdir -p "$LOADER_DIR"
  # 目录必须 root:wheel 755：加载器由 root 守护执行，用户不能有写权（防替换提权）
  $SUDO chown root:wheel "$LOADER_DIR" 2>/dev/null
  $SUDO chmod 755 "$LOADER_DIR" 2>/dev/null
  $SUDO cp "$LOADER_SRC" "$LOADER_DST" 2>/dev/null
  $SUDO chown root:wheel "$LOADER_DST" 2>/dev/null
  $SUDO chmod 755 "$LOADER_DST" 2>/dev/null
fi

# 升级兼容（≤3.2.4 → 3.2.5）：
#   → 见上方 fix_user_support_owner：清旧位置加载器 + 把用户支持库属主修回用户
fix_user_support_owner

if [[ -x "$LOADER_DST" ]]; then
  echo "    加载器 → $LOADER_DST"
  DAEMON_PROG="$LOADER_DST"
  DAEMON_ARGS=""
else
  # 兜底：加载器缺失/拷贝失败时退回 kmutil（功能正常，只是登录项里显示 kmutil）
  echo "    ⚠️ 加载器不可用（缺失或拷贝失败），退回 kmutil 方式"
  DAEMON_PROG="/usr/bin/kmutil"
  DAEMON_ARGS="<string>load</string><string>-p</string><string>$KEXT_DST</string>"
fi

# 先卸掉旧守护，避免 label 冲突导致新 ProgramArguments 不生效
$SUDO launchctl bootout "system/$DAEMON_LABEL" 2>/dev/null || true

$SUDO tee "$DAEMON_PLIST" >/dev/null <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$DAEMON_LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>$DAEMON_PROG</string>
		$DAEMON_ARGS
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>StandardOutPath</key>
	<string>/tmp/skycc-ec-kext.log</string>
	<key>StandardErrorPath</key>
	<string>/tmp/skycc-ec-kext.log</string>
</dict>
</plist>
PLIST
$SUDO chown root:wheel "$DAEMON_PLIST"
$SUDO chmod 644 "$DAEMON_PLIST"
$SUDO launchctl bootstrap system "$DAEMON_PLIST" 2>/dev/null || true

echo "→ 验证"
sleep 1
# 旧实例没卸掉时，kext_running 仍为真，但内核跑的还是旧版本，不能报「安装完成」。
if [[ "$OLD_STILL_RUNNING" == "true" ]]; then
  echo "✓ 新 kext 已写入 $KEXT_DST 并并入内核集合；当前内核仍运行旧实例，**重启后生效**"
  echo "   重启后验证：ioreg -r -c $SERVICE_CLASS | grep $SERVICE_CLASS"
  exit 0
fi
if kext_running; then
  echo "✓ $SERVICE_CLASS 已在内核运行，安装完成"
  exit 0
fi

if [[ "$NEED_REBOOT" == "true" ]]; then
  # macOS 26 的正常路径：二进制已进集合，重启后由守护加载
  echo "✓ kext 已装入系统扩展并写入内核集合，**重启后生效**"
  echo "   重启后验证：ioreg -r -c $SERVICE_CLASS | grep $SERVICE_CLASS"
  exit 0
fi

echo "✗ 加载后仍未发现 $SERVICE_CLASS。排查："
echo "    - sudo kmutil load -p $KEXT_DST"
echo "    - log show --last 2m --predicate 'process == \"kernel\"' | grep -i skycc"
echo "    - codesign --verify --strict $KEXT_DST"
exit 1
