#!/bin/zsh
# ============================================================================
# installer-install.sh —— 「Sky CC 安装器」app 的 root 执行脚本
#
# 由安装器 app 经
#   osascript -e "do shell script \"bash <本脚本>\" with administrator privileges"
# 一次性提权执行。全程写 /tmp/skycc-install.log，并输出「STEP n/6 标题」
# 进度标记——安装器 app 轮询日志把这些标记翻译成界面进度。
#
# 步骤：
#   1/6 停止旧进程          （app / helper，新旧两代进程名）
#   2/6 清理旧版本残留      （旧 app / 旧 kext / 旧守护 / 旧登录项 / 旧工具）
#   3/6 安装主程序          （内嵌的 Sky CC.app → /Applications）
#   4/6 配置注入库          （/Library/GPUBundles + 连续互通库 + /usr/local/lib 软链）
#   5/6 安装内核扩展        （复用 app 内置的 install-kext.sh，含旧 kext 摘除）
#   6/6 收尾                （属主权限、安装摘要）
#
# 用户数据（设置 / 风扇曲线 / 灯效档）不动 —— 首启由 app 内 SkyCCMigrator 迁移。
# 退出码：0 成功；3 用户取消授权；其它 = 失败（日志里有原因）。
# ============================================================================
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"              # 安装器 app 的 Resources/
EMBEDDED_APP="$HERE/Sky CC.app"
DST_APP="/Applications/Sky CC.app"
LOG=/tmp/skycc-install.log

CONSOLE_USER="$(stat -f %Su /dev/console 2>/dev/null)"
CONSOLE_UID="$(stat -f %u /dev/console 2>/dev/null || echo 501)"
USER_HOME=""
if [[ -n "$CONSOLE_USER" && -d "/Users/$CONSOLE_USER" ]]; then
  USER_HOME="/Users/$CONSOLE_USER"
else
  USER_HOME="${HOME:-/var/root}"
fi

exec > >(tee -a "$LOG") 2>&1
echo "===== Sky CC 安装 $(date '+%Y-%m-%d %H:%M:%S') ====="

step() { echo "STEP $1/6 $2"; }

# 安装注入库：绝不对既有文件原地覆盖（cp -f 会保留 inode、刷新 mtime，但内核里
# 该 vnode 的 AMFI code-signing 缓存仍是旧 mtime，后续进程会在 dyld 加载阶段被
# SIGKILL）。这里先在同目录写临时文件、签名并校验，再原子 mv 换新 inode。
install_signed_dylib() {
  local src="$1" dst="$2" mode="${3:-644}"
  local dir="${dst:h}" tmp="${dst}.new.$$"
  [[ -f "$src" ]] || { echo "错误：找不到 $src" >&2; return 2; }
  /bin/mkdir -p "$dir" || return 2
  /bin/rm -f "$tmp"
  /usr/bin/ditto "$src" "$tmp" || { /bin/rm -f "$tmp"; return 2; }
  /usr/sbin/chown root:wheel "$tmp" || { /bin/rm -f "$tmp"; return 2; }
  /bin/chmod "$mode" "$tmp" || { /bin/rm -f "$tmp"; return 2; }
  /usr/bin/codesign --force --sign - "$tmp" \
    || { echo "错误：$dst 代码签名失败" >&2; /bin/rm -f "$tmp"; return 2; }
  /usr/bin/codesign --verify --strict "$tmp" \
    || { echo "错误：$dst 代码签名校验失败" >&2; /bin/rm -f "$tmp"; return 2; }
  /bin/mv -f "$tmp" "$dst" \
    || { echo "错误：无法替换 $dst" >&2; /bin/rm -f "$tmp"; return 2; }
  /usr/bin/codesign --verify --strict "$dst" \
    || { echo "错误：$dst 落地后签名校验失败" >&2; return 2; }
  return 0
}

