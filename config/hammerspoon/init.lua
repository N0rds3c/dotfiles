-- Omamac shortcuts (Hammerspoon). Super = macOS's Option key, so on an Apple
-- (Mac-layout) keyboard it is the Option key and Command is Cmd, untouched. On
-- the Keychron K2 (Windows layout) Super is the Win key: install.sh swaps Option
-- and Command for that keyboard only, so Alt, next to the space bar, is Command.
--
-- Hammerspoon catches these keys from every keyboard, including Bluetooth ones.
--
-- Windows are laid out by tiling.lua: up to three columns of one or two
-- windows each, so nothing overlaps. Desktops are macOS Spaces; switching uses
-- the macOS shortcut Option+1..9 ("Switch to Desktop N", set by install.sh).
-- Super+K shows every shortcut.

-- For debugging from a terminal, add  require("hs.ipc")  here to enable the `hs`
-- command. It is left off so other programs can't drive Hammerspoon.
hs.autoLaunch(true)            -- start at login
hs.window.animationDuration = 0

local SUPER        = { "alt" }
local SUPER_SHIFT  = { "alt", "shift" }
local SUPER_CTRL   = { "alt", "ctrl" }
local SUPER_ALT    = { "alt", "cmd", "shift" }   -- Omarchy SUPER+SHIFT+ALT
local HOME         = os.getenv("HOME")

omamac = {}                    -- global so `hs -c 'omamac.…'` can reach it

local function run(cmd, args)
  hs.task.new(cmd, nil, args or {}):start()
end

local function press(mods, key)
  hs.eventtap.keyStroke(mods, key, 20000)
end

-- Run `fn` once Option/Shift/Ctrl/Cmd are let go (or after two seconds).
-- Simulated typing and dragging misbehave while modifiers are still held.
local function afterRelease(fn)
  local tries = 0
  local function wait()
    local mods = hs.eventtap.checkKeyboardModifiers()
    tries = tries + 1
    if (mods.alt or mods.shift or mods.ctrl or mods.cmd) and tries < 40 then
      hs.timer.doAfter(0.05, wait)
    else
      hs.timer.doAfter(0.05, fn)
    end
  end
  wait()
end

local function bind(mods, key, fn)
  local ok, err = pcall(hs.hotkey.bind, mods, key, fn)
  if not ok then hs.printf("omamac: could not bind %s+%s: %s", table.concat(mods, "+"), key, err) end
end

-- Stats does not reliably start itself at login, so start it whenever this loads.
for _, bundle in ipairs({ "eu.exelban.Stats" }) do
  if not hs.application.get(bundle) then run("/usr/bin/open", { "-gj", "-b", bundle }) end
end

---------------------------------------------------------------------------
-- Apps
---------------------------------------------------------------------------
local function chrome(...) run("/usr/bin/open", { "-na", "Google Chrome", "--args", ... }) end
local function ghostty(cmd)
  if cmd then
    run("/usr/bin/open", { "-na", "Ghostty", "--args", "-e", "/bin/zsh", "-lic", cmd })
  else
    run("/usr/bin/open", { "-na", "Ghostty" })
  end
end

