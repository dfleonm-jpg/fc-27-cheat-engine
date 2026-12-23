-- ============================================================
-- FC27 OFFLINE - Toolkit para Modo Carrera (uso personal, sin conexion)
--
-- Flujo: CONECTAR -> BUSCAR -> REFINAR (exacto / aumento / disminuyo /
-- cambio / sin cambio) -> seleccionar resultado -> ASIGNAR a un campo.
-- Las direcciones se encuentran escaneando; no hay offsets inventados.
--
-- FC27.FIELDS lo genera tools/build_ct.py a partir de src/fields.json y se
-- inserta antes de este archivo en FC27.CT.
-- ============================================================
FC27 = FC27 or {}
FC27.VERSION = "6.1"

-- ------------------------------------------------------------
-- Limpieza si la tabla se recarga con CE abierto
-- ------------------------------------------------------------
if FC27.stopMirror then pcall(FC27.stopMirror) end
if FC27.ui and FC27.ui.timer then pcall(function() FC27.ui.timer.destroy() end) end
if FC27.panel then pcall(function() FC27.panel.destroy() end) end
FC27.refreshResults = nil
FC27.panel, FC27.ui = nil, nil
-- Un MemScan de una carga anterior puede tener una FoundList rota enlazada:
-- no se reutiliza nunca.
FC27.ms, FC27.fl, FC27.scanActive, FC27.scanType, FC27.regionScan = nil, nil, false, nil, false

-- ------------------------------------------------------------
-- Campos y configuracion
-- ------------------------------------------------------------
FC27.FIELDS = FC27.FIELDS or {}
local FIELDS = FC27.FIELDS          -- lista ordenada {key, label, type, default}
local FIELD = {}                    -- key -> field
for _, f in ipairs(FIELDS) do FIELD[f.key] = f end

local cfg = FC27.cfg or {}
FC27.cfg = cfg
cfg.process = cfg.process or "FC27.exe"
cfg.pid = cfg.pid or 0
cfg.direct = cfg.direct or {}       -- key -> direccion (numero)
cfg.types = cfg.types or {}         -- key -> tipo con el que se encontro
cfg.val = cfg.val or {}             -- key -> valor a aplicar
for _, f in ipairs(FIELDS) do
  if cfg.val[f.key] == nil then cfg.val[f.key] = f.default end
end

FC27.symbols = FC27.symbols or {}

local SCAN_LIMIT_SHOW = 200          -- maximo de resultados listados
local AUTO_REFRESH_MS = 1000

-- ------------------------------------------------------------
-- Tipos de dato
-- ------------------------------------------------------------
local TYPES = {
  ["Byte"]    = {vt = vtByte,   size = 1, align = "1", int = true, min = 0, max = 0xFF,
                 read = function(a) local t = readBytes(a, 1, true); return t and t[1] end,
                 write = function(a, v) return writeBytes(a, v) end},
  ["2 Bytes"] = {vt = vtWord,   size = 2, align = "2", int = true, min = 0, max = 0xFFFF,
                 read = function(a) return readSmallInteger(a) end,
                 write = function(a, v) return writeSmallInteger(a, v) end},
  ["4 Bytes"] = {vt = vtDword,  size = 4, align = "4", int = true, min = -0x80000000, max = 0xFFFFFFFF,
                 read = function(a) return readInteger(a) end,
                 write = function(a, v) return writeInteger(a, v) end},
  ["8 Bytes"] = {vt = vtQword,  size = 8, align = "4", int = true,
                 read = function(a) return readQword(a) end,
                 write = function(a, v) return writeQword(a, v) end},
  ["Float"]   = {vt = vtSingle, size = 4, align = "4", int = false,
                 read = function(a) return readFloat(a) end,
                 write = function(a, v) return writeFloat(a, v) end},
  ["Double"]  = {vt = vtDouble, size = 8, align = "4", int = false,
                 read = function(a) return readDouble(a) end,
                 write = function(a, v) return writeDouble(a, v) end},
}
local TYPE_ORDER = {"Byte", "2 Bytes", "4 Bytes", "8 Bytes", "Float", "Double"}

local function fieldType(key)
  return cfg.types[key] or (FIELD[key] and FIELD[key].type) or "4 Bytes"
