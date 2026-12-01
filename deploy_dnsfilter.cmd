@echo off
chcp 65001 >nul
REM 一键把DNS黑白名单相关文件推送到随身WiFi。把本脚本放在仓库根目录(和opt、etc_ro同级)双击运行。
REM 前置：手机/设备USB连电脑，已开adb(浏览器访问 http://192.168.0.1/goform/goform_set_cmd_process?goformId=SET_DEVICE_MODE^&debug_enable=1 )
cd /d "%~dp0"

where adb >nul 2>nul
if errorlevel 1 (
  echo [X] 没找到 adb，请先安装 adb 并加入PATH，或把本脚本和adb放一起。
  pause & exit /b 1
)

echo == 等待设备 ==
adb wait-for-device
adb devices

echo == 挂载为可写 ==
adb shell "mount -o remount,rw /"

echo == 推送文件 ==
adb shell "mkdir -p /opt/myconf"
adb push opt/myconf/dnsfilter.sh /opt/myconf/dnsfilter.sh || goto err
adb shell "chmod 755 /opt/myconf/dnsfilter.sh"
adb shell "mkdir -p /etc_ro/web/tmpl"
adb push etc_ro/web/tmpl/dnsfilter.html /etc_ro/web/tmpl/dnsfilter.html || goto err
adb push etc_ro/web/index.html /etc_ro/web/index.html || goto err
adb push etc_ro/web/js/customfuncs.js /etc_ro/web/js/customfuncs.js || goto err

echo == 恢复只读 ==
adb shell "mount -o remount,ro /"

echo == 启用并查看状态 ==
adb shell "/opt/myconf/dnsfilter.sh enable; /opt/myconf/dnsfilter.sh status"

echo.
echo 完成。浏览器打开 http://192.168.0.1 ，后台底部点“DNS过滤”即可。
echo 若要开机自启，在设备的 /opt/myconf/mods.sh 末尾加一行： /opt/myconf/dnsfilter.sh start
pause
exit /b 0

:err
echo [X] 推送失败：确认设备已连接、adb已开启、根目录已remount rw。
adb shell "mount -o remount,ro /"
pause
exit /b 1
