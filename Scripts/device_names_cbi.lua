local fs = require "nixio.fs"
local http = require "luci.http"
local dsp = require "luci.dispatcher"
local util = require "luci.util"

local output_file = "/tmp/device-names-last.log"
local schedule_file = "/etc/crontabs/root"
local schedule_marker = "# device-names-auto"
local scheduled = (fs.readfile(schedule_file) or ""):find(schedule_marker, 1, true) ~= nil
local output = fs.readfile(output_file) or "尚未扫描。点击“扫描预览”查看可识别的设备。"

local m = SimpleForm("device_names", "设备名称发现",
    "仅为 DHCP 租约中没有名称的在线设备查询 mDNS 名称。仅接受唯一的 ASCII 名称；离线或无法识别的设备会跳过。<br/>" ..
    "当前定时扫描：" .. (scheduled and "已开启（每 6 小时）" or "已关闭") ..
    "<br/><pre style='white-space:pre-wrap;max-height:24em;overflow:auto'>" .. util.pcdata(output) .. "</pre>")
m.submit = false
m.reset = false
m.embedded = true

local s = m:section(SimpleSection)

local function run(cmd)
    local pipe = io.popen(cmd .. " 2>&1")
    local result = pipe and pipe:read("*a") or "无法启动命令"
    if pipe then pipe:close() end
    fs.writefile(output_file, result)
    http.redirect(dsp.build_url("admin/network/device_names"))
end

local preview = s:option(Button, "preview", "扫描预览")
preview.inputstyle = "apply"
function preview.write()
    run("/usr/bin/discover-dhcp-names --timeout 2")
end

local apply = s:option(Button, "apply", "扫描并应用")
apply.inputstyle = "save"
apply.description = "重新扫描并写入唯一、可识别的名称；不会固定设备 IP。"
function apply.write()
    run("/usr/bin/discover-dhcp-names --timeout 2 --apply")
end

local toggle = s:option(Button, "schedule", scheduled and "关闭定时扫描" or "开启定时扫描")
toggle.inputstyle = "edit"
function toggle.write()
    run("/usr/bin/device-names-schedule " .. (scheduled and "disable" or "enable"))
end

return m
