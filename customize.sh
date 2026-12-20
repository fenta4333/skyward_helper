#!/system/bin/sh
ui_print "- 正在校验 Skyward Recovery 安装状态..."
if rec_msg="$(sh "$MODPATH/bin/skyward-helper.sh" verify_rec 2>&1)"; then
    ui_print "- 校验通过: $rec_msg"
else
    ui_print "! 提示: $rec_msg"
    ui_print "! 当前尚未安装 Skyward Recovery，模块将继续安装"
    ui_print "! 请打开模块 WebUI，在「安装 / 更新 Skyward Recovery」中一键在线修补或选择镜像刷入"
fi

ui_print "- 正在安装 Skyward Recovery 助手 (skyward_helper)..."
set_perm_recursive "$MODPATH/bin" 0 0 0755 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
ui_print "- 安装完成，打开 WebUI 即可管理、安装或更新 Skyward Recovery"
