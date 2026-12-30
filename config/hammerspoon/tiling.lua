-- Omamac layout: up to three columns, each holding one or two windows.
--
-- A desktop fits six windows (3 columns x 2 rows) and nothing overlaps.
-- Screens narrower than 2200 points get two columns, so four windows.
--   * A new window gets its own column until there are three columns; after
--     that it shares the column with the fewest windows.
--   * A seventh window moves to the next desktop that has room.
--   * When a window leaves (closed, minimized, moved away, maximized), the
--     one sharing its column grows into the gap. If a column empties, the
--     remaining columns widen to fill the screen.
--   * While you drag a window, an outline shows exactly where it will go:
--     over a column it joins that column (top half of the screen = above,
--     bottom half = below); at the middle of the left or right screen edge it
--     gets a new column there; at the top edge, middle third, it maximizes.
--     Only the column you drop on changes; the others are touched only when
--     that column is already full.
--   * Dragging a window's edge changes how wide its column is.
--   * A window that won't shrink to its place (Spotify won't go under 800px
--     wide, for example) gets a wider column, or a column of its own, or
--     moves to the next desktop. It is never left floating on top of others.
--   * Only your own drags and keys move windows around the layout. Apps
--     nudging their own size (terminals snap to whole text rows) are left alone.
-- Small windows and dialogs, and the apps in FLOAT_APPS, float from the start,
-- and Super+T floats any window on purpose. Floated and maximized windows are
-- remembered across Hammerspoon reloads (until the Mac restarts).
--
-- The layout is kept per desktop in `model`. The macOS drag-to-edge tiling is
-- turned off (install.sh) so it doesn't fight this. Decisions are logged to
-- ~/.cache/omamac-tiling.log: app names and times only, and only since the
-- Mac last restarted.

local M = {}

local GAP      = 10
local MAX_COLS = 3
local MAX_ROWS = 2

-- Apps whose windows are never tiled. To add one, put its bundle id here; find
-- it with:  osascript -e 'id of app "App Name"'
local FLOAT_APPS = {
  ["me.proton.pass.electron"]     = true,
  ["com.apple.systempreferences"] = true,
  ["com.apple.calculator"]        = true,
  ["com.apple.ActivityMonitor"]   = true,
  ["com.apple.archiveutility"]    = true,
  ["org.hammerspoon.Hammerspoon"] = true,
  ["com.raycast.macos"]           = true,
  ["com.apple.apps.launcher"]     = true,
  ["eu.exelban.Stats"]            = true,
}