bind(SUPER,       "return", function() ghostty() end)                               -- terminal
bind(SUPER_SHIFT, "return", function() chrome("--new-window") end)                  -- browser
bind(SUPER_SHIFT, "b",      function() chrome("--new-window") end)                  -- browser
bind(SUPER_ALT,   "b",      function() chrome("--incognito") end)                   -- private browser
bind(SUPER_SHIFT, "f",      function() run("/usr/bin/open", { HOME }) end)         -- home folder
bind(SUPER_SHIFT, "n",      function() ghostty("nvim") end)                         -- editor
bind(SUPER_SHIFT, "d",      function() ghostty("lazydocker") end)                   -- Docker
bind(SUPER_SHIFT, "t",      function() ghostty("btop") end)                         -- activity
-- Raycast is only made for Apple silicon. Without it Super+Space opens Spotlight
-- (on the shortcut install.sh gives it) and Super+Ctrl+E the macOS emoji picker.
local RAYCAST = hs.application.pathForBundleID("com.raycast.macos") ~= nil
bind(SUPER,       "space",  function()
  if RAYCAST then run("/usr/bin/open", { "-a", "Raycast" })
  else afterRelease(function() press({ "ctrl", "alt", "cmd" }, "space") end) end
end)
bind(SUPER,       "a",      function() run("/usr/bin/open", { "-a", "Apps" }) end)     -- all apps: the built-in macOS Apps view
bind(SUPER_SHIFT, "a",      function() chrome("--app=https://claude.ai") end)       -- AI
bind(SUPER_SHIFT, "g",      function() chrome("--app=https://github.com") end)      -- GitHub
bind(SUPER_SHIFT, "s",      function() run("/usr/bin/open", { "-a", "Slack" }) end)
bind(SUPER_SHIFT, "c",      function() run("/usr/bin/open", { "-a", "Cursor" }) end)
bind(SUPER_SHIFT, "m",      function() run("/usr/bin/open", { "-a", "Spotify" }) end)       -- music
bind(SUPER_SHIFT, "e",      function() run("/usr/bin/open", { "-a", "Proton Mail" }) end)   -- email
bind(SUPER_SHIFT, "/",      function() run("/usr/bin/open", { "-a", "Proton Pass" }) end)   -- passwords
bind(SUPER_CTRL,  "l",      function() hs.caffeinate.lockScreen() end)              -- lock the screen
bind(SUPER,       "k",      function() omamac.showKeys() end)                       -- this list (overlay below)

---------------------------------------------------------------------------
-- Editing
---------------------------------------------------------------------------
bind(SUPER, "c", function() press({ "cmd" }, "c") end)       -- copy
bind(SUPER, "v", function() press({ "cmd" }, "v") end)       -- paste
bind(SUPER, "x", function() press({ "cmd" }, "x") end)       -- cut
bind(SUPER, "w", function() press({ "cmd" }, "w") end)       -- close window
bind({ "shift" }, "help", function() press({ "cmd" }, "v") end)   -- Shift+Insert pastes ("help" = the Insert key)
bind({ "ctrl" },  "help", function() press({ "cmd" }, "c") end)   -- Ctrl+Insert copies

-- Option is the Super key, so Option+key no longer types its symbol.
-- Ctrl+Option+key types it instead (let go of the keys and it appears).
local symbols = {
  ["-"] = "–", ["="] = "≠", c = "ç", x = "≈", w = "∑", a = "å", k = "˚", j = "∆", f = "ƒ", t = "†",
  ["1"] = "¡", ["2"] = "™", ["3"] = "£", ["4"] = "¢", ["5"] = "∞", ["6"] = "§", ["7"] = "¶", ["8"] = "•", ["9"] = "ª",
}
for key, char in pairs(symbols) do
  bind(SUPER_CTRL, key, function() afterRelease(function() hs.eventtap.keyStrokes(char) end) end)
end

