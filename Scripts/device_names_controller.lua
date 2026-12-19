module("luci.controller.device_names", package.seeall)
local fs = require "nixio.fs"

function index()
    if not fs.access("/usr/bin/discover-dhcp-names") then return end
    entry({"admin", "network", "device_names"}, cbi("device_names"), _("设备名称发现"), 95).dependent = false
end