local model    = {}   -- [desktop key] = { cols = { {ids}, ... }, weight = { n, ... } }
local floating = {}   -- [id] = true: not tiled (can't be, or floated with Super+T)
local seen     = {}   -- [id] = true: we have already decided tile-or-float for it
local maxed    = {}   -- [id] = { col, row, alone, frame }: maximized, and where it goes back to
local target   = {}   -- [id] = the frame we last gave it
local applying = {}   -- [id] = when we last moved it ourselves
local missing  = {}   -- [id] = when it was first not found on its desktop
local leaving  = {}   -- [id] = when we started sending it to another desktop
local bounced  = {}   -- [id] = how many desktops it has been pushed along
local lastSpaceChange = 0
local syncTimer, fitTimer = nil, nil
local helpers = {}    -- set by init.lua: desktops(), moveToDesktop(n, window)
local refit    = {}   -- [id] = true: didn't take its size once, given a second try
local fitTries = {}   -- [id] = how many times we have made room for it
local forced   = {}   -- [id] = true: tiled on purpose with Super+T though it would float

-- Floated, force-tiled and maximized windows are saved so a Hammerspoon reload
-- keeps them. Window ids start again after a restart, so the save is tied to
-- this boot.
local function bootTime()
  local out = hs.execute("/usr/sbin/sysctl -n kern.boottime") or ""
  return tonumber(out:match("sec = (%d+)")) or 0
end
local saveTimer = nil
local function save()
  if saveTimer then saveTimer:stop() end
  saveTimer = hs.timer.doAfter(0.5, function()
    local f, t, mx = {}, {}, {}
    for id in pairs(floating) do table.insert(f, id) end
    for id in pairs(forced) do table.insert(t, id) end
    for id, e in pairs(maxed) do
      table.insert(mx, { id = id, col = e.col or 0, row = e.row or 0, alone = e.alone and true or false,
                         frame = e.frame and { x = e.frame.x, y = e.frame.y, w = e.frame.w, h = e.frame.h } or false })
    end
    hs.settings.set("omamac.layout", { boot = bootTime(), floating = f, forced = t, maxed = mx })
  end)
end
local function restore()
  local saved = hs.settings.get("omamac.layout")
  if type(saved) ~= "table" or saved.boot ~= bootTime() then return end
  for _, id in ipairs(saved.floating or {}) do floating[id] = true; seen[id] = true end
  for _, id in ipairs(saved.forced or {}) do forced[id] = true; seen[id] = true end
  for _, e in ipairs(saved.maxed or {}) do
    maxed[e.id] = { col = (e.col ~= 0) and e.col or nil, row = (e.row ~= 0) and e.row or nil,
                    alone = e.alone, frame = e.frame or nil }
    seen[e.id] = true
  end
end

local LOG = os.getenv("HOME") .. "/.cache/omamac-tiling.log"
hs.fs.mkdir(os.getenv("HOME") .. "/.cache")          -- a new Mac has no ~/.cache yet

-- An app can quit between a window being listed and being asked about.
local function appName(w)
  local app = w and w:application()
  return app and app:name() or "?"
end
function M.log(fmt, ...)
  local ok, line = pcall(string.format, fmt, ...)
  if not ok then return end
  local f = io.open(LOG, "a")
  if not f then return end
  if f:seek("end") > 200000 then f:close(); os.rename(LOG, LOG .. ".old"); f = io.open(LOG, "a") end
  f:write(os.date("%H:%M:%S "), line, "\n")
  f:close()
end

-- Three columns need a wide screen; narrower ones get two.
local function colsFor(scr)
  return (scr and scr:frame().w >= 2200) and MAX_COLS or 2
end
local function maxCols(m) return m.max or MAX_COLS end

local function now() return hs.timer.secondsSinceEpoch() end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- The desktop showing on a screen. macOS briefly can't answer this while a
-- display changes resolution, wakes or reconnects; then this returns nil.
local function spaceOn(scr)
  if not scr then return nil end
  local ok, id = pcall(hs.spaces.activeSpaceOnScreen, scr)
  if ok then return id end
end

local function keyFor(scr)
  local id = spaceOn(scr)
  return id and tostring(id) or nil
end

local function isUserDesktop(scr)
  local id = spaceOn(scr)
  if not id then return false end
  local ok, kind = pcall(hs.spaces.spaceType, id)
  return ok and kind == "user"
end

local function count(m)
  local n = 0
  for _, col in ipairs(m.cols) do n = n + #col end
  return n
end

-- column index, row index
local function find(m, id)
  for ci, col in ipairs(m.cols) do
    for ri, v in ipairs(col) do if v == id then return ci, ri end end
  end
end

-- Take a window out. Returns where it was and whether it had the column to itself.
local function remove(m, id)
  local ci, ri = find(m, id)
  if not ci then return end
  local alone = #m.cols[ci] == 1
  table.remove(m.cols[ci], ri)
  if alone then table.remove(m.cols, ci); table.remove(m.weight, ci) end
  return ci, ri, alone
end

local function addColumn(m, at, id)
  at = clamp(at, 1, #m.cols + 1)
  table.insert(m.cols, at, { id })
  table.insert(m.weight, at, 1)
end

-- Close enough to its place: same corner, size within what apps round to.
local function fits(f, t)
  return math.abs(f.x - t.x) <= 4 and math.abs(f.y - t.y) <= 4
     and math.abs(f.w - t.w) <= 40 and math.abs(f.h - t.h) <= 40
end

local function fullFrame(scr)
  local s = scr:frame()
  return { x = s.x + GAP, y = s.y + GAP, w = s.w - 2 * GAP, h = s.h - 2 * GAP }
end

local function mouseDown()
  local ok, b = pcall(hs.eventtap.checkMouseButtons)
  return ok and type(b) == "table" and b.left == true
end

-- Can this window be part of the layout at all?
function M.tileable(w)
  if not w or not w:isStandard() or w:isFullScreen() then return false end
  local id = w:id()
  if not id or floating[id] then return false end
  if leaving[id] and now() - leaving[id] < 3 then return false end
  local app = w:application()
  local bundle = app and app:bundleID()
  if bundle and FLOAT_APPS[bundle] then return false end
  return true
end

-- Decided once, when a window is first seen: small or fixed-size windows float.
local function shouldFloat(w)
  local f = w:frame()
  if f.w < 420 or f.h < 300 then return true end
  if w:isMaximizable() == false then return true end
  return false
end

-- Where every window in the model belongs on this screen.
local function frames(scr, m)
  local s = scr:frame()
  local n = #m.cols
  local out = {}
  if n == 0 then return out end
  local total = 0
  for i = 1, n do total = total + m.weight[i] end
  local usable = s.w - (n + 1) * GAP
  local x = s.x + GAP
  for i, col in ipairs(m.cols) do
    local w = (i == n) and (s.x + s.w - GAP - x) or math.floor(usable * m.weight[i] / total)
    local h = (s.h - (#col + 1) * GAP) / #col
    for r, id in ipairs(col) do
      out[id] = { x = x, y = math.floor(s.y + GAP + (r - 1) * (h + GAP)), w = w, h = math.floor(h) }
    end
    x = x + w + GAP
  end
  return out
end

local function centre(w, share)
  local scr = w:screen()
  if not scr then return end
  local s = scr:frame()
  local f = w:frame()
  local width  = share and s.w * share or math.min(f.w, s.w * 0.7)
  local height = share and s.h * share or math.min(f.h, s.h * 0.75)
  applying[w:id()] = now()
  w:setFrame({ x = s.x + (s.w - width) / 2, y = s.y + (s.h - height) / 2, w = width, h = height })
end

-- A window that won't take the size of its place: make room for it instead of
-- floating it (floating windows overlap others).
local overflow                          -- defined further down
local function makeRoomFor(w, f, t)
  local id = w:id()
  local scr = w:screen()
  local key = scr and keyFor(scr)
  local m = key and model[key]
  local ci, ri = m and find(m, id)
  if not ci then return false end
  local name = appName(w)
  if f.h > t.h + 40 and #m.cols[ci] > 1 then
    -- too tall to share a column: give it a column of its own, or another desktop
    if #m.cols < maxCols(m) then
      table.remove(m.cols[ci], ri)
      addColumn(m, ci + 1, id)
      M.log("fit %s: needs %.0fpx tall, own column", name, f.h)
      return true
    end
    remove(m, id); target[id] = nil
    M.log("fit %s: needs %.0fpx tall, no column free -> next desktop", name, f.h)
    overflow(w)
    return true
  end
  if f.w > t.w + 40 then
    -- too wide: widen its column if the others can stay usable, else another desktop
    local s = scr:frame()
    local n = #m.cols
    local usable = s.w - (n + 1) * GAP
    local need = f.w + 2
    if n == 1 or need <= usable - (n - 1) * 400 then
      local others = 0
      for i = 1, n do if i ~= ci then others = others + m.weight[i] end end
      if n > 1 then m.weight[ci] = need / (usable - need) * others end
      M.log("fit %s: needs %.0fpx wide, column widened", name, f.w)
      return true
    end
    remove(m, id); target[id] = nil
    M.log("fit %s: needs %.0fpx wide, too many columns -> next desktop", name, f.w)
    overflow(w)
    return true
  end
  return false                          -- smaller than its place: fine, nothing overlaps
end

local function verifyFit()
  if mouseDown() then return end
  local changed = false
  for id, t in pairs(target) do
    local w = hs.window.get(id)
    if w and w:screen() and not maxed[id] and applying[id] and now() - applying[id] > 0.25 then
      local f = w:frame()
      if (f.w > t.w + 40) or (f.h > t.h + 40) then
        if not refit[id] then                -- some apps resize slowly: try once more
          refit[id] = true
          applying[id] = now()
          w:setFrame(t)
          if fitTimer then fitTimer:stop() end
          fitTimer = hs.timer.doAfter(0.8, verifyFit)
        else
          refit[id] = nil
          fitTries[id] = (fitTries[id] or 0) + 1
          if fitTries[id] <= 4 and makeRoomFor(w, f, t) then changed = true end
        end
      else
        refit[id], fitTries[id] = nil, nil
      end
    end
  end
  if changed then M.sync() end
end

local function apply(scr, m, wins)
  for id, f in pairs(frames(scr, m)) do
    target[id] = f
    local w = wins[id]
    if w and not fits(w:frame(), f) then
      applying[id] = now()
      w:setFrame(f)
    end
  end
  if fitTimer then fitTimer:stop() end
  fitTimer = hs.timer.doAfter(0.6, verifyFit)
end

-- Find a place for a window. `hint` = { col, row, alone } asks for a specific one.
local function place(m, id, hint)
  if hint then
    if hint.alone and #m.cols < maxCols(m) then addColumn(m, hint.col or (#m.cols + 1), id) return true end
    local col = (not hint.alone) and hint.col and m.cols[hint.col]
    if col and #col < MAX_ROWS then
      table.insert(col, clamp(hint.row or (#col + 1), 1, #col + 1), id)
      return true
    end
  end
  if #m.cols < maxCols(m) then addColumn(m, #m.cols + 1, id) return true end
  local best                                   -- fewest windows; the rightmost on a tie
  for i = #m.cols, 1, -1 do
    if #m.cols[i] < MAX_ROWS and (not best or #m.cols[i] < #m.cols[best]) then best = i end
  end
  if not best then return false end
  table.insert(m.cols[best], id)
  return true
end

-- Put a window at a specific place. `where` = { col, row } or { newcol }.
local function insert(m, id, where)
  if where.newcol and #m.cols < maxCols(m) then addColumn(m, where.newcol, id) return end
  if #m.cols == 0 then addColumn(m, 1, id) return end
  local k = clamp(where.col or where.newcol or #m.cols, 1, #m.cols)
  local col = m.cols[k]
  if #col < MAX_ROWS then
    table.insert(col, clamp(where.row or (#col + 1), 1, #col + 1), id)
    return
  end
  -- Last resort, the column is full: give the window a column of its own next to it...
  if #m.cols < maxCols(m) then addColumn(m, k + 1, id) return end
  -- ...or, with three columns already, push the bottom window to the nearest column with room.
  local spare
  for d = 1, MAX_COLS do
    for _, j in ipairs({ k - d, k + d }) do
      if not spare and m.cols[j] and #m.cols[j] < MAX_ROWS then spare = j end
    end
  end
  if spare then
    table.insert(m.cols[spare], table.remove(col))
    table.insert(col, clamp(where.row or (#col + 1), 1, #col + 1), id)
  else
    place(m, id)
  end
end

-- A desktop is full: send the window to the next one that has room.
overflow = function(w)
  local id = w:id()
  local list = helpers.desktops and helpers.desktops() or {}
  bounced[id] = (bounced[id] or 0) + 1
  local here
  for i, sid in ipairs(list) do if sid == hs.spaces.focusedSpace() then here = i end end
  local dest
  if here and w:screen() == hs.screen.mainScreen() and bounced[id] <= #list then
    for step = 1, #list - 1 do
      local n = (here - 1 + step) % #list + 1
      local m2 = model[tostring(list[n])]
      if not m2 or count(m2) < maxCols(m2) * MAX_ROWS then dest = n break end
    end
  end
  M.log("desktop full: %s -> %s", appName(w), dest and ("Desktop " .. dest) or "floating")
  if dest and helpers.moveToDesktop then
    leaving[id] = now()
    hs.alert.show("Desktop full: moved to Desktop " .. dest, 1.5)
    helpers.moveToDesktop(dest, w)
  else
    floating[id] = true                 -- nowhere has room: let it float
    centre(w, 0.6)
    hs.alert.show("Every desktop is full: window left floating", 1.5)
  end
end

-- First look at a desktop (or after Hammerspoon restarts): keep each window in
-- the column it is already in, and keep the columns as wide as they are.
local function adopt(scr, m, list)
  table.sort(list, function(a, b)
    local fa, fb = a:frame(), b:frame()
    if fa.x ~= fb.x then return fa.x < fb.x end
    if fa.y ~= fb.y then return fa.y < fb.y end
    return a:id() < b:id()
  end)
  -- windows whose left edges line up are one column
  local groups = {}
  for _, w in ipairs(list) do
    local f = w:frame()
    local g = groups[#groups]
    if g and math.abs(f.x - g.x) <= 60 then
      table.insert(g.ws, w)
    else
      table.insert(groups, { x = f.x, width = f.w, ws = { w } })
    end
  end
  local leftovers, widths = {}, {}
  for _, g in ipairs(groups) do
    table.sort(g.ws, function(a, b) return a:frame().y < b:frame().y end)
    for i, w in ipairs(g.ws) do
      if i == 1 and #m.cols < maxCols(m) then
        addColumn(m, #m.cols + 1, w:id())
        table.insert(widths, g.width)
      elseif i > 1 and i <= MAX_ROWS and m.cols[#m.cols] and m.cols[#m.cols][1] == g.ws[1]:id() then
        table.insert(m.cols[#m.cols], w:id())
      else
        table.insert(leftovers, w)
      end
    end
  end
  if #widths > 1 then                   -- same shares of the width as now
    local sum = 0
    for _, v in ipairs(widths) do sum = sum + v end
    for i, v in ipairs(widths) do m.weight[i] = clamp(v / (sum / #widths), 0.4, 2.5) end
  end
  for _, w in ipairs(leftovers) do
    if not place(m, w:id()) then floating[w:id()] = true end
  end
  M.log("adopt desktop %s: %.0f columns, %.0f windows", tostring(spaceOn(scr)), #m.cols, count(m))
end

-- Bring the model in line with the windows that are really here, then lay them out.
-- `hint` is { [id] = { col, row, alone } } for windows that should go somewhere specific.
local doSync
function M.sync(hint)
  local ok, err = xpcall(doSync, debug.traceback, hint)
  if not ok then
    M.log("sync error: %s", err)
    if syncTimer then syncTimer:stop() end
    syncTimer = hs.timer.doAfter(1.5, function() M.sync() end)   -- try again once things settle
  end
end

doSync = function(hint)
  local wait = 0.8 - (now() - lastSpaceChange)
  if wait > 0 then                      -- just switched desktop: windows are still arriving
    if syncTimer then syncTimer:stop() end
    syncTimer = hs.timer.doAfter(wait + 0.1, function() M.sync(hint) end)
    return
  end
  -- a window we were sending to another desktop has arrived once the desktop has changed
  for id, t in pairs(leaving) do
    if t < lastSpaceChange or now() - t > 3 then leaving[id] = nil end
  end
  local visible = hs.window.visibleWindows()
  local recheck, spill = false, nil
  for _, scr in ipairs(hs.screen.allScreens()) do
    if isUserDesktop(scr) then
      local key = keyFor(scr)
      local m, fresh = model[key], false
      if not m then m = { cols = {}, weight = {} }; model[key] = m; fresh = true end
      m.max = colsFor(scr)
      while #m.cols > m.max do              -- the screen got narrower: fold the last column in
        local extra = table.remove(m.cols)
        table.remove(m.weight)
        for _, id in ipairs(extra) do place(m, id) end   -- any that don't fit are re-placed below
      end

      local wins = {}
      for _, w in ipairs(visible) do
        if w:screen() == scr and M.tileable(w) then
          local id = w:id()
          if not seen[id] then
            seen[id] = true
            if shouldFloat(w) then
              floating[id] = true
              local f = w:frame()
              M.log("float %s (%.0fx%.0f): small or fixed-size window", appName(w), f.w, f.h)
            end
          end
          if not floating[id] and not maxed[id] then wins[id] = w end
        end
      end

      -- windows that have gone
      for ci = #m.cols, 1, -1 do
        local col = m.cols[ci]
        for ri = #col, 1, -1 do
          local id = col[ri]
          if wins[id] then
            missing[id] = nil
          else
            local x = hs.window.get(id)
            local app = x and x:application()
            local gone = not x or floating[id] or maxed[id] or x:isMinimized()
                         or (app and app:isHidden()) or (leaving[id] ~= nil)
            if not gone then                  -- on another desktop, or just not listed yet
              missing[id] = missing[id] or now()
              gone = now() - missing[id] >= 0.4
              if not gone then recheck = true end
            end
            if gone then table.remove(col, ri); missing[id] = nil; target[id] = nil end
          end
        end
        if #col == 0 then table.remove(m.cols, ci); table.remove(m.weight, ci) end
      end

      -- windows that are new here
      local newcomers = {}
      for id, w in pairs(wins) do
        if not find(m, id) then table.insert(newcomers, w) end
      end
      if fresh then
        adopt(scr, m, newcomers)
      else
        table.sort(newcomers, function(a, b) return a:id() < b:id() end)
        for _, w in ipairs(newcomers) do
          if not place(m, w:id(), hint and hint[w:id()]) then
            wins[w:id()] = nil
            spill = spill or w
          end
        end
      end

      apply(scr, m, wins)
    end
  end
  if spill then overflow(spill) end
  if recheck then
    if syncTimer then syncTimer:stop() end
    syncTimer = hs.timer.doAfter(0.45, function() M.sync() end)
  end
end

local function later(delay, hint)
  hs.timer.doAfter(delay, function() M.sync(hint) end)
end

local function context(w)
  w = w or hs.window.focusedWindow()
  if not w then return end
  local scr = w:screen()
  local key = keyFor(scr)
  if not key then return end
  local m = model[key]
  if not m then return end
  return w, scr, m
end

-- Put a window somewhere specific. `where` = { col, row } or { newcol }.
function M.move(w, where)
  local win, _, m = context(w)
  if not win or not M.tileable(win) then return end
  local id = win:id()
  for _, any in pairs(model) do remove(any, id) end     -- it may have come from another screen
  insert(m, id, where)
  target[id] = nil
  M.sync()
end

-- Super+Shift+Left / Right (dir -1 / +1): move the window one column over.
--   alone in its column -> the column swaps places with its neighbour
--   sharing a column    -> it joins the next column, swaps with the window
--                          there if that column is full, or gets a new column
--                          at the screen edge
function M.send(dir)
  local w, _, m = context()
  if not w or not M.tileable(w) then return end
  local id = w:id()
  local ci, ri = find(m, id)
  if not ci then return end
  local col, k = m.cols[ci], ci + dir
  local alone = #col == 1
  if k < 1 or k > #m.cols then
    if alone or #m.cols >= maxCols(m) then return end
    table.remove(col, ri)
    addColumn(m, (dir < 0) and 1 or (#m.cols + 1), id)
  elseif alone then
    m.cols[ci], m.cols[k] = m.cols[k], m.cols[ci]
    m.weight[ci], m.weight[k] = m.weight[k], m.weight[ci]
  else
    local nb = m.cols[k]
    if #nb < MAX_ROWS then
      table.remove(col, ri)
      table.insert(nb, clamp(ri, 1, #nb + 1), id)
    else
      local r = math.min(ri, #nb)
      col[ri], nb[r] = nb[r], col[ri]
    end
  end
  M.sync()
end

-- Super+Shift+Up / Down: swap with the window above or below.
function M.shift(step)
  local w, _, m = context()
  if not w then return end
  local ci, ri = find(m, w:id())
  if not ci then return end
  local col, j = m.cols[ci], ri + step
  if j < 1 or j > #col then return end
  col[ri], col[j] = col[j], col[ri]
  M.sync()
end

-- Super+F: maximize, and again to go back to its place.
function M.toggleMax(w)
  w = w or hs.window.focusedWindow()
  if not w then return end
  local id, scr = w:id(), w:screen()
  if not scr then return end
  if maxed[id] then
    local back = maxed[id]
    maxed[id] = nil
    if back.frame then                  -- it was floating before
      applying[id] = now(); w:setFrame(back.frame)
    else
      M.sync({ [id] = back })
    end
    save()
    return
  end
  local key = keyFor(scr)
  local m = key and model[key]
  local ci, ri, alone
  if m then ci, ri, alone = remove(m, id) end
  maxed[id] = { col = ci, row = ri, alone = alone, frame = (not ci) and w:frame() or nil }
  target[id] = nil
  applying[id] = now()
  w:setFrame(fullFrame(scr))
  w:raise()
  M.sync()
  save()
end

-- Super+J: side by side <-> stacked.
--   sharing a column  -> the focused window gets its own column to the right
--   alone in a column -> the window in the next column stacks underneath it
function M.toggleSplit()
  local w, _, m = context()
  if not w then return end
  local id = w:id()
  local ci, ri = find(m, id)
  if not ci then return end
  local col = m.cols[ci]
  if #col > 1 then
    if #m.cols >= maxCols(m) then hs.alert.show("No room for another column", 1.2) return end
    table.remove(col, ri)
    addColumn(m, ci + 1, id)
  else
    for _, k in ipairs({ ci + 1, ci - 1 }) do
      local nb = m.cols[k]
      if nb and #nb == 1 then
        table.insert(col, nb[1])
        table.remove(m.cols, k); table.remove(m.weight, k)
        break
      end
    end
  end
  M.sync()
end

-- Super+T: float this window, or put it back in the layout.
function M.toggleFloat()
  local w = hs.window.focusedWindow()
  if not w or not w:isStandard() then return end
  local id = w:id()
  if floating[id] then
    floating[id] = nil
    seen[id] = true
    forced[id] = true
    hs.alert.show("Tiled", 0.8)
  else
    floating[id] = true
    forced[id] = nil
    maxed[id] = nil
    for _, m in pairs(model) do remove(m, id) end
    target[id] = nil
    centre(w, 0.6)
    w:raise()
    hs.alert.show("Floating", 0.8)
  end
  M.sync()
  save()
end

-- Super+- / Super+=: make the focused window's column narrower / wider.
function M.resize(delta)
  local w, _, m = context()
  if not w or #m.cols < 2 then return end
  local ci = find(m, w:id())
  if not ci then return end
  local total = 0
  for i = 1, #m.cols do total = total + m.weight[i] end
  local share = clamp(m.weight[ci] / total + (delta > 0 and 0.05 or -0.05), 0.15, 0.7)
  m.weight[ci] = share / (1 - share) * (total - m.weight[ci])
  M.sync()
end

-- Super+Shift+R: forget this desktop's layout and lay it out again from scratch.
function M.retile()
  for _, scr in ipairs(hs.screen.allScreens()) do
    local key = keyFor(scr)
    if key then model[key] = nil end
  end
  M.sync()
end

-- A window is about to be sent to another desktop: let the others fill its place.
function M.forget(w)
  local id = w and w:id()
  if not id then return end
  leaving[id] = now()
  maxed[id] = nil
  target[id] = nil
  for _, m in pairs(model) do remove(m, id) end
  M.sync()
  hs.timer.doAfter(3.2, function() M.sync() end)   -- in case it never left: place it again
end

function M.spaceChanged()
  lastSpaceChange = now()
  if syncTimer then syncTimer:stop() end
  syncTimer = hs.timer.doAfter(0.9, function() M.sync() end)
end

-- Turn a drop point into a place in the layout for window `id`.
-- Returns { col, row }, { newcol }, or { max = true }.
local function whereAt(scr, m, id, p)
  local s = scr:frame()
  local full = scr:fullFrame()
  local fx, fy = (p.x - s.x) / s.w, (p.y - s.y) / s.h
  if p.y <= s.y + 6 and fx > 1 / 3 and fx < 2 / 3 then return { max = true } end
  if #m.cols == 0 then return { newcol = 1 } end
  local ci = find(m, id)
  local alone = ci and #m.cols[ci] == 1
  local remaining = #m.cols - (alone and 1 or 0)
  local atLeft  = p.x <= full.x + 40
  local atRight = p.x >= full.x + full.w - 40
  if (atLeft or atRight) and fy > 0.2 and fy < 0.8 and remaining < maxCols(m) then
    return { newcol = atLeft and 1 or (remaining + 1) }
  end
  local fr = frames(scr, m)
  local k
  for i, col in ipairs(m.cols) do
    local f = fr[col[1]]
    if p.x >= f.x - GAP and p.x <= f.x + f.w + GAP then k = k or i end
  end
  k = k or (fx < 0.5 and 1 or #m.cols)
  local row = (fy < 0.5) and 1 or 2
  if k == ci then
    if alone then return { newcol = ci } end       -- dropped back on its own column
    return { col = ci, row = row }
  end
  if alone and ci < k then k = k - 1 end           -- its own column disappears when it leaves
  return { col = k, row = row }
end

-- Where window `id` would end up if dropped at `where` (for the outline).
local function previewFrame(scr, m, id, where)
  if where.max then return fullFrame(scr) end
  local copy = { cols = {}, weight = {} }
  for i, col in ipairs(m.cols) do
    copy.cols[i] = {}
    for j, v in ipairs(col) do copy.cols[i][j] = v end
    copy.weight[i] = m.weight[i]
  end
  copy.max = m.max
  remove(copy, id)
  insert(copy, id, where)
  return frames(scr, copy)[id]
end

local outline = hs.canvas.new({ x = 0, y = 0, w = 10, h = 10 })
outline:level(hs.canvas.windowLevels.overlay)
outline[1] = { type = "rectangle", action = "strokeAndFill", roundedRectRadii = { xRadius = 10, yRadius = 10 },
               fillColor = { red = 0.48, green = 0.64, blue = 0.97, alpha = 0.18 },
               strokeColor = { red = 0.48, green = 0.64, blue = 0.97, alpha = 0.95 }, strokeWidth = 3 }
local shownAt = nil
local function showOutline(f)
  local key = f and string.format("%.0f,%.0f,%.0f,%.0f", f.x, f.y, f.w, f.h)
  if key == shownAt then return end
  shownAt = key
  if f then outline:frame(f):show() else outline:hide() end
end

-- A window ended up somewhere other than its place: work out what was meant.
-- `point` is where the mouse was let go (nil when it moved some other way).
local function landed(w, point, pressedAt)
  if not w or not M.tileable(w) then return end
  local id, scr = w:id(), w:screen()
  local key = keyFor(scr)
  local m = key and model[key]
  if not m then return end
  if applying[id] and now() - applying[id] < 0.2 then return end
  local expected = maxed[id] and fullFrame(scr) or target[id]
  local f = w:frame()
  if expected and fits(f, expected) then return end             -- it didn't really move
  local s = scr:frame()
  local grabbedEdge = expected and pressedAt and not maxed[id]
    and not (pressedAt.y <= expected.y + 45 and pressedAt.x >= expected.x and pressedAt.x <= expected.x + expected.w)
  if grabbedEdge then
    -- resized by an edge: give its column that share of the width
    local ci = find(m, id)
    if ci and #m.cols > 1 and math.abs(f.w - expected.w) > 8 then
      local share = clamp(f.w / (s.w - (#m.cols + 1) * GAP), 0.15, 0.7)
      local others = 0
      for i = 1, #m.cols do if i ~= ci then others = others + m.weight[i] end end
      m.weight[ci] = share / (1 - share) * others
      M.log("resize %s column to %.0f%%", appName(w), share * 100)
    end
    target[id] = nil
    M.sync()
    return
  end
  local where
  if point then
    where = whereAt(scr, m, id, point)
  elseif f.w * f.h > 0.8 * s.w * s.h then
    where = { max = true }                         -- maximized some other way
  else
    where = whereAt(scr, m, id, { x = f.x + f.w / 2, y = f.y + f.h / 2 })
  end
  M.log("drop %s at %s -> %s", appName(w),
        point and string.format("%.0f,%.0f", point.x, point.y) or "(moved)",
        where.max and "maximize" or where.newcol and ("new column " .. where.newcol)
          or string.format("column %.0f row %.0f", where.col, where.row))
  if where.max then
    if not maxed[id] then
      local ci, ri, alone = remove(m, id)
      maxed[id] = { col = ci, row = ri, alone = alone }
      target[id] = nil
    end
    applying[id] = now()
    w:setFrame(fullFrame(scr))
    M.sync()
    save()
    return
  end
  if maxed[id] then maxed[id] = nil; save() end
  M.move(w, where)
end

function M.start(h)
  helpers = h or {}
  local T = hs.eventtap.event.types
  local pressedAt = nil
  local drag = nil                      -- { win, scr, m, id } while a tiled window is dragged by its title bar
  local lastDraw = 0
  -- Drags and edge-resizes: draw the outline while dragging, decide when let go.
  M.tap = hs.eventtap.new({ T.leftMouseDown, T.leftMouseDragged, T.leftMouseUp }, function(e)
    local t = e:getType()
    if t == T.leftMouseDown then
      pressedAt = hs.mouse.absolutePosition()
      drag = nil
    elseif t == T.leftMouseDragged then
      if not pressedAt or now() - lastDraw < 0.03 then return false end
      lastDraw = now()
      local p = hs.mouse.absolutePosition()
      if not drag then
        if math.abs(p.x - pressedAt.x) + math.abs(p.y - pressedAt.y) < 8 then return false end
        local w = hs.window.focusedWindow()
        local tf = w and target[w:id()] or (w and maxed[w:id()] and fullFrame(w:screen()))
        if not (w and M.tileable(w) and tf) then drag = false return false end
        if not (pressedAt.y <= tf.y + 45 and pressedAt.x >= tf.x and pressedAt.x <= tf.x + tf.w) then
          drag = false return false     -- grabbed an edge: that's a resize, no outline
        end
        local scr = w:screen()
        local key = keyFor(scr)
        drag = { win = w, scr = scr, m = key and model[key], id = w:id() }
        if not drag.m then drag = false return false end
      end
      if drag then
        local ok, f = pcall(function() return previewFrame(drag.scr, drag.m, drag.id, whereAt(drag.scr, drag.m, drag.id, p)) end)
        showOutline(ok and f or nil)
      end
    else
      showOutline(nil)
      local from, at = pressedAt, hs.mouse.absolutePosition()
      pressedAt, drag = nil, nil
      if from and (math.abs(from.x - at.x) > 3 or math.abs(from.y - at.y) > 3) then
        for _, d in ipairs({ 0.08, 0.3 }) do
          hs.timer.doAfter(d, function() landed(hs.window.focusedWindow(), at, from) end)
        end
      end
    end
    return false                        -- never swallow the click or the drag
  end):start()

  local F = hs.window.filter
  M.filter = F.new()
  M.filter:subscribe({ F.windowCreated, F.windowUnminimized, F.windowUnhidden }, function() later(0.3) end)
  M.filter:subscribe({ F.windowMinimized, F.windowHidden, F.windowNotOnScreen }, function() later(0.5) end)
  M.filter:subscribe(F.windowDestroyed, function(w)
    local ok, id = pcall(function() return w and w:id() end)
    if ok and id then
      floating[id], seen[id], maxed[id], target[id], applying[id] = nil, nil, nil, nil, nil
      missing[id], leaving[id], bounced[id], refit[id], fitTries[id] = nil, nil, nil, nil, nil
      if forced[id] then forced[id] = nil end
      save()
    end
    later(0.25)
  end)
  -- Windows moved some other way (an app resizing itself, another tool's keys)
  -- are deliberately ignored: only your drags and the Super keys change the layout.
  restore()
  -- Keep only the current session in the log: start it afresh after each restart.
  local boot = bootTime()
  if hs.settings.get("omamac.logBoot") ~= boot then
    local f = io.open(LOG, "w")
    if f then f:close() end
    os.remove(LOG .. ".old")
    hs.settings.set("omamac.logBoot", boot)
  end
  M.log("layout started")
  later(1)
end

-- For checking from the Hammerspoon console: "desktop [A,B | C | D]".
function M.describe()
  local out = {}
  for key, m in pairs(model) do
    local cols = {}
    for _, col in ipairs(m.cols) do
      local names = {}
      for _, id in ipairs(col) do
        local w = hs.window.get(id)
        table.insert(names, w and appName(w) or ("#" .. id))
      end
      table.insert(cols, table.concat(names, ","))
    end
    table.insert(out, key .. " [" .. table.concat(cols, " | ") .. "]")
  end
  table.sort(out)
  return table.concat(out, "\n")
end

return M