# 按当前已安装 Sky CC.app 的 CDHash 重写「仅系统音频录制」TCC 授权。
# ad-hoc 签名每次构建/安装 CDHash 都会变化；不重写的话，旧授权对不上当前二进制，
# 音频增强开启后 tap 回调全 0 且原声被静音，表现为「打开没声音」。
grant_audio_capture_tcc() {
  local app="$1"
  local bundle="com.skycc.console"
  local db="$USER_HOME/Library/Application Support/com.apple.TCC/TCC.db"
  if [[ -z "${CONSOLE_USER:-}" || "$CONSOLE_USER" == "root" || ! -f "$db" ]]; then
    echo "    跳过音频录制授权：未找到控制台用户 TCC 数据库"
    return 0
  fi
  local cdhash=""
  cdhash="$(/usr/bin/codesign -d -vvv "$app" 2>&1 | /usr/bin/awk -F= '/^CDHash=/{print $2; exit}')"
  if [[ -z "$cdhash" ]]; then
    echo "    跳过音频录制授权：无法读取 Sky CC CDHash"
    return 0
  fi
  local csreq="/tmp/skycc_audio_capture_tcc.$$.csreq"
  if ! /usr/bin/printf 'cdhash H"%s"' "$cdhash" | /usr/bin/csreq -r- -b "$csreq"; then
    /bin/rm -f "$csreq"
    echo "    跳过音频录制授权：生成 csreq 失败"
    return 0
  fi
  local hex=""
  hex="$(/usr/bin/xxd -p -c 1000000 "$csreq")"
  /bin/rm -f "$csreq"
  if [[ -z "$hex" ]]; then
    echo "    跳过音频录制授权：csreq 为空"
    return 0
  fi
  local sql="PRAGMA busy_timeout=3000; INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, policy_id, indirect_object_identifier_type, indirect_object_identifier, flags, last_modified, last_reminded) VALUES ('kTCCServiceAudioCapture','$bundle',0,2,2,1,X'$hex',NULL,0,'UNUSED',0,strftime('%s','now'),strftime('%s','now'));"
  if /usr/bin/sqlite3 "$db" "$sql"; then
    /usr/sbin/chown "${CONSOLE_USER}:staff" "$db" 2>/dev/null || true
    /bin/chmod 644 "$db" 2>/dev/null || true
    echo "    已重新授权「仅系统音频录制」（CDHash ${cdhash[1,8]}…）"
  else
    echo "    ! 写入音频录制授权失败（不影响安装，可稍后重新授权）"
  fi
}

# ---------------------------------------------------------------- 1 停旧进程
step 1 "停止旧版进程"
/usr/bin/pkill -f "Sky CC.app/Contents/MacOS/Sky CC" 2>/dev/null || true
/usr/bin/pkill -f "Sky CC.app/Contents/MacOS/SkyCCHelper" 2>/dev/null || true
/usr/bin/pkill -f "Sky CC.app/Contents/MacOS/MacConsoleHelper" 2>/dev/null || true
/usr/bin/pkill -f "Mac控制台.app/Contents/MacOS/Mac控制台" 2>/dev/null || true
/usr/bin/pkill -f "MacConsoleHelper" 2>/dev/null || true
launchctl bootout "gui/$CONSOLE_UID/com.skycc.helper" >/dev/null 2>&1 || true
launchctl bootout "gui/$CONSOLE_UID/com.macconsole.helper" >/dev/null 2>&1 || true
echo "    完成"

# ------------------------------------------------------------ 2 清旧残留
step 2 "清理旧版本残留"
# 旧 app（更名前两个代次）
for OLDAPP in \
  "/Applications/Mac控制台.app" "$USER_HOME/Applications/Mac控制台.app" \
  "/Applications/Mac控制台开机启动.app" "$USER_HOME/Applications/Mac控制台开机启动.app"; do
  [[ -d "$OLDAPP" ]] && /bin/rm -rf "$OLDAPP" && echo "    已删除旧 app：$OLDAPP"
done
# 旧内核扩展（TongfangFan / SkyCCMSR；现役 SkyCCEC.kext 由第 5 步的
# install-kext.sh 覆盖更新，这里不动）
for K in /Library/Extensions/TongfangFan.kext /Library/Extensions/SkyCCMSR.kext; do
  if [[ -d "$K" ]]; then
    /usr/bin/kmutil unload -p "$K" >/dev/null 2>&1 || true
    /bin/rm -rf "$K" && echo "    已删除旧内核扩展：$K"
  fi
