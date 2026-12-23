-- Simulador minimo de la API Lua de Cheat Engine para probar la tabla fuera
-- de Windows. No es CE: solo reproduce el comportamiento que usa FC27.
MOCK = {mem = {}, messages = {}, timers = {}, symbols = {}, buttons = {},
        opened = 0, procs = {}, memrecs = {}, inputs = {}}

vtByte, vtWord, vtDword, vtQword, vtSingle, vtDouble = 0, 1, 2, 3, 4, 5
soUnknownValue, soExactValue, soIncreasedValue, soDecreasedValue, soChanged, soUnchanged, soValueBetween =
  0, 1, 2, 3, 4, 5, 6
rtRounded, rtTruncated, rtExtremerounded = 0, 1, 2
fsmAligned, caFree = 1, 2

local SIZE = {[vtByte]=1, [vtWord]=2, [vtDword]=4, [vtQword]=8, [vtSingle]=4, [vtDouble]=8}
local FMT  = {[vtByte]="<I1", [vtWord]="<I2", [vtDword]="<i4", [vtQword]="<i8", [vtSingle]="<f", [vtDouble]="<d"}

-- ---------- memoria ----------
function MOCK.map(base, size) for a = base, base + size - 1 do MOCK.mem[a] = MOCK.mem[a] or 0 end end
local function raw(a, n)
  local t = {}
  for i = 0, n - 1 do
    local b = MOCK.mem[a + i]
    if b == nil then return nil end
    t[#t + 1] = string.char(b)
  end
  return table.concat(t)
end
local function put(a, s)
  for i = 1, #s do
    if MOCK.mem[a + i - 1] == nil then return false end
  end
  for i = 1, #s do MOCK.mem[a + i - 1] = s:byte(i) end
  return true
end
function MOCK.get(a, vt) local s = raw(a, SIZE[vt]); return s and (string.unpack(FMT[vt], s)) end
function MOCK.set(a, vt, v)
  if vt == vtDword and v > 0x7FFFFFFF then v = v - 0x100000000 end
  return put(a, string.pack(FMT[vt], v))
end

function readBytes(a, n, asTable)
  local s = raw(a, n)
  if not s then return nil end
  local t = {s:byte(1, -1)}
  if asTable then return t end
  return table.unpack(t)
end
function writeBytes(a, ...)
  local args = {...}
  if type(args[1]) == "table" then args = args[1] end
  local s = {}
  for i, b in ipairs(args) do s[i] = string.char(b & 0xFF) end
  return put(a, table.concat(s))
end
function readSmallInteger(a) return MOCK.get(a, vtWord) end
function readInteger(a) return MOCK.get(a, vtDword) end
function readQword(a) return MOCK.get(a, vtQword) end
function readFloat(a) return MOCK.get(a, vtSingle) end
function readDouble(a) return MOCK.get(a, vtDouble) end
function writeSmallInteger(a, v) return MOCK.set(a, vtWord, v) end
function writeInteger(a, v) return MOCK.set(a, vtDword, v) end
function writeQword(a, v) return MOCK.set(a, vtQword, v) end
function writeFloat(a, v) return MOCK.set(a, vtSingle, v) end
function writeDouble(a, v) return MOCK.set(a, vtDouble, v) end

-- ---------- proceso / simbolos / varios ----------
function getProcessIDFromProcessName(name)
  for pid, n in pairs(MOCK.procs) do if n:lower() == tostring(name):lower() then return pid end end
  return nil
end
function getProcesslist() local t = {}; for pid, n in pairs(MOCK.procs) do t[pid] = n end; return t end
function openProcess(p)
  if type(p) == "number" and MOCK.procs[p] then MOCK.opened = p; return end
  local pid = getProcessIDFromProcessName(p); if pid then MOCK.opened = pid end
end
function getOpenedProcessID() return MOCK.opened end
function reinitializeSymbolhandler() end
function registerSymbol(n, a) MOCK.symbols[n] = tonumber(a, 16) end
function unregisterSymbol(n) MOCK.symbols[n] = nil end
function getTempFolder() return MOCK.tmp or "/tmp/" end
function getCEVersion() return 7.5 end
function processMessages() end
function showMessage(m) MOCK.messages[#MOCK.messages + 1] = tostring(m) end
function inputQuery(_, _, d) local v = table.remove(MOCK.inputs, 1); if v == nil then return d end; return v end

-- ---------- timers ----------
function createTimer(_, enabled)
  local t = {Interval = 1000, Enabled = (enabled ~= false), destroyed = false}
  function t.destroy() t.destroyed = true; t.Enabled = false end
  MOCK.timers[#MOCK.timers + 1] = t
  return t
end
function MOCK.tick()
  local list = {}
  for _, t in ipairs(MOCK.timers) do list[#list + 1] = t end
  for _, t in ipairs(list) do
    if t.Enabled and not t.destroyed and t.OnTimer then t.OnTimer(t) end
  end
end
function MOCK.liveTimers()
  local n = 0
  for _, t in ipairs(MOCK.timers) do if not t.destroyed then n = n + 1 end end
  return n
end

-- ---------- MemScan / FoundList ----------
function createMemScan()
  local ms = {results = {}, prev = {}, attachedFoundlist = nil, LastScanWasRegionScan = false}
  local function detach()
    local fl = ms.attachedFoundlist
    if fl then
      if fl.destroyed then error("ACCESS VIOLATION: attachedFoundlist destruida") end
      fl.deinitialize()
    end
  end
  function ms.newScan() detach(); ms.results, ms.prev = {}, {}; ms.LastScanWasRegionScan = false end
  function ms.firstScan(opt, vt, _, input, input2, _, _, _, _, align)
    detach()
    ms.vt = vt
    local step = tonumber(align) or 1
    local addrs = {}
    for a in pairs(MOCK.mem) do if a % step == 0 then addrs[#addrs + 1] = a end end
    table.sort(addrs)
    ms.results, ms.prev = {}, {}
    for _, a in ipairs(addrs) do
      local v = MOCK.get(a, vt)
      if v ~= nil then
        if opt == soUnknownValue or v == tonumber(input)
           or (opt == soValueBetween and v >= tonumber(input) and v <= tonumber(input2)) then
          ms.results[#ms.results + 1] = a; ms.prev[a] = v
        end
      end
    end
    ms.LastScanWasRegionScan = (opt == soUnknownValue)
  end
  function ms.nextScan(opt, _, input, input2)
    detach()
    local keep, prev = {}, {}
    for _, a in ipairs(ms.results) do
      local v, p = MOCK.get(ms.results and a, ms.vt), ms.prev[a]
      local ok = v ~= nil and (
        (opt == soExactValue and v == tonumber(input)) or
        (opt == soValueBetween and v >= tonumber(input) and v <= tonumber(input2)) or
        (opt == soIncreasedValue and v > p) or (opt == soDecreasedValue and v < p) or
        (opt == soChanged and v ~= p) or (opt == soUnchanged and v == p))
      if ok then keep[#keep + 1] = a; prev[a] = v end
    end
    ms.results, ms.prev = keep, prev
    ms.LastScanWasRegionScan = false
  end
  function ms.waitTillDone() return true end
  return ms
end

function createFoundList(ms)
  local fl = {inited = false, destroyed = false}
  ms.attachedFoundlist = fl
  local function check() if fl.destroyed then error("ACCESS VIOLATION: foundlist destruida") end end
  function fl.initialize() check(); fl.inited = true end
  function fl.deinitialize() check(); fl.inited = false end
  function fl.destroy() fl.destroyed = true end
  fl.Address = setmetatable({}, {__index = function(_, i)
    check(); assert(fl.inited, "foundlist sin initialize")
    local a = ms.results[i + 1]; return a and string.format("%X", a)
  end})
  fl.Value = setmetatable({}, {__index = function(_, i)
    local a = ms.results[i + 1]; return a and tostring(MOCK.get(a, ms.vt))
  end})
  return setmetatable(fl, {__index = function(_, k)
    if k == "Count" then check(); return fl.inited and #ms.results or 0 end
  end})
end

-- ---------- Address list ----------
local function newMemrec(props)
  local mr = props or {}
  mr.Active = mr.Active or false
  return mr
end
function getAddressList()
  local al = {}
  function al.getMemoryRecord(i) return MOCK.memrecs[i + 1] end
  function al.createMemoryRecord() local m = newMemrec(); MOCK.memrecs[#MOCK.memrecs + 1] = m; return m end
  return setmetatable(al, {__index = function(_, k)
    if k == "Count" then return #MOCK.memrecs end
    if type(k) == "number" then return MOCK.memrecs[k + 1] end
  end})
end

-- ---------- GUI ----------
local function newStrings()
  local items = {}
  local s = {}
  function s.add(x) items[#items + 1] = x; return #items - 1 end
  function s.clear() items = {} end
  return setmetatable(s, {
    __index = function(_, k)
      if k == "Count" then return #items end
      if type(k) == "number" then return items[k + 1] end
    end,
    __newindex = function(_, k, v)
      if type(k) == "number" then
        assert(k >= 0 and k < #items, "Strings: indice fuera de rango " .. k)
        items[k + 1] = v
      else rawset(s, k, v) end
    end})
end
local function control(kind)
  local d = {kind = kind, Caption = "", Text = "", ItemIndex = -1}
  local o = {}
  function d.destroy() d.destroyed = true end
  function d.show() d.visible = true end
  if kind == "combo" or kind == "list" then d.Items = newStrings() end
  if kind == "memo" then d.Lines = {Text = ""} end
  return setmetatable(o, {
    __index = function(_, k)
      if k == "Text" and kind == "combo" then return d.Items[d.ItemIndex] or "" end
      return d[k]
    end,
    __newindex = function(_, k, v)
      d[k] = v
      if k == "Caption" and kind == "button" then MOCK.buttons[v] = o end
    end})
end
function createForm() local f = control("form"); MOCK.forms = MOCK.forms or {}; MOCK.forms[#MOCK.forms + 1] = f; MOCK.form = f; return f end
function createLabel() return control("label") end
function createEdit() return control("edit") end
function createButton() return control("button") end
function createComboBox() return control("combo") end
function createListBox() return control("list") end
function createGroupBox() return control("group") end
function createMemo() return control("memo") end
function MOCK.bytes(a, t) for i, b in ipairs(t) do MOCK.mem[a + i - 1] = b end end

function MOCK.click(caption)
  local b = MOCK.buttons[caption]
  assert(b, "no existe el boton " .. caption)
  b.OnClick(b)
end
function MOCK.lastMessage() return MOCK.messages[#MOCK.messages] end

-- ---------- menu principal de CE ----------
local function menuItem()
  local d = {Caption = "", children = {}}
  local o = {}
  function d.add(mi) d.children[#d.children + 1] = mi end
  function d.delete(i) table.remove(d.children, i + 1) end
  return setmetatable(o, {
    __index = function(_, k)
      if k == "Count" then return #d.children end
      if type(k) == "number" then return d.children[k + 1] end
      return d[k]
    end,
    __newindex = function(_, k, v) d[k] = v end})
end
MOCK.mainMenu = {Items = menuItem()}
function getMainForm() return {Menu = MOCK.mainMenu} end
function createMenuItem() return menuItem() end
function MOCK.menuItem(path)
  local node = MOCK.mainMenu.Items
  for name in path:gmatch("[^/]+") do
    local found
    for i = 0, node.Count - 1 do if node[i].Caption == name then found = node[i] end end
    if not found then return nil end
    node = found
  end
  return node
end

-- Simula marcar la casilla de una entrada (como hace CE)
function MOCK.check(id)
  for _, mr in ipairs(MOCK.memrecs) do
    if mr.ID == id then
      if mr.OnActivate and mr.OnActivate(mr, true, false) == false then return "cancelado" end
      mr.Active = true
      return "activado"
    end
  end
  error("no existe la entrada " .. id)
end
