#!/usr/bin/env python3
"""为本地 ad-hoc 签名的 Sky CC 写入「仅系统音频录制」TCC 授权。

SkyCC 内置音频增强通过 CoreAudio Process Tap 接管系统输出，需要
kTCCServiceAudioCapture（系统设置 → 隐私与安全性 → 屏幕与系统音频录制）。
本机 SIP 部分关闭，非 Apple 签名 App 无法弹出授权窗口（tccd: prompt policy is Deny），
因此由构建脚本按签名后的 CDHash 生成 designated requirement 并写入用户 TCC 数据库。
每次重新构建 CDHash 会变化，build-swift.sh 签名后会自动重新执行本脚本。
"""
import os
import sqlite3
import subprocess
import sys
import time

SERVICE = "kTCCServiceAudioCapture"


def main():
    if len(sys.argv) < 3:
        print("usage: grant_audio_capture_tcc.py <app_path> <bundle_id>", file=sys.stderr)
        return 2
    app_path, bundle_id = sys.argv[1], sys.argv[2]

    out = subprocess.check_output(["codesign", "-d", "-vvv", app_path],
                                  stderr=subprocess.STDOUT, text=True)
    cdhash = None
    for line in out.splitlines():
        if line.startswith("CDHash="):
            cdhash = line.split("=", 1)[1].strip()
            break
    if not cdhash:
        print("grant_audio_capture_tcc: 无法获取 CDHash", file=sys.stderr)
        return 1

    blob_path = "/tmp/skycc_audio_capture_tcc.csreq"
    p = subprocess.run(["csreq", "-r-", "-b", blob_path],
                       input=f'cdhash H"{cdhash}"', text=True, capture_output=True)
    if p.returncode != 0 or not os.path.exists(blob_path):
        print("grant_audio_capture_tcc: csreq 失败:", p.stderr, file=sys.stderr)
        return 1
    blob = open(blob_path, "rb").read()

    db = os.path.expanduser("~/Library/Application Support/com.apple.TCC/TCC.db")
    try:
        con = sqlite3.connect(db, timeout=3)
        now = int(time.time())
        con.execute(
            "INSERT OR REPLACE INTO access "
            "(service, client, client_type, auth_value, auth_reason, auth_version, "
            " csreq, policy_id, indirect_object_identifier_type, indirect_object_identifier, "
            " flags, last_modified, last_reminded) "
            "VALUES (?, ?, 0, 2, 2, 1, ?, NULL, 0, 'UNUSED', 0, ?, strftime('%s','now'))",
            (SERVICE, bundle_id, blob, now),
        )
        con.commit()
        con.close()
        print(f"grant_audio_capture_tcc: 已授权 {bundle_id} 系统音频录制 (cdhash {cdhash[:8]}…)")
    except Exception as e:
        print("grant_audio_capture_tcc: 写入 TCC 数据库失败（非致命）:", e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())