done
# 旧守护与旧登录项（launchd 域 + plist，新旧两代命名）
launchctl bootout "system/com.skycc.ec" >/dev/null 2>&1 || true
for L in com.skycc.TongfangFan com.macconsole.TongfangFan; do
  launchctl bootout "system/$L" >/dev/null 2>&1 || true
  launchctl disable "system/$L" >/dev/null 2>&1 || true
  [[ -f "/Library/LaunchDaemons/$L.plist" ]] \
    && /bin/rm -f "/Library/LaunchDaemons/$L.plist" && echo "    已删除旧守护：$L.plist"
done
for L in com.skycc.autostart com.skycc.rgbrestore \
         com.macconsole.helper com.macconsole.autostart com.macconsole.rgbrestore; do
  launchctl bootout "gui/$CONSOLE_UID/$L" >/dev/null 2>&1 || true
  for F in "$USER_HOME/Library/LaunchAgents/$L.plist" \
           "$USER_HOME/Library/LaunchAgents/$L.plist.disabled"; do
    [[ -e "$F" ]] && /bin/rm -f "$F" && echo "    已删除旧登录项：${F:t}"
  done
done
# 旧开机加载器与历史工具
for LOADER in \
  "$USER_HOME/Library/Application Support/SkyCC/bin/Mac控制台散热扩展" \
  "$USER_HOME/Library/Application Support/MacConsole/bin/Mac控制台散热扩展" \
  "/Library/PrivilegedHelperTools/Mac控制台散热扩展"; do
  [[ -e "$LOADER" ]] && /bin/rm -f "$LOADER" && echo "    已删除旧开机加载器"
done
for T in /usr/local/bin/auxbright /usr/local/bin/pwmwake /usr/local/bin/fanctl \
         /usr/local/bin/rgbkb.py; do
  [[ -e "$T" ]] && /bin/rm -f "$T" && echo "    已删除旧工具：$T"
done
echo "    完成"

# ------------------------------------------------------------ 3 装主程序
step 3 "安装主程序到 /Applications"
[[ -d "$EMBEDDED_APP" ]] || { echo "错误：安装器里找不到内嵌的 Sky CC.app" >&2; exit 2; }
# 旧 app 整个摘掉再 ditto（保留签名与元数据），避免新旧文件混装
/bin/rm -rf "$DST_APP"
/usr/bin/ditto "$EMBEDDED_APP" "$DST_APP" || { echo "错误：复制主程序失败" >&2; exit 2; }
# 控制台用户要能读能跑：属主给用户，权限 a+rX（umask 077 的锅在这里兜底）
/usr/sbin/chown -R "${CONSOLE_USER}:staff" "$DST_APP" 2>/dev/null \
  || /usr/sbin/chown -R "$CONSOLE_USER" "$DST_APP" 2>/dev/null || true
/bin/chmod -R a+rX,go-w "$DST_APP"
echo "    已安装：$DST_APP"
grant_audio_capture_tcc "$DST_APP"

# -------------------------------------------------------- 4 GPU 路由库
step 4 "配置 GPU 路由库"
DYLD="$DST_APP/Contents/Resources/gpu-router.dylib"
LIBDIR=/Library/GPUBundles
[[ -f "$DYLD" ]] || { echo "错误：主程序里没有 gpu-router.dylib" >&2; exit 2; }
/bin/mkdir -p "$LIBDIR"
/usr/sbin/chown root:wheel "$LIBDIR"
/bin/chmod 755 "$LIBDIR"
install_signed_dylib "$DYLD" "$LIBDIR/gpu-router.dylib" 644 \
  || { echo "错误：gpu-router.dylib 安装或签名校验失败" >&2; exit 2; }