---------------------------------------------------------------------------
-- Utilities (Omarchy's Super+Ctrl keys)
--   Super+Ctrl+V   clipboard history (Apple's, in Spotlight; nothing third-party)
--   Super+Ctrl+E   emoji picker (Raycast's; the macOS one where Raycast isn't installed)
--   Super+Ctrl+I   keep the Mac awake on / off; a cup shows in the menu bar while on
--   Print Screen or Super+Shift+P   screenshot of a region (the macOS one)
---------------------------------------------------------------------------
-- Opens Spotlight with its own shortcut (Ctrl+Option+Cmd+Space, set by
-- install.sh) and switches it to the Clipboard tab, which is Cmd+4.
bind(SUPER_CTRL, "v", function()
  afterRelease(function()
    press({ "ctrl", "alt", "cmd" }, "space")
    hs.timer.doAfter(0.35, function() press({ "cmd" }, "4") end)
  end)
end)
bind(SUPER_CTRL, "e", function()
  if RAYCAST then
    run("/usr/bin/open", { "raycast://extensions/raycast/emoji-symbols/search-emoji-symbols" })
  else
    afterRelease(function() press({ "ctrl", "cmd" }, "space") end)
  end
end)

local function showAwake()
  local on = hs.caffeinate.get("displayIdle")
  if on and not omamac.awakeIcon then
    omamac.awakeIcon = hs.menubar.new()
    if omamac.awakeIcon then
      omamac.awakeIcon:setTitle("☕")
      omamac.awakeIcon:setTooltip("Keeping the Mac awake (Super+Ctrl+I to stop)")
    end
  elseif not on and omamac.awakeIcon then
    omamac.awakeIcon:delete()
    omamac.awakeIcon = nil
  end
  return on
end
bind(SUPER_CTRL, "i", function()
  hs.caffeinate.toggle("displayIdle")
  hs.alert.show(showAwake() and "Staying awake" or "Sleep allowed again", 1)
end)
showAwake()

local function screenshot()
  afterRelease(function() press({ "cmd", "shift" }, "4") end)   -- the macOS region screenshot
end
bind({}, "f13", screenshot)                        -- F13 on a full-size Apple keyboard, Print Screen on a PC one
bind(SUPER_SHIFT, "p", screenshot)

---------------------------------------------------------------------------
-- Hot corner: push the mouse into the top-right corner for Mission Control
-- (GNOME's Activities). Done here instead of with the macOS hot corner so it
-- does not fire while a window is being dragged.
---------------------------------------------------------------------------
local inCorner = false
omamac.cornerTimer = hs.timer.doEvery(0.1, function()
  local p = hs.mouse.absolutePosition()
  local f = hs.screen.mainScreen():fullFrame()
  local hit = p.x >= f.x + f.w - 3 and p.y <= f.y + 2
  if hit and not inCorner then
    local ok, b = pcall(hs.eventtap.checkMouseButtons)
    if not (ok and type(b) == "table" and b.left) then
      if not pcall(hs.spaces.toggleMissionControl) then press({ "ctrl" }, "up") end
    end
  end
  inCorner = hit
end)

---------------------------------------------------------------------------
-- Windows (layout rules are in tiling.lua)
--   Super+arrows             focus the window in that direction
--   Super+Shift+Left/Right   move the window one column over
--   Super+Shift+Up/Down      swap it with the window above or below
--   Super+F                  maximize / back to its place
--   Super+J                  side by side <-> stacked
--   Super+T                  float / tile
--   Super+- / Super+=        narrower / wider column
--   Super+Shift+R            lay this desktop out again from scratch
---------------------------------------------------------------------------
-- The nearest window on this desktop in that direction (by window centres;
-- straying sideways counts double, so it prefers the window straight across).
function omamac.windowToward(dir, from)
  local w = from or hs.window.focusedWindow()
  if not w then return nil end
  local f = w:frame()
  local cx, cy = f.x + f.w / 2, f.y + f.h / 2
  local best, bestScore
  for _, o in ipairs(hs.window.visibleWindows()) do
    if o:id() ~= w:id() and o:isStandard() and o:screen() == w:screen() then
      local g = o:frame()
      local dx, dy = g.x + g.w / 2 - cx, g.y + g.h / 2 - cy
      local ahead = (dir == "left" and dx < -20) or (dir == "right" and dx > 20)
                 or (dir == "up" and dy < -20) or (dir == "down" and dy > 20)
      if ahead then
        local along, across = math.abs(dx), math.abs(dy)
        if dir == "up" or dir == "down" then along, across = across, along end
        local score = along + 2 * across
        if not bestScore or score < bestScore then best, bestScore = o, score end
      end
    end
  end
  return best
end

local function focusDir(dir)
  local target = omamac.windowToward(dir)
  if target then target:focus() end
end

for _, dir in ipairs({ "left", "right", "up", "down" }) do
  bind(SUPER, dir, function() focusDir(dir) end)
end
local tiling = dofile(hs.configdir .. "/tiling.lua")
omamac.tiling = tiling

bind(SUPER_SHIFT, "left",  function() tiling.send(-1) end)
bind(SUPER_SHIFT, "right", function() tiling.send(1) end)
bind(SUPER_SHIFT, "up",    function() tiling.shift(-1) end)
bind(SUPER_SHIFT, "down",  function() tiling.shift(1) end)
bind(SUPER,       "f",     function() tiling.toggleMax() end)
bind(SUPER,       "j",     function() tiling.toggleSplit() end)
bind(SUPER,       "t",     function() tiling.toggleFloat() end)
bind(SUPER,       "-",     function() tiling.resize(-1) end)
bind(SUPER,       "=",     function() tiling.resize(1) end)
bind(SUPER_SHIFT, "r",     function() tiling.retile() end)

---------------------------------------------------------------------------
-- Desktops: Super+Tab next, Super+Shift+Tab previous (both wrap round),
-- Super+Ctrl+Tab back to the last desktop, Super+Shift+1..9 move the window
---------------------------------------------------------------------------
local function desktops()
  local list = {}
  for _, id in ipairs(hs.spaces.spacesForScreen(hs.screen.mainScreen()) or {}) do
    if hs.spaces.spaceType(id) == "user" then table.insert(list, id) end
  end
  return list
end

local function indexOf(list, id)
  for i, v in ipairs(list) do if v == id then return i end end
  return nil
end

local pending = { index = nil, at = 0 }   -- so quick repeated presses keep moving
local former  = nil                        -- space id of the desktop before this one
local current = hs.spaces.focusedSpace()

omamac.spaceWatcher = hs.spaces.watcher.new(function()
  local now = hs.spaces.focusedSpace()
  if now ~= current then former, current = current, now end
  tiling.spaceChanged()                    -- lay out the desktop we arrived on
end):start()

function omamac.gotoDesktop(n)
  pending = { index = n, at = hs.timer.secondsSinceEpoch() }
  press({ "alt" }, tostring(n))
end

function omamac.stepDesktop(step)
  local list = desktops()
  if #list < 2 then return end
  local i = indexOf(list, hs.spaces.focusedSpace()) or 1
  if pending.index and hs.timer.secondsSinceEpoch() - pending.at < 0.8 then i = pending.index end
  omamac.gotoDesktop((i - 1 + step) % #list + 1)
end

function omamac.formerDesktop()
  local i = former and indexOf(desktops(), former)
  if i then omamac.gotoDesktop(i) end
end

-- Move a window (the focused one by default) to desktop n and follow it. macOS
-- has no shortcut for this, so it does what you'd do by hand: hold the window
-- by its title bar and switch desktop. The layout on both desktops adjusts.
function omamac.moveToDesktop(n, w)
  w = w or hs.window.focusedWindow()
  local list = desktops()
  if not w or n > #list or indexOf(list, hs.spaces.focusedSpace()) == n then return end
  w:focus()
  local f = w:frame()
  local grab = { x = f.x + f.w / 2, y = f.y + 12 }
  local zoom = w:zoomButtonRect()
  if zoom then grab = { x = zoom.x + zoom.w + 40, y = zoom.y + zoom.h / 2 } end
  grab.x = math.min(grab.x, f.x + f.w - 15)        -- stay on the title bar of a narrow window
  local back = hs.mouse.absolutePosition()
  local T = hs.eventtap.event.types
  local function mouse(kind, at)
    hs.eventtap.event.newMouseEvent(kind, at):setFlags({}):post()   -- no modifiers on the drag
  end
  local function go()
    tiling.forget(w)                               -- the others here fill its place
    hs.mouse.absolutePosition(grab)
    mouse(T.leftMouseDown, grab)
    hs.timer.doAfter(0.15, function()
      local nudge = { x = grab.x + 4, y = grab.y }
      mouse(T.leftMouseDragged, nudge)
      hs.timer.doAfter(0.1, function()
        omamac.gotoDesktop(n)
        hs.timer.doAfter(0.6, function()
          mouse(T.leftMouseUp, nudge)
          hs.mouse.absolutePosition(back)
        end)
      end)
    end)
  end
  -- When this comes from Super+Shift+number, Option and Shift are still held
  -- down, and a drag with them held does something else: wait for them.
  afterRelease(go)
end

bind(SUPER,       "tab", function() omamac.stepDesktop(1) end)
bind(SUPER_SHIFT, "tab", function() omamac.stepDesktop(-1) end)
bind(SUPER_CTRL,  "tab", function() omamac.formerDesktop() end)
for n = 1, 9 do
  bind(SUPER_SHIFT, tostring(n), function() omamac.moveToDesktop(n) end)
end

tiling.start({ desktops = desktops, moveToDesktop = omamac.moveToDesktop })

---------------------------------------------------------------------------
-- Super+K: the shortcut list as an overlay (Omarchy's Super+K). The list
-- lives in keys.lua. Any key or click closes it.
---------------------------------------------------------------------------
local sheet, sheetTap = nil, nil
local sheetClosedAt = 0

local function esc(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function sheetHTML()
  local ok, sections = pcall(dofile, hs.configdir .. "/keys.lua")
  if not ok or type(sections) ~= "table" then sections = { { title = "keys.lua could not be read", keys = {} } } end
  local parts = {}
  for _, sec in ipairs(sections) do
    table.insert(parts, '<section><h2>' .. esc(sec.title) .. '</h2>')
    for _, row in ipairs(sec.keys) do
      table.insert(parts, '<div class="row"><span class="k">' .. esc(row[1]) .. '</span><span class="d">' .. esc(row[2]) .. '</span></div>')
    end
    table.insert(parts, '</section>')
  end
  return [[<!doctype html><html><head><meta charset="utf-8"><style>
    html, body { margin: 0; height: 100%; background: transparent; overflow: hidden;
      font: 13px/1.35 -apple-system, "SF Pro Text", sans-serif; color: #c0caf5;
      -webkit-user-select: none; cursor: default; }
    .panel { box-sizing: border-box; height: 100%; padding: 22px 30px 16px;
      background: rgba(26, 27, 38, 0.97); border: 1px solid #414868; border-radius: 14px;
      display: flex; flex-direction: column; }
    h1 { margin: 0 0 14px; font-size: 15px; font-weight: 600; color: #7aa2f7; letter-spacing: 0.02em; }
    h1 small { font-weight: 400; color: #565f89; margin-left: 10px; font-size: 12px; }
    .cols { flex: 1; column-count: 3; column-gap: 34px; column-rule: 1px solid #292e42; }
    section { break-inside: avoid; margin-bottom: 16px; }
    h2 { margin: 0 0 6px; font-size: 11px; font-weight: 600; text-transform: uppercase;
      letter-spacing: 0.09em; color: #bb9af7; }
    .row { display: flex; gap: 12px; padding: 2.5px 0; }
    .k { flex: 0 0 172px; color: #7dcfff;
      font: 12px/1.45 "CaskaydiaMono Nerd Font Mono", Menlo, monospace; }
    .d { flex: 1; color: #a9b1d6; }
    footer { text-align: center; color: #565f89; font-size: 11px; padding-top: 6px; }
  </style></head><body><div class="panel">
    <h1>Omamac keys <small>Super = the Option key (the Win key on the Keychron K2)</small></h1>
    <div class="cols">]] .. table.concat(parts) .. [[</div>
    <footer>Press any key to close</footer>
  </div></body></html>]]
end

function omamac.hideKeys()
  if sheetTap then sheetTap:stop(); sheetTap = nil end
  if sheet then sheet:delete(); sheet = nil end
  sheetClosedAt = hs.timer.secondsSinceEpoch()
end

function omamac.showKeys()
  if sheet then omamac.hideKeys() return end
  if hs.timer.secondsSinceEpoch() - sheetClosedAt < 0.3 then return end   -- the key that just closed it
  local s = hs.screen.mainScreen():frame()
  local w, h = math.min(1200, s.w - 60), math.min(720, s.h - 60)
  sheet = hs.webview.new({ x = s.x + (s.w - w) / 2, y = s.y + (s.h - h) / 2, w = w, h = h })
  sheet:windowStyle({ "borderless" }):transparent(true):allowTextEntry(false):shadow(true)
  sheet:level(hs.drawing.windowLevels.modalPanel)
  sheet:html(sheetHTML())
  sheet:show()
  local T = hs.eventtap.event.types
  sheetTap = hs.eventtap.new({ T.keyDown, T.leftMouseDown }, function(e)
    hs.timer.doAfter(0, omamac.hideKeys)
    return e:getType() == T.keyDown      -- swallow the key, let clicks through
  end):start()
end

---------------------------------------------------------------------------
-- Reloading. The config is deliberately NOT reloaded when a file changes, and
-- the files are kept locked (see `omamac-config`), because Hammerspoon can
-- control the whole Mac and runs whatever these files say. After an edit,
-- press Super+Ctrl+R or use the menu bar icon > Reload Config.
---------------------------------------------------------------------------
bind(SUPER_CTRL, "r", function() hs.reload() end)

hs.alert.show("Omamac shortcuts loaded", 1)