end

-- ------------------------------------------------------------
-- Utilidades
-- ------------------------------------------------------------
local function hex(a) return string.format("%X", a) end

local function setStatus(txt)
  FC27.status = tostring(txt)
  if FC27.ui and FC27.ui.status then
    pcall(function() FC27.ui.status.Caption = "Estado: " .. FC27.status end)
    pcall(processMessages)
  end
end

local function reportError(err)
  setStatus("Error: " .. tostring(err))
  showMessage("FC27 error Lua:\n" .. tostring(err))
end

-- Envuelve un manejador para que un error de Lua se muestre como mensaje.
local function safe(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then reportError(err) end
  end
end

-- Ejecuta fn en el hilo principal un instante despues, fuera del script
-- Auto Assembler que la lanzo. Abrir procesos o recargar simbolos mientras
-- CE ensambla un script puede provocar access violation.
-- Si se pasa la entrada (memrec), se desmarca al terminar (accion de un clic).
function FC27.defer(fn, mr)
  local t = createTimer(nil, false)
  t.Interval = 30
  t.OnTimer = function(timer)
    timer.destroy()
    local ok, err = pcall(fn)
    if not ok then reportError(err) end
    if mr then pcall(function() mr.Active = false end) end
  end
  t.Enabled = true
end

local function openedPid()
  local ok, pid = pcall(getOpenedProcessID)
  return (ok and pid) or 0
end

local function isReadable(a, size)
  if not a or a <= 0 then return false end
  local ok, t = pcall(readBytes, a, size or 1, true)
  return ok and type(t) == "table" and #t == (size or 1)
end

local function readTyped(a, typeName)
  local t = TYPES[typeName]
  if not t or not isReadable(a, t.size) then return nil end
  local ok, v = pcall(t.read, a)
  if ok then return v end
  return nil
end

-- Convierte texto a numero valido para el tipo. Devuelve numero o nil, error.
local function parseValue(text, typeName)
  local t = TYPES[typeName]
  if not t then return nil, "tipo desconocido: " .. tostring(typeName) end
  local s = tostring(text or ""):gsub("%s", ""):gsub(",", ".")
  local v = tonumber(s)
  if not v then return nil, "'" .. tostring(text) .. "' no es un numero" end
  if t.int then
    if v ~= math.floor(v) then return nil, typeName .. " solo admite enteros" end
    if t.min and (v < t.min or v > t.max) then
      return nil, string.format("%s admite de %d a %d", typeName, t.min, t.max)
    end
    v = math.floor(v)
  end
  return v
end

local function writeTyped(a, typeName, value)
  local t = TYPES[typeName]
  if not t then return false, "tipo desconocido" end
  if not isReadable(a, t.size) then return false, "direccion no legible" end
  local v, err = parseValue(value, typeName)
  if v == nil then return false, err end
  local ok, res = pcall(t.write, a, v)
  if not ok then return false, tostring(res) end
  if res == false then return false, "escritura rechazada" end
  return true
end

local function formatValue(v, typeName)
  if v == nil then return "??" end
  if TYPES[typeName] and not TYPES[typeName].int then
    return string.format("%.4g", v)
  end
  return tostring(v)
end

-- ------------------------------------------------------------
-- Sesion: guarda direcciones en %TEMP% para recuperarlas si se recarga la
-- tabla o se reinicia CE con el juego aun abierto (mismo PID).
-- ------------------------------------------------------------
local function sessionFile()
  local ok, dir = pcall(getTempFolder)
  if not ok or not dir or dir == "" then dir = os.getenv("TEMP") or "." end
  if not dir:match("[\\/]$") then dir = dir .. "\\" end
  return dir .. "fc27_session.txt"
end

function FC27.saveSession()
  local pid = openedPid()
  if pid == 0 then return end
  local fh = io.open(sessionFile(), "w")
  if not fh then return end
  fh:write("pid=", pid, "\n")
  for _, f in ipairs(FIELDS) do
    local a = cfg.direct[f.key]
    if a then fh:write(f.key, "=", hex(a), ",", fieldType(f.key), "\n") end
  end
  fh:close()
end

local function loadSession(pid)
  local fh = io.open(sessionFile(), "r")
  if not fh then return 0 end
  local filePid = tonumber((fh:read("*l") or ""):match("^pid=(%d+)"))
  if filePid ~= pid then fh:close(); return 0 end
  local n = 0
  for line in fh:lines() do
    local key, a, typeName = line:match("^([%w_]+)=(%x+),(.+)$")
    if key and FIELD[key] and TYPES[typeName] then
      cfg.direct[key] = tonumber(a, 16)
      cfg.types[key] = typeName
      n = n + 1
    end
  end
  fh:close()
  return n
end

-- ------------------------------------------------------------
-- Proceso
-- ------------------------------------------------------------
local function findGamePid()
  local ok, pid = pcall(getProcessIDFromProcessName, cfg.process)
  if ok and pid and pid ~= 0 then return pid, cfg.process end
  -- Busca algo que parezca el ejecutable de FC27 (p. ej. "FC27_Trial.exe")
  local okL, list = pcall(getProcesslist)
  if okL and type(list) == "table" then
    for p, name in pairs(list) do
      local n = tostring(name):lower()
      if n:match("^fc%s?27.*%.exe$") then
        local pid = type(p) == "number" and p or tonumber(p, 16)
        if pid and pid ~= 0 then return pid, name end
      end
    end
  end
  return 0, nil
end

local function forgetAddresses()
  for i = 1, #FC27.symbols do pcall(unregisterSymbol, FC27.symbols[i]) end
  FC27.symbols = {}
  cfg.direct, cfg.types = {}, {}
end

function FC27.connect(silent)
  local pid, name = findGamePid()
  if pid == 0 then
    setStatus("No se encontro " .. cfg.process .. ". Abre el juego (o cambia el nombre del proceso).")
    if not silent then showMessage("FC27: " .. FC27.status) end
    return false
  end
  if name then cfg.process = name end

  if openedPid() ~= pid then
    local ok, err = pcall(openProcess, pid)
    if not ok or openedPid() ~= pid then
      setStatus("No se pudo abrir " .. cfg.process .. ": " .. tostring(err or "acceso denegado"))
      if not silent then showMessage("FC27: " .. FC27.status) end
      return false
    end
    pcall(reinitializeSymbolhandler)
  end

  local extra = ""
  if cfg.pid ~= pid then
    -- Juego nuevo: las direcciones anteriores ya no valen.
    forgetAddresses()
    cfg.pid = pid
    local restored = loadSession(pid)
    if restored > 0 then extra = "; " .. restored .. " direcciones recuperadas de la sesion" end
    FC27.register(true)
  end

  setStatus("Conectado a " .. cfg.process .. " (PID " .. pid .. ")" .. extra)
  if not silent then showMessage("FC27: " .. FC27.status) end
  return true
end

local function requireGame()
  if openedPid() ~= 0 and openedPid() == cfg.pid then return true end
  return FC27.connect(true)
end

-- ------------------------------------------------------------
-- Simbolos y entradas de la tabla
-- ------------------------------------------------------------
-- Ajusta el tipo de las entradas FC27_<campo> de la tabla al tipo real.
local function syncMemrecTypes()
  local okA, al = pcall(getAddressList)
  if not okA or not al then return end
  for i = 0, al.Count - 1 do
    local mr = al.getMemoryRecord(i)
    local key = tostring(mr.Address or ""):match("^FC27_([%w_]+)$")
    if key and FIELD[key] and cfg.types[key] and TYPES[cfg.types[key]] then
      pcall(function()
        if mr.Type ~= TYPES[cfg.types[key]].vt then mr.Type = TYPES[cfg.types[key]].vt end
      end)
    end
  end
end

function FC27.register(silent)
  if openedPid() == 0 then
    setStatus("No hay proceso abierto; no se registraron direcciones.")
    return false
  end
  for i = 1, #FC27.symbols do pcall(unregisterSymbol, FC27.symbols[i]) end
  FC27.symbols = {}

  local bad = 0
  for _, f in ipairs(FIELDS) do
    local a = cfg.direct[f.key]
    if a then
      if isReadable(a, TYPES[fieldType(f.key)].size) then
        local name = "FC27_" .. f.key
        if pcall(registerSymbol, name, hex(a), true) then
          FC27.symbols[#FC27.symbols + 1] = name
        end
      else
        bad = bad + 1
      end
    end
  end
  syncMemrecTypes()

  local msg = "Simbolos registrados: " .. #FC27.symbols
  if bad > 0 then msg = msg .. " (" .. bad .. " direcciones ya no son legibles)" end
  if not silent then setStatus(msg) end
  return true
end

local function addrOf(key)
  local a = cfg.direct[key]
  if a and isReadable(a, TYPES[fieldType(key)].size) then return a end
  return nil
end

-- ------------------------------------------------------------
-- Escritura de valores
-- ------------------------------------------------------------
function FC27.writeField(key, value)
  if not FIELD[key] then return false, "campo desconocido: " .. tostring(key) end
  local a = cfg.direct[key]
  if not a then return false, key .. " no tiene direccion asignada" end
  return writeTyped(a, fieldType(key), value)
end

function FC27.apply(silent)
  if not requireGame() then
    if not silent then showMessage("FC27: conecta el juego primero.") end
    return 0
  end
  local ok, failed, lines = 0, 0, {}
  for _, f in ipairs(FIELDS) do
    local v = cfg.val[f.key]
    if cfg.direct[f.key] and v ~= nil then
      local good, err = FC27.writeField(f.key, v)
      if good then ok = ok + 1
      else
        failed = failed + 1
        lines[#lines + 1] = "  " .. f.key .. ": " .. tostring(err)
      end
    end
  end
  setStatus(ok .. " campos escritos; " .. failed .. " con error.")
  if not silent then
    local msg = "FC27: " .. FC27.status
    if ok + failed == 0 then msg = msg .. "\nNo hay campos asignados todavia. Usa BUSCAR y ASIGNAR." end
    if failed > 0 then msg = msg .. "\n" .. table.concat(lines, "\n") end
    showMessage(msg)
  end
  return ok
end

-- ------------------------------------------------------------
-- Espejo: copia potencial/OVR real a los de la UI y fija Interes = 1
-- ------------------------------------------------------------
function FC27.startMirror()
  if FC27.mirrorTimer then return true end
  if not requireGame() then
    showMessage("FC27: conecta el juego antes de activar el espejo.")
    return false
  end
  local pairsToCopy = {}
  for _, p in ipairs({{"RealPotential", "DisplayPotential"}, {"RealOvr", "DisplayOvr"}}) do
    if cfg.direct[p[1]] and cfg.direct[p[2]] then pairsToCopy[#pairsToCopy + 1] = p end
  end
  local hasInterest = cfg.direct.Interest ~= nil
  if #pairsToCopy == 0 and not hasInterest then
    showMessage("FC27: asigna primero RealPotential + DisplayPotential, RealOvr + DisplayOvr o Interest.")
    return false
  end

  local pid = cfg.pid
  FC27.mirrorTimer = createTimer(nil, false)
  FC27.mirrorTimer.Interval = 250
  FC27.mirrorTimer.OnTimer = function()
    local ok = pcall(function()
      if openedPid() ~= pid then
        FC27.stopMirror()
        setStatus("Espejo detenido: el juego se cerro o cambio.")
        return
      end
      for _, p in ipairs(pairsToCopy) do
        local s, d = addrOf(p[1]), addrOf(p[2])
        if s and d then
          local v = readTyped(s, fieldType(p[1]))
          if v ~= nil and readTyped(d, fieldType(p[2])) ~= v then
            writeTyped(d, fieldType(p[2]), v)
          end
        end
      end
      if hasInterest then
        local a = addrOf("Interest")
        if a and readTyped(a, fieldType("Interest")) ~= 1 then
          writeTyped(a, fieldType("Interest"), 1)
        end
      end
    end)
    if not ok then
      FC27.stopMirror()
      setStatus("Espejo detenido por error de memoria.")
    end
  end
  FC27.mirrorTimer.Enabled = true
  setStatus("Espejo activo (" .. #pairsToCopy .. " pares" .. (hasInterest and " + interes" or "") .. ").")
  return true
end

function FC27.stopMirror()
  if not FC27.mirrorTimer then return end
  pcall(function() FC27.mirrorTimer.destroy() end)
  FC27.mirrorTimer = nil
  setStatus("Espejo detenido.")
end

-- ------------------------------------------------------------
-- Diagnostico
-- ------------------------------------------------------------
function FC27.diagnose()
  FC27.connect(true)
  local okV, ver = pcall(getCEVersion)
  local lines = {
    "FC27 toolkit v" .. FC27.VERSION .. "  |  Cheat Engine " .. tostring(okV and ver or "?"),
    "Estado: " .. tostring(FC27.status),
    "Proceso: " .. tostring(cfg.process) .. "  PID abierto: " .. openedPid(),
    "Simbolos registrados: " .. #FC27.symbols,
    "Escaneo: " .. (FC27.fl and (FC27.fl.Count .. " resultados (" .. tostring(FC27.scanType) .. ")") or "ninguno"),
    "Espejo: " .. (FC27.mirrorTimer and "activo" or "inactivo"),
    "Campos asignados:",
  }
  local any = false
  for _, f in ipairs(FIELDS) do
    local a = cfg.direct[f.key]
    if a then
      any = true
      local typeName = fieldType(f.key)
      local v = readTyped(a, typeName)
      lines[#lines + 1] = string.format("  %s = %s [%s] valor %s", f.key, hex(a), typeName,
        v ~= nil and formatValue(v, typeName) or "NO LEGIBLE")
    end
  end
  if not any then lines[#lines + 1] = "  (ninguno)" end
  showMessage(table.concat(lines, "\n"))
end

-- ------------------------------------------------------------
-- Escaner
-- ------------------------------------------------------------
-- La FoundList se crea una vez por MemScan y NO se destruye: CE guarda un
-- puntero a ella (attachedFoundlist) y lo usa antes de cada escaneo. Si se
-- destruye, REFINAR da access violation.
local function getMemScan()
  if not FC27.ms then
    FC27.ms = createMemScan()
    FC27.fl = nil
  end
  return FC27.ms
end

local function collectResults(ms)
  if not FC27.fl then
    local ok, fl = pcall(createFoundList, ms)
    if not ok or not fl then
      setStatus("Error creando lista de resultados: " .. tostring(fl))
      return
    end
    FC27.fl = fl
  end
  FC27.fl.initialize()
  FC27.scanActive = true
  local okR, region = pcall(function() return ms.LastScanWasRegionScan end)
  FC27.regionScan = okR and region == true
  if FC27.regionScan then
    if FC27.refreshResults then FC27.refreshResults(true) end
    setStatus("Valor desconocido guardado. Cambia el valor en el juego y usa AUMENTO / DISMINUYO / CAMBIO.")
    return
  end
  if FC27.refreshResults then FC27.refreshResults(true) end
  local n = FC27.fl.Count
  local hint = ""
  if n == 0 then hint = " Prueba otro tipo de dato o vuelve a BUSCAR."
  elseif n > 1 then hint = " Cambia el valor en el juego y REFINA." end
  setStatus("Escaneo listo: " .. n .. " resultados (" .. FC27.scanType .. ")." .. hint)
end

-- option: soExactValue o soUnknownValue
function FC27.firstScan(valText, typeName, option)
  option = option or soExactValue
  if not requireGame() then
    showMessage("FC27: abre el juego primero antes de buscar.")
    return
  end
  local t = TYPES[typeName]
  if not t then showMessage("FC27: tipo de dato no valido.") return end
  local input = ""
  if option ~= soUnknownValue then
    local v, err = parseValue(valText, typeName)
    if v == nil then showMessage("FC27: " .. err) return end
    input = tostring(v)
  end

  local ms = getMemScan()
  ms.OnScanDone = nil
  ms.newScan()
  FC27.scanType = typeName
  FC27.scanActive = false
  setStatus((option == soUnknownValue and "Buscando valor desconocido" or ("Buscando " .. input))
    .. " (" .. typeName .. ")... espera")
  ms.firstScan(
    option, t.vt, rtRounded, input, "",
    0, 0x00007fffffffffff, "+W-C", fsmAligned, t.align,
    false, true, false, false
  )
  ms.waitTillDone()
  collectResults(ms)
end

function FC27.nextScan(option, valText)
  if not FC27.ms or not FC27.scanActive then
    showMessage("FC27: haz primero un BUSCAR antes de refinar.")
    return
  end
  local input = ""
  if option == soExactValue then
    local v, err = parseValue(valText, FC27.scanType)
    if v == nil then showMessage("FC27: " .. err) return end
    input = tostring(v)
  end
  FC27.ms.OnScanDone = nil
  setStatus("Refinando resultados... espera")
  FC27.ms.nextScan(
    option, rtRounded, input, "",
    false, true, false, false, false, ""
  )
  FC27.ms.waitTillDone()
  collectResults(FC27.ms)
end

function FC27.scanMoney(v)
  FC27.firstScan(v, "4 Bytes", soExactValue)
end

function FC27.scanPreview()
  if FC27.panel then
    if FC27.refreshResults then FC27.refreshResults(true) end
    FC27.panel.show()
  else
    FC27.menu()
  end
end

local function resultAddress(index)
  if not FC27.fl or not FC27.scanActive then return nil, "haz BUSCAR primero" end
  if FC27.regionScan then return nil, "tras BUSCAR DESCONOCIDO tienes que REFINAR al menos una vez" end
  if index < 0 or index >= FC27.fl.Count then return nil, "no hay resultado #" .. (index + 1) end
  local a = tonumber(FC27.fl.Address[index], 16)
  if not a or a == 0 then return nil, "direccion no valida" end
  return a
end

-- index empieza en 0 (resultado 1 = index 0)
function FC27.scanAssign(index, key, silent)
  if not FIELD[key] then showMessage("FC27: campo desconocido: " .. tostring(key)) return false end
  local a, err = resultAddress(index)
  if not a then showMessage("FC27: " .. err) return false end
  cfg.direct[key] = a
  cfg.types[key] = FC27.scanType
  FC27.register(true)
  FC27.saveSession()
  setStatus(key .. " = " .. hex(a) .. " [" .. FC27.scanType .. "]. Ya puedes editarlo en la tabla.")
  if not silent then showMessage("FC27: " .. FC27.status) end
  return true
end

-- Anade el resultado como entrada nueva al final de la tabla.
function FC27.addResultToTable(index, description)
  local a, err = resultAddress(index)
  if not a then showMessage("FC27: " .. err) return end
  local mr = getAddressList().createMemoryRecord()
  mr.Description = description or ("FC27 " .. hex(a))
  mr.Address = hex(a)
  mr.Type = TYPES[FC27.scanType].vt
  setStatus("Anadido a la tabla: " .. mr.Description .. " (" .. hex(a) .. ")")
end

-- ------------------------------------------------------------
-- Interfaz
-- ------------------------------------------------------------
local function mk(ctor, parent, left, top, width, height, caption)
  local o = ctor(parent)
  o.Left, o.Top = left, top
  if width then o.Width = width end
  if height then o.Height = height end
  if caption then o.Caption = caption end
  return o
end

local function button(parent, left, top, width, caption, fn)
  local b = mk(createButton, parent, left, top, width, 26, caption)
  b.OnClick = safe(fn)
  return b
end

local function combo(parent, left, top, width, items, index)
  local cb = mk(createComboBox, parent, left, top, width)
  for _, s in ipairs(items) do cb.Items.add(s) end
  cb.Style = "csDropDownList"
  cb.ItemIndex = index or 0
  return cb
end

local function stopAutoRefresh()
  if FC27.ui and FC27.ui.timer then
    pcall(function() FC27.ui.timer.destroy() end)
    FC27.ui.timer = nil
  end
end

function FC27.menu()
  if FC27.panel then pcall(function() FC27.panel.destroy() end) end
  stopAutoRefresh()

  local f = createForm(false)
  f.Caption = "FC27 - Toolkit offline v" .. FC27.VERSION
  f.Width, f.Height = 680, 600
  f.Position = "poScreenCenter"
  f.BorderStyle = "bsSingle"
  FC27.panel = f
  local ui = {}
  FC27.ui = ui

  ui.status = mk(createLabel, f, 12, 10, 650, nil, "Estado: listo")

  -- Proceso
  mk(createLabel, f, 12, 40, nil, nil, "Proceso:")
  local eProc = mk(createEdit, f, 70, 36, 150)
  eProc.Text = cfg.process
  button(f, 228, 34, 100, "CONECTAR", function()
    local name = eProc.Text:gsub("^%s+", ""):gsub("%s+$", "")
    if name ~= "" and name ~= cfg.process then cfg.process = name; cfg.pid = 0 end
    FC27.connect(false)
    eProc.Text = cfg.process
  end)
  button(f, 336, 34, 110, "DIAGNOSTICO", FC27.diagnose)
  button(f, 454, 34, 210, "APLICAR VALORES POR DEFECTO", function() FC27.apply(false) end)

  -- Busqueda
  local gScan = mk(createGroupBox, f, 12, 70, 652, 92, "1. Buscar")
  mk(createLabel, gScan, 10, 10, nil, nil, "Valor:")
  local eVal = mk(createEdit, gScan, 50, 6, 110)
  eVal.Text = ""
  local cbType = combo(gScan, 168, 6, 90, TYPE_ORDER, 0)
  button(gScan, 266, 4, 90, "BUSCAR", function()
    FC27.firstScan(eVal.Text, cbType.Text, soExactValue)
  end)
  button(gScan, 362, 4, 150, "BUSCAR DESCONOCIDO", function()
    FC27.firstScan("", cbType.Text, soUnknownValue)
  end)
  mk(createLabel, gScan, 518, 10, nil, nil, "(valores ocultos)")

  mk(createLabel, gScan, 10, 44, nil, nil, "Refinar:")
  button(gScan, 60, 40, 100, "EXACTO", function() FC27.nextScan(soExactValue, eVal.Text) end)
  button(gScan, 166, 40, 90, "AUMENTO", function() FC27.nextScan(soIncreasedValue, "") end)
  button(gScan, 262, 40, 90, "DISMINUYO", function() FC27.nextScan(soDecreasedValue, "") end)
  button(gScan, 358, 40, 90, "CAMBIO", function() FC27.nextScan(soChanged, "") end)
  button(gScan, 454, 40, 100, "SIN CAMBIO", function() FC27.nextScan(soUnchanged, "") end)

  -- Resultados
  local gRes = mk(createGroupBox, f, 12, 168, 652, 250, "2. Resultados (selecciona uno; se actualizan solos)")
  ui.count = mk(createLabel, gRes, 10, 4, 620, nil, "Sin resultados.")
  local lb = mk(createListBox, gRes, 10, 22, 628, 200)
  ui.list = lb

  -- Asignar / escribir
  local gUse = mk(createGroupBox, f, 12, 424, 652, 130, "3. Usar el resultado seleccionado")
  mk(createLabel, gUse, 10, 10, nil, nil, "Campo:")
  local fieldItems = {}
  for _, fd in ipairs(FIELDS) do fieldItems[#fieldItems + 1] = fd.key .. " - " .. fd.label end
  local cbField = combo(gUse, 60, 6, 330, fieldItems, 0)
  local function selectedKey()
    local fd = FIELDS[cbField.ItemIndex + 1]
    return fd and fd.key
  end
  local function selectedResult()
    local i = lb.ItemIndex
    if i == nil or i < 0 then
      if FC27.fl and FC27.scanActive and not FC27.regionScan and FC27.fl.Count == 1 then return 0 end
      showMessage("FC27: selecciona un resultado de la lista.")
      return nil
    end
    return i
  end
  button(gUse, 398, 4, 110, "ASIGNAR", function()
    local i = selectedResult()
    if i then FC27.scanAssign(i, selectedKey(), true) end
  end)
  button(gUse, 514, 4, 128, "ANADIR A TABLA", function()
    local i = selectedResult()
    if not i then return end
    local d = inputQuery("FC27", "Descripcion de la nueva entrada", "FC27 nuevo valor")
    if d then FC27.addResultToTable(i, d) end
  end)

  mk(createLabel, gUse, 10, 44, nil, nil, "Nuevo valor:")
  local eNew = mk(createEdit, gUse, 90, 40, 120)
  local cKey = mk(createLabel, gUse, 220, 44, 420, nil, "")
  local function showFieldInfo()
    local key = selectedKey()
    if not key then return end
    eNew.Text = cfg.val[key] ~= nil and tostring(cfg.val[key]) or ""
    local a = cfg.direct[key]
    if a then
      local typeName = fieldType(key)
      cKey.Caption = string.format("%s = %s [%s], actual: %s", key, hex(a), typeName,
        formatValue(readTyped(a, typeName), typeName))
    else
      cKey.Caption = key .. ": sin direccion asignada"
    end
  end
  pcall(function() cbField.OnChange = safe(showFieldInfo) end)
  showFieldInfo()

  button(gUse, 10, 70, 200, "ESCRIBIR EN EL CAMPO", function()
    local key = selectedKey()
    local ok, err = FC27.writeField(key, eNew.Text)
    if ok then setStatus(key .. " = " .. eNew.Text) else showMessage("FC27: " .. tostring(err)) end
    showFieldInfo()
  end)
  button(gUse, 216, 70, 250, "GUARDAR COMO VALOR POR DEFECTO", function()
    local key = selectedKey()
    local v, err = parseValue(eNew.Text, fieldType(key))
    if v == nil then showMessage("FC27: " .. err) return end
    cfg.val[key] = v
    setStatus("Valor por defecto de " .. key .. " = " .. tostring(v))
  end)
  button(gUse, 472, 70, 170, "QUITAR DIRECCION", function()
    local key = selectedKey()
    cfg.direct[key], cfg.types[key] = nil, nil
    FC27.register(true)
    FC27.saveSession()
    setStatus(key .. ": direccion quitada.")
    showFieldInfo()
  end)

  -- Refresco de la lista de resultados con valores actuales
  function FC27.refreshResults(rebuild)
    if not FC27.ui or not FC27.ui.list then return end
    local list = FC27.ui.list
    if not FC27.fl or not FC27.scanActive or FC27.regionScan then
      list.Items.clear()
      FC27.ui.count.Caption = FC27.regionScan and "Valor desconocido guardado: refina para ver resultados." or "Sin resultados."
      return
    end
    local cnt = FC27.fl.Count
    local shown = math.min(cnt, SCAN_LIMIT_SHOW)
    FC27.ui.count.Caption = "Total: " .. cnt ..
      (cnt > shown and ("  (se muestran " .. shown .. "; refina para ver menos)") or "")
    if rebuild or list.Items.Count ~= shown then
      local sel = list.ItemIndex
      list.Items.clear()
      for i = 0, shown - 1 do list.Items.add("") end
      if sel and sel >= 0 and sel < shown then list.ItemIndex = sel end
    end
    for i = 0, shown - 1 do
      local a = tonumber(FC27.fl.Address[i], 16)
      local line = string.format("%3d)  %s  =  %s", i + 1, FC27.fl.Address[i],
        formatValue(a and readTyped(a, FC27.scanType), FC27.scanType))
      if list.Items[i] ~= line then list.Items[i] = line end
    end
  end

  ui.timer = createTimer(nil, false)
  ui.timer.Interval = AUTO_REFRESH_MS
  ui.timer.OnTimer = function()
    local ok = pcall(function()
      if FC27.fl and FC27.scanActive and not FC27.regionScan and openedPid() ~= 0 then FC27.refreshResults(false) end
    end)
    if not ok then stopAutoRefresh() end
  end
  ui.timer.Enabled = true

  f.OnClose = function()
    stopAutoRefresh()
    FC27.refreshResults = nil
    FC27.panel, FC27.ui = nil, nil
    return caFree
  end

  FC27.connect(true)
  eProc.Text = cfg.process
  FC27.refreshResults(true)
  f.show()
end

-- ------------------------------------------------------------
-- Al cargar la tabla se abre el panel. Si no aparece, el script Lua de la
-- tabla no se ha ejecutado.
-- ------------------------------------------------------------
if not FC27.NO_AUTO_PANEL then
  local t = createTimer(nil, false)
  t.Interval = 500
  t.OnTimer = function(timer)
    timer.destroy()
    local ok, err = pcall(FC27.menu)
    if not ok then reportError(err) end
  end
  t.Enabled = true
end