/bin/mkdir -p /usr/local/lib
/bin/ln -sfn "$LIBDIR/gpu-router.dylib" /usr/local/lib/gpu-router.dylib
/usr/sbin/chown -h root:wheel /usr/local/lib/gpu-router.dylib 2>/dev/null || true
echo "    已安装 $LIBDIR/gpu-router.dylib（沙箱 app 可读）"

# 连续互通注入库（与显卡路由解耦，但同样走临时文件 + 签名 + 原子替换，
# 避免未来原地覆盖导致 AMFI 拒绝映射）
CC_SRC="$DST_APP/Contents/Resources/skycc-continuity.dylib"
CCDIR="/Library/Application Support/SkyCC/Continuity"
CCDYLD="$CCDIR/skycc-continuity.dylib"
[[ -f "$CC_SRC" ]] || { echo "错误：主程序里没有 skycc-continuity.dylib" >&2; exit 2; }
/bin/mkdir -p "$CCDIR"
/usr/sbin/chown root:wheel "$CCDIR"
/bin/chmod 755 "$CCDIR"
/bin/rm -f "$LIBDIR/skycc-continuity.dylib" 2>/dev/null || true
install_signed_dylib "$CC_SRC" "$CCDYLD" 644 \
  || { echo "错误：skycc-continuity.dylib 安装或签名校验失败" >&2; exit 2; }
echo "    已安装 $CCDYLD"

# -------------------------------------------------------- 5 内核扩展
step 5 "安装内核扩展（SkyCCEC.kext）"
KEXT_SCRIPT="$HERE/Sky CC.app/Contents/Resources/native/scripts/install-kext.sh"
[[ -f "$KEXT_SCRIPT" ]] || { echo "错误：找不到 install-kext.sh" >&2; exit 2; }
/bin/zsh "$KEXT_SCRIPT"
KEXT_RC=$?
# install-kext.sh 约定：0 = 成功或「重启后生效」（日志里有「重启后生效」字样）
if [[ $KEXT_RC -ne 0 ]]; then
  echo "错误：内核扩展安装失败（退出码 $KEXT_RC），详见 /tmp/skycc-kext-install.log" >&2
  exit 2
fi
echo "    内核扩展就绪（macOS 26 需重启一次加载）"

# ---------------------------------------------------------------- 6 收尾
step 6 "收尾"
# 2026-11-22（安装器大 bug 兜底）：≤3.2.4 的 install-kext.sh 以 root 建了
# ~/Library/Application Support/SkyCC（root:staff），导致用户身份的 helper
# 无法在其中创建 helper.lock，helper 每 2 秒重启、全量功能离线。
# install-kext.sh 里已经会纠正，这里再兜一层（install-kext 可能提前 exit 0
# 走幂等分支而不碰目录）。目录不存在就不建——交给 helper 首次运行时自建。
USER_SUPPORT="$USER_HOME/Library/Application Support/SkyCC"
if [[ -d "$USER_SUPPORT" && -n "$CONSOLE_USER" ]]; then
  OWNER_NOW="$(/usr/bin/stat -f %Su "$USER_SUPPORT" 2>/dev/null)"
  if [[ "$OWNER_NOW" != "$CONSOLE_USER" ]]; then
    /usr/sbin/chown -R "${CONSOLE_USER}:staff" "$USER_SUPPORT" 2>/dev/null && \
      echo "    已修正用户数据目录属主（$OWNER_NOW → $CONSOLE_USER）"
  fi
  # 目录里可能残留旧位置的开机加载器（现在改放 /Library/Application Support）
  OLD_LOADER="$USER_SUPPORT/bin/Sky CC散热扩展"
  [[ -e "$OLD_LOADER" ]] && /bin/rm -f "$OLD_LOADER" && echo "    已清旧位置开机加载器"
fi
{
  echo "== 安装摘要 $(/bin/date '+%Y-%m-%d %H:%M:%S') =="
  /bin/ls -d "$DST_APP" "$LIBDIR/gpu-router.dylib" \
    "/Library/Application Support/SkyCC/Continuity/skycc-continuity.dylib" \
    /Library/Extensions/SkyCCEC.kext 2>&1
} >> "$LOG"
echo "ALL DONE"
exit 0
