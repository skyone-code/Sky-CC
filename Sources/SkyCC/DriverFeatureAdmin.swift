//
//  DriverFeatureAdmin.swift
//  Sky CC —— NVIDIA 驱动功能开关的管理员写入
//
//  只编译进 app（不进 helper）：helper 以 skyone 运行，写不了 debug.* sysctl，
//  也改不了 OpenCore config.plist 与 /usr/local/etc/nvencvt.conf。
//  这里沿用 SkyCC 现有惯例：生成临时脚本 → DriverInstaller.runWithAdminPrivileges
//  （osascript with administrator privileges）→ 从脚本输出里取标记。
//

import Foundation

enum DriverFeatureAdmin {

    struct RunResult {
        let ok: Bool
        let timedOut: Bool
        let output: String

        /// 脚本里 `STOP: 原因` 的文本；没有就退回最后一行有意义的输出
        var failureReason: String {
            if timedOut { return "操作超时（脚本没有在限定时间内结束）" }
            let lines = output.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
            if let stop = lines.first(where: { $0.contains("STOP:") }) {
                if let r = stop.range(of: "STOP:") {
                    let s = String(stop[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !s.isEmpty { return s }
                }
            }
            if let last = lines.last(where: { !$0.isEmpty }) { return last }
            return "授权未完成或脚本执行失败"
        }
    }

    // MARK: - 基础执行

    private static func shQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runAdmin(_ script: String, deadline: TimeInterval) -> RunResult {
        let fm = FileManager.default
        let base = "SkyCC-driver-\(UUID().uuidString)"
        let logURL = fm.temporaryDirectory.appendingPathComponent("\(base).log")
        let scriptURL = fm.temporaryDirectory.appendingPathComponent("\(base).sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            return RunResult(ok: false, timedOut: false, output: "STOP: 无法写入临时脚本：\(error.localizedDescription)")
        }
        defer {
            try? fm.removeItem(at: scriptURL)
            try? fm.removeItem(at: logURL)
        }
        let r = DriverInstaller.runWithAdminPrivileges(executable: scriptURL.path,
                                                       logURL: logURL,
                                                       deadline: deadline) { _, _ in }
        return RunResult(ok: r.ok, timedOut: r.timedOut, output: r.output)
    }

    private static func marker(_ output: String, _ key: String) -> String? {
        let prefix = key + "="
        return output.split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    // MARK: - 实时 sysctl（立即生效，重启回到启动配置值）

    static func setLiveSysctl(key: String, value: Int) -> RunResult {
        // key 仅允许字母数字下划线点（调用方传的是固定 debug.* 名称）
        let safeKey = key.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
        let script = """
        #!/bin/bash
        set -u
        if ! /usr/sbin/sysctl -w \(shQuote("\(safeKey)=\(value)")) >/dev/null 2>&1; then
            echo "STOP: 无法写入 \(safeKey)=\(value)（驱动未加载或 sysctl 不存在）" >&2
            exit 2
        fi
        echo "OK=1"
        echo "SYSCTL=\(safeKey)=\(value)"
        """
        return runAdmin(script, deadline: 60)
    }

    // MARK: - HEVC 4:4:4（/usr/local/etc/nvencvt.conf）

    static func setHEVC444(on: Bool) -> RunResult {
        let off = on ? "0" : "1"
        let script = """
        #!/bin/bash
        set -u
        CONF=/usr/local/etc/nvencvt.conf
        NVRM=/Library/GPUBundles/nvmtl/nvrm610.conf
        TMP=$(/usr/bin/mktemp /tmp/skycc-nvencvt.XXXXXX) || { echo "STOP: mktemp 失败" >&2; exit 2; }
        if [ -f "$CONF" ]; then
            /usr/bin/grep -v '^NVENCVT_HEVC_444=' "$CONF" > "$TMP" 2>/dev/null || true
        fi
        if [ "\(off)" = "1" ]; then
            printf 'NVENCVT_HEVC_444=0\n' >> "$TMP"
        fi
        if [ -s "$TMP" ]; then
            if ! /usr/bin/install -o root -g wheel -m 644 "$TMP" "$CONF"; then
                /bin/rm -f "$TMP"
                echo "STOP: 无法写入 $CONF（检查 /usr/local/etc 权限）" >&2
                exit 2
            fi
        else
            [ -f "$CONF" ] && /bin/rm -f "$CONF"
        fi
        /bin/rm -f "$TMP"
        if [ "\(off)" = "0" ]; then
            # 默认开启：清掉 nvrm610.conf 里可能存在的全局关闭覆盖
            if [ -f "$NVRM" ] && /usr/bin/grep -q '^NVMTL_NVENC_HEVC_444=' "$NVRM"; then
                cp "$NVRM" "$NVRM.skycc.bak" 2>/dev/null || true
                TMP2=$(/usr/bin/mktemp /tmp/skycc-hevc-rm.XXXXXX) || { echo "STOP: mktemp 失败" >&2; exit 2; }
                /usr/bin/grep -v '^NVMTL_NVENC_HEVC_444=' "$NVRM" > "$TMP2" 2>/dev/null || true
                if ! /usr/bin/install -o root -g wheel -m 644 "$TMP2" "$NVRM"; then
                    /bin/rm -f "$TMP2"
                    echo "STOP: 无法清理 $NVRM" >&2
                    exit 2
                fi
                /bin/rm -f "$TMP2"
            fi
        fi
        if [ "\(off)" = "1" ] && ! /usr/bin/grep -qx 'NVENCVT_HEVC_444=0' "$CONF"; then
            echo "STOP: 写入后校验失败" >&2
            exit 2
        fi
        echo "HEVC444=\(off == "1" ? "off" : "default")"
        """
        return runAdmin(script, deadline: 60)
    }

    // MARK: - 3D 配置档（/Library/GPUBundles/nvmtl/nvrm610.conf 的「我的设置」区）

    static func setProfilesEnabled(on: Bool) -> RunResult {
        let line = "NVMTL_APP_PROFILE=\(on ? "1" : "0")"
        return runProfileConfBatch(removeTargets: ["NVMTL_APP_PROFILE"], addLines: [line])
    }

    static func setGlobal3D(key: String, value: String) -> RunResult {
        if let reason = NativeDriverFeatures.validateGlobal3D(key: key, value: value) {
            return RunResult(ok: false, timedOut: false, output: "STOP: \(reason)")
        }
        if value == "app" {
            return runProfileConfBatch(removeTargets: [key], addLines: [])
        }
        return runProfileConfBatch(removeTargets: [], addLines: ["\(key)=\(value)"])
    }

    static func setUserProfile(kind: String, selector: String, knob: String, value: String) -> RunResult {
        saveUserProfile(kind: kind, selector: selector,
                        setValues: [(knob: knob, value: value)], removeKnobs: [])
    }

    static func removeUserProfile(kind: String, selector: String, knob: String) -> RunResult {
        saveUserProfile(kind: kind, selector: selector, setValues: [], removeKnobs: [knob])
    }

    /// 一次授权写入某个应用的全部按应用配置：setValues 覆盖/新增，removeKnobs 清掉已知覆盖项；
    /// 不在两者中的其它开关保持原样。
    static func saveUserProfile(kind: String,
                                selector rawSelector: String,
                                setValues: [(knob: String, value: String)],
                                removeKnobs: [String]) -> RunResult {
        let selector = rawSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        var addLines: [String] = []
        var removeTargets: [String] = []
        for item in setValues {
            let knob = item.knob.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if let reason = NativeDriverFeatures.validateUserProfile(kind: kind, selector: selector, knob: knob, value: value) {
                return RunResult(ok: false, timedOut: false, output: "STOP: \(reason)")
            }
            guard let key = NativeDriverFeatures.profileLineKey(kind: kind, selector: selector, knob: knob) else {
                return RunResult(ok: false, timedOut: false, output: "STOP: 配置项校验失败")
            }
            addLines.append("\(key)=\(value)")
        }
        for rawKnob in removeKnobs {
            let knob = rawKnob.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let key = NativeDriverFeatures.profileLineKey(kind: kind, selector: selector, knob: knob) else {
                return RunResult(ok: false, timedOut: false, output: "STOP: 配置项校验失败")
            }
            removeTargets.append(key)
        }
        return runProfileConfBatch(removeTargets: removeTargets, addLines: addLines)
    }

    private static func runProfileConfBatch(removeTargets: [String], addLines: [String]) -> RunResult {
        let start = NativeDriverFeatures.profileBlockStart
        let end = NativeDriverFeatures.profileBlockEnd
        let targets = removeTargets.filter { !$0.contains("|") && !$0.contains("\n") }.joined(separator: "|")
        let additions = addLines.filter { !$0.contains("|") && !$0.contains("\n") }.joined(separator: "|")
        let script = #"""
        #!/bin/bash
        set -u
        CONF=/Library/GPUBundles/nvmtl/nvrm610.conf
        START=\#(shQuote(start))
        END=\#(shQuote(end))
        TARGETS=\#(shQuote(targets))
        ADDLINES=\#(shQuote(additions))

        stop() { echo "STOP: $*" >&2; exit 2; }
        [ -f "$CONF" ] || stop "找不到 $CONF（NVMTL 配置不存在）"
        [ -r "$CONF" ] || stop "无法读取 $CONF"
        TMP=$(/usr/bin/mktemp /tmp/skycc-nvrm610.XXXXXX) || stop "mktemp 失败"
        trap '/bin/rm -f "$TMP"' EXIT

        cp "$CONF" "$CONF.skycc.bak" 2>/dev/null || stop "备份 nvrm610.conf 失败"
        /usr/bin/awk -v s="$START" -v e="$END" -v targets="$TARGETS" -v addlines="$ADDLINES" '
          function trim(x) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", x); return x }
          function splitPipe(s, arr,    rest, idx, c) {
            c = 0
            rest = s
            while (rest != "") {
              idx = index(rest, "|")
              if (idx == 0) { arr[++c] = rest; break }
              arr[++c] = substr(rest, 1, idx - 1)
              rest = substr(rest, idx + 1)
            }
            return c
          }
          BEGIN {
            mine = 0; m = 0; n = 0; nt = 0; na = 0
            if (targets != "") nt = splitPipe(targets, tarr)
            for (i = 1; i <= nt; i++) skipKey[tarr[i]] = 1
            if (addlines != "") na = splitPipe(addlines, aarr)
            for (i = 1; i <= na; i++) {
              k = aarr[i]
              sub(/=.*/, "", k)
              skipKey[trim(k)] = 1
            }
          }
          {
            t = trim($0)
            if (t == s) { mine = 1; next }
            if (t == e) { mine = 0; next }
            if (mine) { mineLines[++n] = $0; next }
            outside[++m] = $0
          }
          END {
            for (i = 1; i <= m; i++) print outside[i]
            print s
            for (i = 1; i <= n; i++) {
              l = mineLines[i]
              k = l
              sub(/=.*/, "", k)
              k = trim(k)
              if (k in skipKey) continue
              print l
            }
            for (i = 1; i <= na; i++) if (aarr[i] != "") print aarr[i]
            print e
          }
        ' "$CONF" > "$TMP" || { /bin/rm -f "$TMP"; stop "生成新配置失败"; }

        if ! /usr/bin/install -o root -g wheel -m 644 "$TMP" "$CONF"; then
            stop "无法写入 $CONF"
        fi
        if [ -n "$ADDLINES" ]; then
            OLDIFS=$IFS
            IFS='|'
            set -f
            for line in $ADDLINES; do
                [ -z "$line" ] && continue
                /usr/bin/grep -qxF "$line" "$CONF" || { IFS=$OLDIFS; set +f; stop "写入后校验失败"; }
            done
            IFS=$OLDIFS
            set +f
        fi
        echo "OK=1"
        """#
        return runAdmin(script, deadline: 60)
    }

    // MARK: - OpenCore boot-args（重启后生效）

    /// setkv：把 KEY 设成 KEY=VALUE（VALUE 为 nil 时删除 KEY 与 KEY=*）
    static func setBootKV(key: String, value: String?) -> RunResult {
        let safeKey = key.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let safeVal = (value ?? "").filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }
        let on = (value != nil) ? "1" : "0"
        let script = bootScript(key: safeKey, mode: "setkv", value: safeVal, on: on)
        return runAdmin(script, deadline: 180)
    }

    /// setflag：精确 token 开关（如 -nmintelfboff）
    static func setBootFlag(token: String, on: Bool) -> RunResult {
        let safeToken = token.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let script = bootScript(key: safeToken, mode: "setflag", value: "", on: on ? "1" : "0")
        return runAdmin(script, deadline: 180)
    }

    /// AWDL 开机默认关闭：写入 itlawdl=0；恢复开启时同时清掉 itlawdl=0 与兼容别名 -itlawdloff
    static func setAwdlBootOff(_ off: Bool) -> RunResult {
        let script = bootScript(key: "itlawdl", mode: "setawdl", value: "0", on: off ? "1" : "0")
        return runAdmin(script, deadline: 180)
    }

    /// 系统层 awdl0 接口同步（立即生效的可见状态；真正的调度门控仍由驱动硬开关负责）
    static func setAwdl0Interface(down: Bool) -> RunResult {
        let script = #"""
        #!/bin/bash
        set -u
        IF=/sbin/ifconfig
        if ! "$IF" awdl0 >/dev/null 2>&1; then
            echo "IFACE=absent"
            echo "OK=1"
            exit 0
        fi
        if ! "$IF" awdl0 \#(down ? "down" : "up") >/dev/null 2>&1; then
            echo "STOP: 无法切换 awdl0 接口状态（驱动未加载或接口不可用）" >&2
            exit 2
        fi
        echo "IFACE=\#(down ? "down" : "up")"
        echo "OK=1"
        """#
        return runAdmin(script, deadline: 60)
    }

    /// 读取管理员脚本输出的 BOOT_ARGS=...（成功时用于立即更新界面，不必等 EFI 重新挂载）
    static func bootArgs(from output: String) -> String? {
        marker(output, "BOOT_ARGS")
    }

    private static func bootScript(key: String, mode: String, value: String, on: String) -> String {
        let keyQ = shQuote(key)
        let valQ = shQuote(value)
        let modeQ = shQuote(mode)
        let onQ = shQuote(on)
        return #"""
        #!/bin/bash
        # 挂载 OpenCore 所在 EFI 分区并修改 boot-args（1401 方案，沿用 SystemTweakCard.mountEFIsh）
        set -u
        PB=/usr/libexec/PlistBuddy
        OCGUID="4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102"

        stop() { echo "STOP: $*" >&2; exit 2; }
        mnt() { diskutil info "$1" 2>/dev/null | awk -F': *' '/Mount Point/{print $2}'; }
        is_ntfs() { diskutil info "$1" 2>/dev/null | grep -qiE '(Type \(Bundle\)|File System Personality):.*ntfs'; }

        boot_ocrel() {
          local bp p
          bp=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2-)
          case "$bp" in *\)*) ;; *) return 0;; esac
          p=${bp##*\)}; p=${p%%\%*}; p=$(printf '%s' "$p" | tr '\\' '/')
          while [ "${p#/}" != "$p" ]; do p=${p#/}; done
          case "$p" in */*) p=${p%/*};; *) return 0;; esac
          case "/$p/" in /EFI/*/) ;; *) return 0;; esac
          case "/$p/" in */../*|*/./*|*//*) return 0;; esac
          printf '%s\n' "$p"
        }

        booted_part() {
          local bp u d
          bp=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2-)
          u=$(printf '%s' "$bp" | grep -oiE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1)
          [ -n "$u" ] || return 1
          for d in $(diskutil list | grep -oE 'disk[0-9]+s[0-9]+$' | sort -u); do
            diskutil info "$d" 2>/dev/null | grep -qi "Partition UUID: *$u" && { echo "$d"; return 0; }
          done
          return 1
        }

        boot_esp() {
          local c p w
          c=$(diskutil info / | awk -F': *' '/Part of Whole/{print $2}')
          p=$(diskutil info "$c" 2>/dev/null | awk -F': *' '/APFS Physical Store/{print $2}'); [ -n "$p" ] || p=$c
          w=$(diskutil info "$p" | awk -F': *' '/Part of Whole/{print $2}')
          diskutil list "$w" | awk '/ EFI /{print $NF}' | grep -E '^disk[0-9]+s[0-9]+$' | head -1
        }

        ocrel_in() {
          local d m cm k
          m=$(/usr/sbin/sysctl -n hw.model 2>/dev/null); local bo
          bo=$(boot_ocrel)
          for d in ${bo:+"$bo"} EFI/OC EFI/BOOT; do
            [ -f "$1/$d/config.plist" ] || continue
            [ "$d" = EFI/BOOT ] && [ ! -d "$1/$d/Kexts" ] && continue
            cm=""
            for k in PlatformInfo.Generic.SystemProductName PlatformInfo.SMBIOS.SystemProductName \
                     PlatformInfo.DataHub.SystemProductName; do
              cm=$("$PB" -c "Print :$k" "$1/$d/config.plist" 2>/dev/null); [ -n "$cm" ] && break
            done
            [ -n "$m" ] && [ -n "$cm" ] && [ "$cm" != "$m" ] && continue
            echo "$d"; return 0
          done
          return 1
        }

        D=""
        if D=$(booted_part); then :; else
            D=$(boot_esp) || stop "无法确定当前启动盘的 EFI 分区"
        fi
        is_ntfs "$D" && stop "$D 是 Windows(NTFS) 分区，OpenCore 不会从它启动"

        MP=$(mnt "$D")
        if [ -z "$MP" ]; then
            diskutil mount "$D" >/dev/null 2>&1 || stop "挂载 $D 失败"
            MP=$(mnt "$D")
        fi
        [ -n "$MP" ] || stop "挂载后拿不到挂载点"
        if mount | grep -F " on $MP (" | grep -q read-only; then
            stop "macOS 把 $MP 挂载成了只读，无法修改 OpenCore 配置"
        fi
        OCREL=$(ocrel_in "$MP" || true)
        [ -n "$OCREL" ] || stop "$D 上没有找到本机的 OpenCore config.plist"
        CONFIG="$MP/$OCREL/config.plist"
        [ -f "$CONFIG" ] || stop "找不到 $CONFIG"

        KEYPATH="NVRAM.Add.7C436110-AB2A-4BBB-A880-FE41995C9F82.boot-args"
        BOOT=$(/usr/bin/plutil -extract "$KEYPATH" raw -o - "$CONFIG" 2>/dev/null || true)
        if [ -z "$BOOT" ]; then
            BOOT=$(/usr/sbin/nvram boot-args 2>/dev/null | cut -f2- || true)
        fi

        KEY=\#(keyQ)
        MODE=\#(modeQ)
        VALUE=\#(valQ)
        ON=\#(onQ)

        TOKS=()
        read -r -a TOKS <<< "$BOOT"
        OUT=()
        for tok in "${TOKS[@]}"; do
            if [ "$MODE" = "setflag" ]; then
                [ "$tok" = "$KEY" ] && continue
            elif [ "$MODE" = "setawdl" ]; then
                case "$tok" in
                    itlawdl|itlawdl=*|-itlawdloff) continue;;
                esac
            else
                case "$tok" in
                    "$KEY"|"$KEY"=*) continue;;
                esac
            fi
            OUT+=("$tok")
        done
        if [ "$ON" = "1" ]; then
            if [ "$MODE" = "setflag" ]; then OUT+=("$KEY")
            elif [ "$MODE" = "setawdl" ]; then OUT+=("itlawdl=0")
            else OUT+=("$KEY=$VALUE"); fi
        fi
        NEW="${OUT[*]}"

        OWNER=$(/usr/bin/stat -f '%u:%g' "$CONFIG" 2>/dev/null || true)
        MODE_BITS=$(/usr/bin/stat -f '%Lp' "$CONFIG" 2>/dev/null || true)
        cp "$CONFIG" "$CONFIG.skycc.bak" 2>/dev/null || stop "备份 config.plist 失败"

        if /usr/bin/plutil -extract "$KEYPATH" raw -o /dev/null "$CONFIG" >/dev/null 2>&1; then
            /usr/bin/plutil -replace "$KEYPATH" -string "$NEW" "$CONFIG" >/dev/null 2>&1 \
                || { cp "$CONFIG.skycc.bak" "$CONFIG"; stop "写入 boot-args 失败"; }
        else
            /usr/bin/plutil -insert "$KEYPATH" -string "$NEW" "$CONFIG" >/dev/null 2>&1 \
                || { cp "$CONFIG.skycc.bak" "$CONFIG"; stop "写入 boot-args 失败（NVRAM.Add 结构不完整）"; }
        fi
        /usr/bin/plutil -lint "$CONFIG" >/dev/null 2>&1 \
            || { cp "$CONFIG.skycc.bak" "$CONFIG"; stop "config.plist 校验失败，已恢复备份"; }
        [ -n "$OWNER" ] && chown "$OWNER" "$CONFIG" 2>/dev/null || true
        [ -n "$MODE_BITS" ] && chmod "$MODE_BITS" "$CONFIG" 2>/dev/null || true

        # AWDL：同一管理员脚本顺手同步 awdl0 接口，避免一次拨动弹两次授权。
        if [ "$MODE" = "setawdl" ]; then
            if /sbin/ifconfig awdl0 >/dev/null 2>&1; then
                if [ "$ON" = "1" ]; then
                    /sbin/ifconfig awdl0 down >/dev/null 2>&1 || true
                else
                    /sbin/ifconfig awdl0 up >/dev/null 2>&1 || true
                fi
            fi
        fi

        echo "MOUNT_POINT=$MP"
        echo "OC_DIR=$OCREL"
        echo "CONFIG=$CONFIG"
        echo "BOOT_ARGS=$NEW"
        """#
    }
}