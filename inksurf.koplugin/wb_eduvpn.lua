--[[
eduVPN / WireGuard menu. All work is done by the scripts in /mnt/us/vpn
(eduvpn.sh: browser login + config fetch, wg-up.sh / wg-down.sh: tunnel,
tunnel.sh: SSH port forwarding). The menu is only shown when they are installed.
]]

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local VPN_DIR = "/mnt/us/vpn"
local EDUVPN = VPN_DIR .. "/eduvpn.sh"

local E = {}

local function sh(cmd)
    local f = io.popen(cmd .. " 2>&1")
    if not f then return "" end
    local out = f:read("*a") or ""
    f:close()
    return (out:gsub("%s+$", ""))
end

local function exists(p) return lfs.attributes(p, "mode") ~= nil end
local function info(text, timeout) UIManager:show(InfoMessage:new{ text = text, timeout = timeout }) end

function E:available() return exists(EDUVPN) end
function E:isUp() return exists("/sys/class/net/wg0") end
function E:loggedIn() return exists(VPN_DIR .. "/eduvpn/token.json") end
function E:autostart() return exists(VPN_DIR .. "/autostart") end

-- the local port the SSH tunnel forwards (first "FORWARD=port:host:port" in tunnel.conf)
function E:tunnelUrl()
    local f = io.open(VPN_DIR .. "/tunnel.conf", "r")
    if not f then return nil end
    local s = f:read("*a") or ""
    f:close()
    local u = s:match("\nURL=[\"']?([^\"'\r\n]+)") or ("\n" .. s):match("\nURL=[\"']?([^\"'\r\n]+)")
    if u then return u end
    local port = ("\n" .. s):match("\nFORWARD=[\"']?(%d+):")
    return port and ("http://127.0.0.1:" .. port .. "/") or nil
end

function E:status()
    local t = sh("sh " .. EDUVPN .. " status")
    if exists(VPN_DIR .. "/tunnel.sh") then t = t .. "\n" .. sh("sh " .. VPN_DIR .. "/tunnel.sh status") end
    return t
end

function E:login(open_url)
    local url = sh("sh " .. EDUVPN .. " login-start 2>/dev/null")
    if not url:match("^https://") then
        info("eduVPN: server not reachable.\n" .. url)
        return
    end
    local first_login = not self:loggedIn()
    os.execute("sh " .. EDUVPN .. " login-wait 900 >/dev/null 2>&1 &")
    -- The browser minimises itself for keyboard input, so the login usually finishes after
    -- one or more resumes: keep polling (KOReader is blocked while the browser is in front).
    local told_waiting = false
    local function check()
        local st = sh("sh " .. EDUVPN .. " login-status")
        if st == "waiting" then
            if not told_waiting then
                told_waiting = true
                info("eduVPN login not finished yet.\nResume the browser to continue (waits up to 15 minutes).", 4)
            end
            UIManager:scheduleIn(5, check)
        elseif st == "ok" then
            if first_login then os.execute("touch " .. VPN_DIR .. "/autostart") end
            os.execute("(sh " .. VPN_DIR .. "/wg-down.sh; sh " .. VPN_DIR .. "/wg-up.sh) >/dev/null 2>&1 &")
            info("eduVPN login OK.\nThe WireGuard configuration was fetched, the tunnel is starting.")
        elseif st == "ok-noconfig" then
            info("eduVPN login OK, but no WireGuard configuration could be fetched.\nSee " .. VPN_DIR .. "/eduvpn/eduvpn.log")
        else
            info("eduVPN login failed (" .. st .. ").")
        end
    end
    open_url(url)   -- blocks until the browser is closed or minimised
    check()
end

function E:menuItems(open_url)
    return {
        {
            text_func = function() return "Status" end,
            keep_menu_open = true,
            callback = function() info(self:status()) end,
        },
        {
            text_func = function() return self:loggedIn() and "eduVPN login (renew)" or "eduVPN login" end,
            callback = function() self:login(open_url) end,
        },
        {
            text = "Connect automatically",
            checked_func = function() return self:autostart() end,
            callback = function()
                if self:autostart() then os.remove(VPN_DIR .. "/autostart")
                else os.execute("touch " .. VPN_DIR .. "/autostart; initctl start wg-autostart >/dev/null 2>&1") end
            end,
        },
        {
            text_func = function() return self:isUp() and "Disconnect" or "Connect now" end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                if self:isUp() then
                    sh("sh " .. VPN_DIR .. "/wg-down.sh")
                else
                    sh("sh " .. EDUVPN .. " renew-if-needed")
                    local out = sh("sh " .. VPN_DIR .. "/wg-up.sh")
                    if not self:isUp() then info("Tunnel did not come up.\n" .. out) end
                end
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text = "Open server page (SSH tunnel)",
            enabled_func = function() return self:tunnelUrl() ~= nil end,
            callback = function() open_url(self:tunnelUrl()) end,
        },
    }
end

return E
