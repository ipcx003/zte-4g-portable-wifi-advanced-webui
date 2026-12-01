#!/bin/sh
# 一键把DNS黑白名单相关文件推送到随身WiFi（Linux/macOS）。在仓库根目录执行：sh deploy_dnsfilter.sh
# 前置：设备USB连电脑并已开adb。
cd "$(dirname "$0")" || exit 1
command -v adb >/dev/null 2>&1 || { echo "[X] 没找到 adb，请先安装"; exit 1; }

echo "== 等待设备 =="; adb wait-for-device; adb devices
echo "== 挂载为可写 =="; adb shell "mount -o remount,rw /"
echo "== 推送文件 =="
adb shell "mkdir -p /opt/myconf"
adb push opt/myconf/dnsfilter.sh /opt/myconf/dnsfilter.sh || { adb shell "mount -o remount,ro /"; echo "[X]推送失败"; exit 1; }
adb shell "chmod 755 /opt/myconf/dnsfilter.sh"
adb shell "mkdir -p /etc_ro/web/tmpl"
adb push etc_ro/web/tmpl/dnsfilter.html /etc_ro/web/tmpl/dnsfilter.html || { adb shell "mount -o remount,ro /"; echo "[X]推送失败"; exit 1; }
adb push etc_ro/web/index.html /etc_ro/web/index.html || { adb shell "mount -o remount,ro /"; echo "[X]推送失败"; exit 1; }
adb push etc_ro/web/js/customfuncs.js /etc_ro/web/js/customfuncs.js || { adb shell "mount -o remount,ro /"; echo "[X]推送失败"; exit 1; }
echo "== 恢复只读 =="; adb shell "mount -o remount,ro /"
echo "== 启用并查看状态 =="; adb shell "/opt/myconf/dnsfilter.sh enable; /opt/myconf/dnsfilter.sh status"
echo "完成。浏览器打开 http://192.168.0.1 ，后台底部点“DNS过滤”。"
echo "开机自启：在设备 /opt/myconf/mods.sh 末尾加： /opt/myconf/dnsfilter.sh start"
