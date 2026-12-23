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
FC27.VERSION = "7.0"

-- ------------------------------------------------------------
-- Limpieza si la tabla se recarga con CE abierto
-- ------------------------------------------------------------
if FC27.stopMirror then pcall(FC27.stopMirror) end
if FC27.stopAuto then pcall(FC27.stopAuto) end
FC27.busy, FC27.autoTried, FC27.playerFound = false, false, false
if FC27.ui and FC27.ui.timer then pcall(function() FC27.ui.timer.destroy() end) end
if FC27.panel then pcall(function() FC27.panel.destroy() end) end
if FC27.playerForm then pcall(function() FC27.playerForm.destroy() end) end
if FC27.potTimer then pcall(function() FC27.potTimer.destroy() end) end
if FC27.potForm then pcall(function() FC27.potForm.destroy() end) end
if FC27.freezeTimer then pcall(function() FC27.freezeTimer.destroy() end) end
if FC27.blockForm then pcall(function() FC27.blockForm.destroy() end) end
if FC27.simpleForm then pcall(function() FC27.simpleForm.destroy() end) end
FC27.potTimer, FC27.potForm, FC27.freezeTimer, FC27.blockForm, FC27.simpleForm = nil, nil, nil, nil, nil
FC27.refreshResults, FC27.playerForm, FC27.fp = nil, nil, nil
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
-- En enteros acepta el formato del juego: "45.000", "45,000", "12,5M", "850K".
local function parseValue(text, typeName)
  local t = TYPES[typeName]
  if not t then return nil, "tipo desconocido: " .. tostring(typeName) end
  local s = tostring(text or ""):gsub("%s", ""):gsub("\226\130\172", ""):gsub("[%$\194\163]", "")
  local v
  if t.int then
    local num, suffix = s:match("^([%-]?[%d%.,]+)([kKmM]?)$")
    if not num then return nil, "'" .. tostring(text) .. "' no es un numero" end
    if suffix ~= "" then
      v = tonumber((num:gsub(",", ".")))
      if v then v = v * ((suffix == "k" or suffix == "K") and 1000 or 1000000) end
    elseif num:match("^%-?%d+[%.,]%d%d%d$") or num:match("^%-?%d+[%.,]%d%d%d[%.,]") then
      v = tonumber((num:gsub("[%.,]", "")))        -- separador de miles
    else
      v = tonumber((num:gsub(",", ".")))
    end
    if not v then return nil, "'" .. tostring(text) .. "' no es un numero" end
    if v ~= math.floor(v) then return nil, typeName .. " solo admite enteros" end
    if t.min and (v < t.min or v > t.max) then
      return nil, string.format("%s admite de %d a %d", typeName, t.min, t.max)
    end
    v = math.floor(v)
  else
    v = tonumber((s:gsub(",", ".")))
    if not v then return nil, "'" .. tostring(text) .. "' no es un numero" end
  end
  return v
end

FC27.parseValue = parseValue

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
    FC27.autoTried, FC27.playerFound = false, false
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
-- Comprobar si los atributos forman una ficha real.
--
-- Escanea el valor actual de varios atributos de 1 byte y mira si hay un
-- bloque pequeno donde caen varios a la vez. Si los encuentra agrupados, el
-- juego guarda una ficha compacta y los offsets internos SON estables. Si
-- salen dispersos (como pasa cuando todos valen 99), NO son fiables y lo dice.
-- ------------------------------------------------------------
local ATTR_CHECK = {
  "Pace", "Shooting", "Passing", "Dribbling", "Defending", "Physical",
  "SprintSpeed", "Agility", "Finishing", "ShortPass", "BallControl",
  "Stamina", "Strength", "Reactions",
}
local CLUSTER_SPAN = 0x100     -- una ficha de atributos cabe de sobra aqui

-- values: tabla key=valor (lo que ves en pantalla). Devuelve texto del informe.
function FC27.checkPlayerBlock(values)
  if not (openedPid() ~= 0 and openedPid() == cfg.pid) and not FC27.connect(true) then
    return nil, "conecta el juego primero"
  end
  if type(values) ~= "table" or next(values) == nil then
    return nil, "pasa al menos 4 atributos con su valor actual"
  end

  -- Para cada atributo, todas las direcciones donde aparece su valor.
  local perAttr, used = {}, {}
  for _, key in ipairs(ATTR_CHECK) do
    local raw = values[key]
    if raw ~= nil then
      local v = parseValue(tostring(raw), "Byte")
      if v then
        FC27.firstScan(tostring(v), "Byte", soExactValue)
        if FC27.fl and FC27.scanActive and not FC27.regionScan then
          local addrs, n = {}, math.min(FC27.fl.Count, 20000)
          for i = 0, n - 1 do
            local a = tonumber(FC27.fl.Address[i], 16)
            if a then addrs[#addrs + 1] = a end
          end
          table.sort(addrs)
          perAttr[#perAttr + 1] = {key = key, value = v, addrs = addrs}
          used[#used + 1] = key
        end
      end
    end
  end
  if #perAttr < 3 then return nil, "necesito al menos 3 atributos que aparezcan en memoria" end

  -- Ventana deslizante: por cada direccion del atributo ancla, cuenta cuantos
  -- OTROS atributos caen cerca, y mide lo compacto que es el grupo (span). Una
  -- ficha real es muy compacta; el relleno aleatorio produce grupos dispersos.
  local anchor = perAttr[1]
  local best = {count = 0, span = math.huge}
  for _, a0 in ipairs(anchor.addrs) do
    local offs, taken = {[anchor.key] = 0}, {[a0] = true}
    local hits = 1
    for j = 2, #perAttr do
      local pick
      for _, a in ipairs(perAttr[j].addrs) do
        -- cada atributo debe caer en una direccion DISTINTA: si dos valen lo
        -- mismo y caen en el mismo byte, es el mismo dato contado dos veces.
        if math.abs(a - a0) <= CLUSTER_SPAN and not taken[a]
           and (not pick or math.abs(a - a0) < math.abs(pick - a0)) then pick = a end
      end
      if pick then hits = hits + 1; offs[perAttr[j].key] = pick - a0; taken[pick] = true end
    end
    local lo, hi = 0, 0
    for _, o in pairs(offs) do lo = math.min(lo, o); hi = math.max(hi, o) end
    local span = hi - lo
    if hits > best.count or (hits == best.count and span < best.span) then
      best = {count = hits, base = a0, offs = offs, span = span}
    end
  end

  local lines = {
    "FC27 - Comprobacion de ficha de jugador",
    "Atributos probados: " .. table.concat(used, ", "),
    "Mejor bloque: " .. best.count .. " de " .. #perAttr .. " atributos en " ..
      (best.span < math.huge and best.span or 0) .. " bytes.",
    "",
  }
  -- Ficha real: la mayoria de los atributos probados, muy juntos (<= 48 bytes).
  -- Dos o tres coincidencias sueltas por azar no bastan.
  local reliable = best.count >= math.max(4, math.ceil(#perAttr * 0.7)) and best.span <= 48
  if reliable then
    lines[#lines + 1] = "RESULTADO: los atributos SI forman una ficha compacta en " ..
      hex(best.base) .. "."
    lines[#lines + 1] = "Offsets internos (fijos entre partidas):"
    local keys = {}
    for k in pairs(best.offs) do keys[#keys + 1] = k end
    table.sort(keys, function(x, y) return best.offs[x] < best.offs[y] end)
    for _, k in ipairs(keys) do
      lines[#lines + 1] = string.format("  %-14s %+d", k, best.offs[k])
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Pulsa USAR ESTE BLOQUE para asignar los atributos por estos offsets."
    FC27.blockResult = {base = best.base, offs = best.offs, reliable = true}
  else
    lines[#lines + 1] = "RESULTADO: los atributos NO estan juntos (solo " .. best.count ..
      " coinciden en el mismo bloque)."
    lines[#lines + 1] = "Este juego no guarda los atributos como bytes sueltos en una ficha."
    lines[#lines + 1] = "Los offsets de atributos NO son fiables y cambiaran cada partida."
    lines[#lines + 1] = "Consejo: si todos tus atributos valen 99, ponlos a valores distintos"
    lines[#lines + 1] = "(85, 78, 91...) y vuelve a probar: con valores unicos la deteccion mejora."
    FC27.blockResult = {reliable = false}
  end
  local txt = table.concat(lines, "\n")
  setStatus("Comprobacion: " .. best.count .. "/" .. #perAttr .. " atributos juntos.")
  showMessage("FC27: " .. txt)
  return txt
end

-- Asigna los atributos del bloque encontrado (si fue fiable).
function FC27.useBlock()
  local b = FC27.blockResult
  if not b or not b.reliable then return false, "primero COMPROBAR FICHA con resultado fiable" end
  local n = 0
  for key, off in pairs(b.offs) do
    local addr = b.base + off
    if isReadable(addr, 1) then
      cfg.direct[key], cfg.types[key] = addr, "Byte"
      n = n + 1
    end
  end
  FC27.register(true); FC27.saveSession()
  setStatus("Bloque asignado: " .. n .. " atributos desde " .. hex(b.base) .. ".")
  return true, n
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
-- Interfaz (helpers)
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

-- ------------------------------------------------------------
-- Buscar mi jugador por huella
--
-- El usuario da varios datos de su jugador (salario, edad, atributos...).
-- Se busca uno de ellos (el ancla) y, para cada resultado, se mira la memoria
-- de alrededor por si aparecen los demas. Donde aparecen todos juntos esta la
-- ficha del jugador. La distancia de cada dato al ancla se guarda como
-- plantilla para detectarlo solo en las siguientes sesiones.
-- ------------------------------------------------------------
local FP_WINDOW = 0x800              -- bytes que se miran a cada lado del ancla
local FP_MAX_CANDIDATES = 5000
local FP_SHOW = 50
local PACK = {["Byte"] = "<I1", ["2 Bytes"] = "<I2", ["4 Bytes"] = "<I4", ["8 Bytes"] = "<i8"}

local function profileFile()
  return (sessionFile():gsub("fc27_session%.txt$", "fc27_player_profile.txt"))
end

local function packValue(v, typeName)
  if typeName == "4 Bytes" and v < 0 then v = v + 0x100000000 end
  return string.pack(PACK[typeName], v)
end

-- Lee [a - before, a + after) como string. Si la ventana cruza memoria no
-- legible, la reduce.
local function readWindow(a, before, after)
  while before >= 0x40 do
    local ok, t = pcall(readBytes, a - before, before + after, true)
    if ok and type(t) == "table" and #t == before + after then
      local parts = {}
      for i = 1, #t, 1024 do
        parts[#parts + 1] = string.char(table.unpack(t, i, math.min(i + 1023, #t)))
      end
      return table.concat(parts), before
    end
    before, after = before // 2, after // 2
  end
  return nil
end

-- Texto "Campo=valor" por linea -> lista de {key, type, value, bytes}
-- Nombre en UTF-8 y UTF-16 (el juego puede guardarlo de las dos formas)
local function nameVariants(name)
  local u16 = {}
  local ok = pcall(function()
    for _, cp in utf8.codes(name) do u16[#u16 + 1] = string.pack("<I2", cp) end
  end)
  local list = {name}
  if ok then list[2] = table.concat(u16) end
  return list
end

local function parseFingerprint(text)
  local items, seen, name = {}, {}, nil
  for rawLine in (tostring(text or "") .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    local line = rawLine:gsub("%-%-.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" then
      local key, val = line:match("^([%w_]+)%s*[=:]%s*(.+)$")
      if not key then return nil, "linea no valida: '" .. line .. "' (usa Campo=valor)" end
      if key == "Name" then
        if #val < 3 then return nil, "el nombre debe tener al menos 3 letras" end
        name = val
        goto continue
      end
      if not FIELD[key] then return nil, "campo desconocido: " .. key end
      if seen[key] then return nil, "campo repetido: " .. key end
      local typeName = fieldType(key)
      if not PACK[typeName] then return nil, key .. ": los decimales (" .. typeName .. ") no sirven para la huella" end
      local v, err = parseValue(val, typeName)
      if v == nil then return nil, key .. ": " .. err end
      items[#items + 1] = {key = key, type = typeName, value = v, bytes = packValue(v, typeName)}
      seen[key] = true
    end
    ::continue::
  end
  if #items < 3 then return nil, "pon al menos 3 datos (mejor 5 o mas)" end
  return items, nil, name
end

-- Elige como ancla el dato mas largo (menos repetido en memoria).
local function pickAnchor(items)
  local best = 1
  for i, it in ipairs(items) do
    if TYPES[it.type].size > TYPES[items[best].type].size then best = i end
  end
  return items[best]
end

local function scanAnchor(anchor)
  FC27.firstScan(tostring(anchor.value), anchor.type, soExactValue)
  if not FC27.fl or not FC27.scanActive then return nil, "no se pudo escanear" end
  local n = FC27.fl.Count
  if n == 0 then return nil, anchor.key .. " = " .. anchor.value .. " no aparece en memoria. Revisa el valor o el tipo." end
  if n > FP_MAX_CANDIDATES then
    return nil, anchor.key .. " aparece " .. n .. " veces. Usa un dato mas unico como ancla (salario, valor de mercado, puntos de habilidad)."
  end
  return n
end

-- Para un candidato, busca cada dato cerca del ancla.
-- Los datos de 2 Bytes o mas se buscan en toda la ventana. Los de 1 Byte
-- (edad, atributos) solo cuentan si aparecen JUNTOS en un bloque pequeno:
-- un numero como 88 aparece por casualidad en cualquier zona de memoria,
-- pero 5 atributos tuyos juntos en 64 bytes casi nunca.
local FP_BYTE_BLOCK = 64

local function positions(win, bytes, before)
  local list, pos = {}, 1
  while true do
    local i = win:find(bytes, pos, true)
    if not i then break end
    local off = (i - 1) - before
    if off ~= 0 then list[#list + 1] = off end
    pos = i + 1
  end
  return list
end

local function scoreCandidate(a, anchor, items)
  local win, before = readWindow(a, FP_WINDOW, FP_WINDOW)
  if not win then return 0, {}, 0 end
  local score, offsets, spread = 0, {}, 0
  local byteItems = {}
  for _, it in ipairs(items) do
    if it ~= anchor then
      if TYPES[it.type].size >= 2 then
        local best
        for _, off in ipairs(positions(win, it.bytes, before)) do
          if not best or math.abs(off) < math.abs(best) then best = off end
        end
        if best then
          score, offsets[it.key], spread = score + 1, best, spread + math.abs(best)
        end
      else
        byteItems[#byteItems + 1] = {it = it, pos = positions(win, it.bytes, before)}
      end
    end
  end

  -- Mejor bloque para los datos de 1 Byte: se prueba cada posicion de cada
  -- dato como centro y se cuenta cuantos otros caen a +-FP_BYTE_BLOCK.
  if #byteItems > 0 then
    local bestCount, bestSet, bestSpan = 0, nil, math.huge
    for _, bi in ipairs(byteItems) do
      for _, center in ipairs(bi.pos) do
        local set, count, lo, hi = {}, 0, center, center
        for _, other in ipairs(byteItems) do
          local pick
          for _, off in ipairs(other.pos) do
            if math.abs(off - center) <= FP_BYTE_BLOCK
               and (not pick or math.abs(off - center) < math.abs(pick - center)) then
              pick = off
            end
          end
          if pick then
            set[other.it.key], count = pick, count + 1
            lo, hi = math.min(lo, pick), math.max(hi, pick)
          end
        end
        local span = hi - lo
        if count > bestCount or (count == bestCount and span < bestSpan) then
          bestCount, bestSet, bestSpan = count, set, span
        end
      end
    end
    -- un solo byte suelto no demuestra nada
    if bestCount >= 2 or (#byteItems == 1 and bestCount == 1) then
      for key, off in pairs(bestSet) do
        offsets[key], spread = off, spread + math.abs(off)
      end
      score = score + bestCount
    end
  end
  return score, offsets, spread, win
end

function FC27.findPlayer(text)
  if not requireGame() then return nil, "conecta el juego primero" end
  local items, err, name = parseFingerprint(text)
  if not items then return nil, err end
  local names = name and nameVariants(name) or nil
  local anchor = pickAnchor(items)
  local n, err2 = scanAnchor(anchor)
  if not n then return nil, err2 end

  setStatus("Comprobando " .. n .. " candidatos...")
  local cands = {}
  for i = 0, n - 1 do
    local a = tonumber(FC27.fl.Address[i], 16)
    if a then
      local score, offsets, spread, win = scoreCandidate(a, anchor, items)
      local hasName = false
      if names and win then
        for _, nv in ipairs(names) do
          if win:find(nv, 1, true) then hasName = true end
        end
        if hasName then score = score + 1 end
      end
      if score > 0 then
        cands[#cands + 1] = {addr = a, score = score, offsets = offsets, spread = spread, hasName = hasName}
      end
    end
  end
  table.sort(cands, function(x, y)
    if x.score ~= y.score then return x.score > y.score end
    return x.spread < y.spread
  end)
  while #cands > FP_SHOW do table.remove(cands) end

  local types = {[anchor.key] = anchor.type}
  for _, it in ipairs(items) do types[it.key] = it.type end
  for _, c in ipairs(cands) do c.offsets[anchor.key] = 0 end
  local total = #items - 1 + (names and 1 or 0)
  FC27.fp = {items = items, anchor = anchor, cands = cands, types = types, total = total, name = name}
  local best = cands[1]
  if not best then
    setStatus("Ningun candidato tiene los otros datos cerca. Revisa los valores.")
  else
    setStatus(string.format("Mejor candidato: %s con %d/%d datos cerca%s.", hex(best.addr), best.score, total,
      best.hasName and " (nombre incluido)" or ""))
  end
  return cands
end

-- Plantilla: desplazamiento de cada dato respecto al ancla, su tipo y el
-- ultimo valor visto (para detectar al jugador sin preguntar nada).
local function saveProfile(anchorKey, anchorType, base, offsets, types)
  local fh = io.open(profileFile(), "w")
  if not fh then return false end
  fh:write("anchor=", anchorKey, ",", anchorType, "\n")
  local function line(key, off, typeName)
    local v = readTyped(base + off, typeName)
    fh:write(key, "=", off, ",", typeName, ",", v ~= nil and tostring(v) or "", "\n")
  end
  line(anchorKey, 0, anchorType)
  for _, f in ipairs(FIELDS) do
    if f.key ~= anchorKey and offsets[f.key] then line(f.key, offsets[f.key], types[f.key]) end
  end
  fh:close()
  return true
end

function FC27.loadProfile()
  local fh = io.open(profileFile(), "r")
  if not fh then return nil end
  local akey, atype = (fh:read("*l") or ""):match("^anchor=([%w_]+),(.+)$")
  if not akey or not FIELD[akey] or not TYPES[atype] then fh:close(); return nil end
  local prof = {anchor = {key = akey, type = atype}, offsets = {[akey] = 0}, types = {[akey] = atype}, last = {}}
  for line in fh:lines() do
    local key, off, rest = line:match("^([%w_]+)=(%-?%d+),(.+)$")
    if key and FIELD[key] then
      local typeName, last = rest:match("^([^,]+),?(.*)$")
      if TYPES[typeName] then
        prof.offsets[key] = tonumber(off)
        prof.types[key] = typeName
        prof.last[key] = tonumber(last)
      end
    end
  end
  fh:close()
  return prof
end

local function countKeys(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

-- Asigna los campos del candidato elegido y guarda/actualiza la plantilla.
function FC27.usePlayerCandidate(index)
  local fp = FC27.fp
  local cand = fp and fp.cands[index]
  if not cand then return false, "no hay candidato #" .. tostring(index) end
  local base, n = cand.addr, 0
  for key, off in pairs(cand.offsets) do
    cfg.direct[key], cfg.types[key] = base + off, fp.types[key]
    n = n + 1
  end
  FC27.register(true)
  FC27.saveSession()
  saveProfile(fp.anchor.key, fp.anchor.type, base, cand.offsets, fp.types)
  FC27.playerFound = true
  setStatus("Jugador asignado: " .. n .. " campos (" .. hex(base) .. "). Plantilla guardada.")
  return true, n
end

local function plausible(key, typeName, v)
  if v == nil then return false end
  if key == "Age" then return v >= 14 and v <= 50 end
  if typeName == "Byte" then return v >= 1 and v <= 99 end
  return v >= 0
end

-- Puntua una posible ficha en 'base' con la plantilla: 2 puntos si el dato
-- tiene el ultimo valor conocido, 1 si al menos es un valor razonable.
local function scoreWithProfile(prof, base)
  local score, exact = 0, 0
  for key, off in pairs(prof.offsets) do
    local v = readTyped(base + off, prof.types[key])
    if v ~= nil and prof.last[key] ~= nil and v == prof.last[key] then
      score, exact = score + 2, exact + 1
    elseif plausible(key, prof.types[key], v) then
      score = score + 1
    end
  end
  return score, exact
end

-- Busca la ficha usando la plantilla. Si anchorText es nil, usa los ultimos
-- valores guardados de los datos de 2 Bytes o mas (sin preguntar nada).
-- Devuelve: candidatos, "auto" si asigno solo | nil, error
function FC27.autoDetectPlayer(anchorText, quiet)
  if not requireGame() then return nil, "conecta el juego primero" end
  local prof = FC27.loadProfile()
  if not prof then return nil, "no hay plantilla. Haz BUSCAR MI JUGADOR una vez." end

  -- datos que se pueden escanear: {key, value}
  local probes = {}
  if anchorText and tostring(anchorText):match("%S") then
    local v, err = parseValue(anchorText, prof.anchor.type)
    if v == nil then return nil, prof.anchor.key .. ": " .. err end
    probes[1] = {key = prof.anchor.key, value = v}
    prof.last[prof.anchor.key] = v     -- el ancla escrita por el usuario cuenta como exacta
  else
    for _, f in ipairs(FIELDS) do
      local key = f.key
      local typeName = prof.types[key]
      if prof.offsets[key] and prof.last[key] and typeName and PACK[typeName]
         and TYPES[typeName].size >= 2 and prof.last[key] ~= 0 then
        probes[#probes + 1] = {key = key, value = prof.last[key]}
      end
    end
    table.sort(probes, function(a, b) return TYPES[prof.types[a.key]].size > TYPES[prof.types[b.key]].size end)
    if #probes == 0 then return nil, "la plantilla no tiene valores guardados; escribe el valor actual de " .. prof.anchor.key end
  end

  local total = countKeys(prof.offsets)
  local byBase, cands = {}, {}
  for _, probe in ipairs(probes) do
    local n = scanAnchor({key = probe.key, type = prof.types[probe.key], value = probe.value})
    if n then
      for i = 0, n - 1 do
        local a = tonumber(FC27.fl.Address[i], 16)
        local base = a and (a - prof.offsets[probe.key])
        if base and not byBase[base] then
          local score, exact = scoreWithProfile(prof, base)
          byBase[base] = true
          if score > 0 then
            cands[#cands + 1] = {addr = base, score = score, exact = exact, offsets = prof.offsets, spread = 0}
          end
        end
      end
    end
    -- con un candidato claro no hace falta probar mas datos
    table.sort(cands, function(x, y) return x.score > y.score end)
    if cands[1] and cands[1].exact >= 2 and (not cands[2] or cands[2].score < cands[1].score) then break end
  end
  while #cands > FP_SHOW do table.remove(cands) end

  local items = {}
  for key in pairs(prof.offsets) do items[#items + 1] = {key = key, type = prof.types[key]} end
  FC27.fp = {items = items, anchor = prof.anchor, cands = cands, types = prof.types,
             total = total * 2, isProfile = true}

  local best, second = cands[1], cands[2]
  if not best then return nil, "no se encontro la ficha con la plantilla" end
  local clear = (not second or second.score < best.score)
  local strong = best.score >= total + 1 and (best.exact >= 1 or anchorText)
  if clear and strong then
    FC27.usePlayerCandidate(1)
    setStatus("Jugador detectado automaticamente (" .. countKeys(prof.offsets) .. " campos).")
    return cands, "auto"
  end
  if not quiet then setStatus("Hay varios candidatos: elige uno y comprueba en el juego.") end
  return cands
end

-- ------------------------------------------------------------
-- Foto antes / despues: la forma mas precisa de confirmar al jugador.
-- Se guarda la memoria alrededor de cada candidato, cambias UN dato en el
-- juego (p. ej. mejoras Velocidad de sprint de 75 a 76) y se busca que byte
-- cambio exactamente de 75 a 76. Ese es el dato real.
-- ------------------------------------------------------------
local SNAP_WINDOW = 0x1000

function FC27.snapshotBefore()
  if not requireGame() then return nil, "conecta el juego primero" end
  local bases = {}
  if FC27.fp and FC27.fp.cands and #FC27.fp.cands > 0 then
    for _, c in ipairs(FC27.fp.cands) do bases[#bases + 1] = c.addr end
  else
    for _, f in ipairs(FIELDS) do
      if cfg.direct[f.key] then bases[#bases + 1] = cfg.direct[f.key]; break end
    end
  end
  if #bases == 0 then
    return nil, "primero haz BUSCAR MI JUGADOR (o asigna algun campo) para saber donde mirar"
  end
  local snaps = {}
  for _, base in ipairs(bases) do
    local win, before = readWindow(base, SNAP_WINDOW, SNAP_WINDOW)
    if win then snaps[#snaps + 1] = {base = base, before = before, after = #win - before, data = win} end
  end
  FC27.snap = snaps
  setStatus("Foto ANTES guardada (" .. #snaps .. " zonas). Cambia un dato en el juego y pulsa FOTO DESPUES.")
  return #snaps
end

-- key: campo que cambiaste. oldText puede ir vacio (cualquier valor anterior).
function FC27.snapshotAfter(key, oldText, newText)
  local snaps = FC27.snap
  if not snaps or #snaps == 0 then return nil, "primero pulsa FOTO ANTES" end
  if not FIELD[key] then return nil, "elige el campo que cambiaste" end
  local typeName = (FC27.fp and FC27.fp.types and FC27.fp.types[key]) or fieldType(key)
  if not PACK[typeName] then return nil, "ese campo no se puede comprobar asi" end
  local newV, err = parseValue(newText, typeName)
  if newV == nil then return nil, "valor despues: " .. err end
  local oldV
  if oldText and tostring(oldText):match("%S") then
    oldV, err = parseValue(oldText, typeName)
    if oldV == nil then return nil, "valor antes: " .. err end
  end
  local size = TYPES[typeName].size
  local newB = packValue(newV, typeName)
  local oldB = oldV and packValue(oldV, typeName)

  local matches = {}
  for _, sn in ipairs(snaps) do
    local win = readWindow(sn.base, sn.before, sn.after)
    if win and #win == #sn.data then
      local pos = 1
      while true do
        local i = win:find(newB, pos, true)
        if not i then break end
        local was = sn.data:sub(i, i + size - 1)
        if was ~= newB and (not oldB or was == oldB) then
          matches[#matches + 1] = {base = sn.base, addr = sn.base - sn.before + (i - 1)}
        end
        pos = i + 1
      end
    end
  end
  FC27.snapMatches = matches

  if #matches == 0 then
    return nil, "ningun byte cambio de " .. tostring(oldV or "?") .. " a " .. newV ..
      ". Revisa los valores o haz FOTO ANTES de nuevo antes de cambiar el dato."
  end
  if #matches > 1 then
    setStatus(#matches .. " sitios cambiaron igual. Haz otra foto con otro cambio para afinar.")
    return matches
  end

  -- Un unico sitio: es el dato real. Se asigna y, si era un candidato de la
  -- huella, se marca como el bueno.
  local m = matches[1]
  cfg.direct[key], cfg.types[key] = m.addr, typeName
  if FC27.fp and FC27.fp.cands then
    for i, c in ipairs(FC27.fp.cands) do
      if c.addr == m.base then
        c.offsets[key] = m.addr - c.addr
        FC27.fp.types[key] = typeName
        FC27.usePlayerCandidate(i)
        break
      end
    end
  end
  FC27.register(true)
  FC27.saveSession()
  setStatus("Confirmado: " .. key .. " = " .. hex(m.addr) .. " (cambio de " ..
    tostring(oldV or "?") .. " a " .. newV .. "). Es tu jugador.")
  return matches, "confirmado"
end

-- ------------------------------------------------------------
-- Buscar el potencial real (o el global real) de los jugadores ojeados.
--
-- El juego muestra un rango (p. ej. 78-86) y el valor real esta dentro.
-- Se hace "valor entre min y max" con varios jugadores: si la pantalla
-- guarda el valor real del jugador que estas viendo en un sitio fijo, ese
-- sitio sobrevive a todas las busquedas. Tambien sobreviven los sitios donde
-- se guardan el minimo y el maximo mostrados; se distinguen solos porque
-- siempre valen exactamente el minimo o el maximo.
-- ------------------------------------------------------------
local POT_HISTORY_LIMIT = 20000      -- resultados a partir de los que se guarda historial
local POT_SHOW = 100

FC27.pot = FC27.pot or {}

function FC27.potReset()
  FC27.pot = {steps = {}, hist = {}, active = false}
  setStatus("Busqueda de potencial reiniciada.")
end
if not FC27.pot.steps then FC27.potReset() end

local function potRecord(stepIndex)
  local fl = FC27.fl
  if not fl or fl.Count > POT_HISTORY_LIMIT then return end
  local keep = {}
  for i = 0, fl.Count - 1 do
    local a = tonumber(fl.Address[i], 16)
    if a then
      local h = FC27.pot.hist[a] or {}
      h[stepIndex] = readTyped(a, FC27.pot.type)
      keep[a] = h
    end
  end
  FC27.pot.hist = keep
end

-- Anade un jugador: rango que ves en pantalla (min y max).
function FC27.potStep(minText, maxText, typeName)
  typeName = typeName or (FC27.pot.active and FC27.pot.type) or "Byte"
  if not requireGame() then return nil, "conecta el juego primero" end
  local lo, err = parseValue(minText, typeName)
  if lo == nil then return nil, "minimo: " .. err end
  local hi, err2 = parseValue(maxText, typeName)
  if hi == nil then return nil, "maximo: " .. err2 end
  if lo > hi then lo, hi = hi, lo end

  local t = TYPES[typeName]
  local ms = getMemScan()
  ms.OnScanDone = nil
  local first = not FC27.pot.active or FC27.pot.type ~= typeName or not FC27.scanActive
  setStatus("Buscando valores entre " .. lo .. " y " .. hi .. "... espera")
  if first then
    FC27.potReset()
    ms.newScan()
    FC27.scanType = typeName
    ms.firstScan(soValueBetween, t.vt, rtRounded, tostring(lo), tostring(hi),
      0, 0x00007fffffffffff, "+W-C", fsmAligned, t.align, false, true, false, false)
  else
    ms.nextScan(soValueBetween, rtRounded, tostring(lo), tostring(hi),
      false, true, false, false, false, "")
  end
  ms.waitTillDone()
  collectResults(ms)
  FC27.pot.active, FC27.pot.type = true, typeName
  local steps = FC27.pot.steps
  steps[#steps + 1] = {min = lo, max = hi}
  potRecord(#steps)
  local n = FC27.fl and FC27.fl.Count or 0
  setStatus(string.format("Jugador %d anadido (%d-%d): quedan %d resultados.", #steps, lo, hi, n))
  return n
end

-- Misma ficha, sin tocar nada: quita lo que cambia solo (imagenes, contadores).
function FC27.potSame()
  if not FC27.pot.active or not FC27.ms or not FC27.scanActive then
    return nil, "primero anade un jugador"
  end
  FC27.ms.OnScanDone = nil
  FC27.ms.nextScan(soUnchanged, rtRounded, "", "", false, true, false, false, false, "")
  FC27.ms.waitTillDone()
  collectResults(FC27.ms)
  potRecord(#FC27.pot.steps)
  local n = FC27.fl and FC27.fl.Count or 0
  setStatus("Quitados los valores que cambian solos: quedan " .. n .. ".")
  return n
end

-- Clasifica los resultados que quedan.
-- kind: "real" (no coincide siempre con min ni max), "max", "min"
function FC27.potClassify()
  local steps = FC27.pot.steps
  if not FC27.pot.active or #steps == 0 then return nil, "primero anade jugadores" end
  if not FC27.fl or FC27.fl.Count == 0 then
    return nil, "no queda ningun resultado. Prueba con 4 Bytes o revisa los rangos que escribiste."
  end
  if FC27.fl.Count > POT_HISTORY_LIMIT then
    return nil, "aun quedan " .. FC27.fl.Count .. " resultados: anade mas jugadores"
  end
  local list = {}
  for i = 0, math.min(FC27.fl.Count, 5000) - 1 do
    local a = tonumber(FC27.fl.Address[i], 16)
    local h = a and FC27.pot.hist[a] or {}
    local known, eqMin, eqMax, ranged = 0, true, true, 0
    for si, st in ipairs(steps) do
      local v = h[si]
      if v ~= nil then
        known = known + 1
        if v ~= st.min then eqMin = false end
        if v ~= st.max then eqMax = false end
        if st.min ~= st.max then ranged = ranged + 1 end
      end
    end
    local kind = "real"
    if known > 0 and ranged > 0 then
      if eqMax then kind = "max" elseif eqMin then kind = "min" end
    end
    list[#list + 1] = {addr = a, kind = kind, known = known, hist = h,
                       now = readTyped(a, FC27.pot.type)}
  end
  local rank = {real = 0, max = 1, min = 2}
  table.sort(list, function(x, y)
    if rank[x.kind] ~= rank[y.kind] then return rank[x.kind] < rank[y.kind] end
    if x.known ~= y.known then return x.known > y.known end
    return x.addr < y.addr
  end)
  while #list > POT_SHOW do table.remove(list) end
  FC27.pot.list = list
  local reals = 0
  for _, c in ipairs(list) do if c.kind == "real" then reals = reals + 1 end end
  setStatus(reals .. " posibles valores reales; " .. (#list - reals) .. " son el minimo o maximo mostrado.")
  return list
end

function FC27.potWatch(index, key)
  local c = FC27.pot.list and FC27.pot.list[index]
  if not c then return false, "elige un resultado de la lista" end
  key = key or "RealPotential"
  cfg.direct[key], cfg.types[key] = c.addr, FC27.pot.type
  FC27.register(true)
  FC27.saveSession()
  setStatus(key .. " vigilado en " .. hex(c.addr) .. ".")
  return true
end

-- Escribe un valor en el campo vigilado (RealPotential o RealOvr).
function FC27.potWrite(key, text)
  if not cfg.direct[key] then return false, "primero VIGILA un resultado" end
  return FC27.writeField(key, text)
end

-- Fija el valor: lo reescribe cada 100 ms mientras este activo.
function FC27.potFreeze(key, text)
  if FC27.freezeTimer then
    pcall(function() FC27.freezeTimer.destroy() end)
    FC27.freezeTimer = nil
    setStatus("Valor liberado.")
    return false
  end
  local ok, err = FC27.potWrite(key, text)
  if not ok then return nil, err end
  local t = createTimer(nil, false)
  t.Interval = 100
  t.OnTimer = function()
    if not pcall(FC27.potWrite, key, text) then
      pcall(function() t.destroy() end); FC27.freezeTimer = nil
    end
  end
  t.Enabled = true
  FC27.freezeTimer = t
  setStatus(key .. " fijado en " .. tostring(text) .. ".")
  return true
end

function FC27.potentialMenu()
  if FC27.potForm then pcall(function() FC27.potForm.destroy() end) end
  local f = createForm(false)
  f.Caption = "FC27 - Buscar potencial / global real"
  f.Width, f.Height = 660, 740
  f.Position = "poScreenCenter"
  f.BorderStyle = "bsSingle"
  FC27.potForm = f

  local lines = {
    "1) Abre la ficha de un jugador ojeado que muestre un rango (p. ej. 78-86).",
    "2) Escribe el minimo y el maximo y pulsa ANADIR JUGADOR.",
    "3) Sin salir de la ficha, pulsa MISMA FICHA un par de veces (quita imagenes y contadores).",
    "4) Abre OTRO jugador con otro rango y repite. Con 4-6 jugadores suele bastar.",
    "5) Pulsa VER RESULTADOS: arriba salen los posibles valores reales.",
  }
  for i, t in ipairs(lines) do mk(createLabel, f, 12, 6 + (i - 1) * 18, 630, nil, t) end

  local y = 104
  mk(createLabel, f, 12, y + 4, nil, nil, "Minimo:")
  local eMin = mk(createEdit, f, 64, y, 50)
  mk(createLabel, f, 124, y + 4, nil, nil, "Maximo:")
  local eMax = mk(createEdit, f, 178, y, 50)
  local cbT = combo(f, 238, y, 80, {"Byte", "4 Bytes"}, 0)
  local cbKey = combo(f, 326, y, 150, {"Potencial real", "Global (OVR) real"}, 0)
  local lSteps = mk(createLabel, f, 486, y + 4, 160, nil, "Jugadores: 0")

  local lb = mk(createListBox, f, 12, y + 70, 632, 300)
  local big = mk(createLabel, f, 12, y + 380, 632, nil, "")
  pcall(function() big.Font.Size = 16 end)

  local function showList(list)
    lb.Items.clear()
    for i, c in ipairs(list or {}) do
      local parts = {}
      for si, st in ipairs(FC27.pot.steps) do
        if c.hist[si] ~= nil then parts[#parts + 1] = string.format("%d-%d:%s", st.min, st.max, tostring(c.hist[si])) end
      end
      local label = c.kind == "real" and "POSIBLE REAL" or (c.kind == "max" and "es el maximo" or "es el minimo")
      lb.Items.add(string.format("%2d) %s  ahora %s  [%s]  %s", i, hex(c.addr),
        formatValue(c.now, FC27.pot.type), label, table.concat(parts, "  ")))
    end
    if list and #list > 0 then lb.ItemIndex = 0 end
  end
  local function refreshSteps()
    lSteps.Caption = "Jugadores: " .. #(FC27.pot.steps or {})
  end

  button(f, 12, y + 34, 160, "ANADIR JUGADOR", function()
    local n, err = FC27.potStep(eMin.Text, eMax.Text, cbT.Text)
    if not n then showMessage("FC27: " .. err) return end
    refreshSteps()
    eMin.Text, eMax.Text = "", ""
  end)
  button(f, 178, y + 34, 140, "MISMA FICHA", function()
    local n, err = FC27.potSame()
    if not n then showMessage("FC27: " .. err) end
  end)
  button(f, 324, y + 34, 140, "VER RESULTADOS", function()
    local list, err = FC27.potClassify()
    if not list then showMessage("FC27: " .. err) return end
    showList(list)
  end)
  button(f, 470, y + 34, 174, "EMPEZAR DE NUEVO", function()
    FC27.potReset(); lb.Items.clear(); refreshSteps()
  end)

  button(f, 12, y + 410, 300, "VIGILAR EL SELECCIONADO", function()
    local key = cbKey.ItemIndex == 1 and "RealOvr" or "RealPotential"
    local ok, err = FC27.potWatch((lb.ItemIndex or -1) + 1, key)
    if not ok then showMessage("FC27: " .. err) end
  end)
  mk(createLabel, f, 320, y + 416, 330, nil, "Luego abre fichas: el numero grande es el valor real.")

  -- Modificar
  local yW = y + 452
  mk(createLabel, f, 12, yW, 630, nil,
    "Modificar: esto cambia la copia de la pantalla. Comprueba si se mantiene al cerrar y abrir la ficha.")
  mk(createLabel, f, 12, yW + 26, nil, nil, "Nuevo valor:")
  local eW = mk(createEdit, f, 92, yW + 22, 60)
  local function wKey() return cbKey.ItemIndex == 1 and "RealOvr" or "RealPotential" end
  button(f, 160, yW + 20, 110, "ESCRIBIR", function()
    local ok, err = FC27.potWrite(wKey(), eW.Text)
    if ok then setStatus(wKey() .. " = " .. eW.Text) else showMessage("FC27: " .. tostring(err)) end
  end)
  local bFreeze = button(f, 276, yW + 20, 150, "FIJAR / SOLTAR", function() end)
  bFreeze.OnClick = safe(function()
    local on, err = FC27.potFreeze(wKey(), eW.Text)
    if on == nil then showMessage("FC27: " .. tostring(err)) return end
    bFreeze.Caption = on and "SOLTAR (fijado)" or "FIJAR / SOLTAR"
  end)
  button(f, 432, yW + 20, 212, "BUSCAR SU FICHA ORIGINAL", function()
    local key = wKey()
    local a = cfg.direct[key]
    if not a then showMessage("FC27: primero VIGILA un resultado.") return end
    FC27.playerMenu({[key] = tostring(readTyped(a, fieldType(key)) or "")})
  end)
  mk(createLabel, f, 12, yW + 54, 630, nil,
    "Si al reabrir la ficha vuelve al valor de antes, usa BUSCAR SU FICHA ORIGINAL con ese jugador abierto.")

  local timer = createTimer(nil, false)
  timer.Interval = 300
  timer.OnTimer = function()
    pcall(function()
      local parts = {}
      for _, key in ipairs({"RealPotential", "RealOvr"}) do
        local a = cfg.direct[key]
        if a then
          parts[#parts + 1] = (key == "RealPotential" and "Potencial real: " or "Global real: ") ..
            formatValue(readTyped(a, fieldType(key)), fieldType(key))
        end
      end
      big.Caption = table.concat(parts, "     ")
    end)
  end
  timer.Enabled = true
  FC27.potTimer = timer

  f.OnClose = function()
    pcall(function() timer.destroy() end)
    if FC27.freezeTimer then pcall(function() FC27.freezeTimer.destroy() end) end
    FC27.potTimer, FC27.potForm, FC27.freezeTimer = nil, nil, nil
    return caFree
  end
  f.show()
end

-- Campos que se ofrecen en la ventana de busqueda del jugador
-- Primero los atributos detallados: Ritmo, Tiro, Pase... (los 6 grandes)
-- el juego suele calcularlos a partir de los detallados.
local FP_FORM_FIELDS = {
  "Wage", "Value", "SkillPoints", "Age",
  "SprintSpeed", "Agility", "Finishing", "ShotPower", "ShortPass", "LongPass",
  "BallControl", "Reactions", "Stamina", "Strength", "Jumping", "Composure",
  "Ovr", "Pace", "RealPotential", "RealOvr",
}

function FC27.playerMenu(prefill)
  if type(prefill) ~= "table" then prefill = nil end
  if FC27.playerForm then pcall(function() FC27.playerForm.destroy() end) end
  local f = createForm(false)
  f.Caption = "FC27 - Buscar mi jugador"
  f.Width, f.Height = 640, 720
  f.Position = "poScreenCenter"
  f.BorderStyle = "bsSingle"
  FC27.playerForm = f

  local prof = FC27.loadProfile()
  mk(createLabel, f, 12, 8, 610, nil, prof
    and "Ya tienes plantilla: pulsa AUTO-DETECTAR (no hace falta escribir nada)."
    or  "Primera vez: rellena los datos que veas de tu jugador. Deja vacios los que no sepas.")
  mk(createLabel, f, 12, 26, 610, nil,
    "Pon el salario o el valor de mercado y al menos 3 atributos. Admite 45.000, 12,5M, 850K.")

  local edits = {}
  mk(createLabel, f, 12, 56, 180, nil, "Nombre (opcional)")
  local eName = mk(createEdit, f, 202, 52, 410)
  eName.Text = ""
  for i, key in ipairs(FP_FORM_FIELDS) do
    local col, row = (i - 1) % 2, (i - 1) // 2
    local x, y = 12 + col * 310, 84 + row * 28
    local fd = FIELD[key]
    if fd then
      mk(createLabel, f, x, y + 4, 180, nil, fd.label)
      local e = mk(createEdit, f, x + 190, y, 100)
      e.Text = (prefill and prefill[key]) or ""
      edits[#edits + 1] = {key = key, edit = e}
    end
  end
  local yAfter = 84 + math.ceil(#FP_FORM_FIELDS / 2) * 28 + 6

  local lb = mk(createListBox, f, 12, yAfter + 34, 612, 120)
  local function showCands(cands)
    lb.Items.clear()
    local fp = FC27.fp
    for i, c in ipairs(cands or {}) do
      lb.Items.add(string.format("%2d) %s   puntuacion %d/%d%s", i, hex(c.addr), c.score, fp.total,
        c.hasName and "   (nombre cerca)" or ""))
    end
    if cands and #cands > 0 then lb.ItemIndex = 0 end
  end
  local function done(how)
    if how == "auto" then
      showMessage("FC27: " .. FC27.status ..
        "\nComprueba en el juego que es tu jugador (cambia un valor y mira la pantalla).")
    end
  end

  button(f, 12, yAfter, 200, "BUSCAR MI JUGADOR", function()
    local lines = {}
    if eName.Text and eName.Text:match("%S") then lines[1] = "Name=" .. eName.Text end
    for _, it in ipairs(edits) do
      local t = it.edit.Text
      if t and t:match("%S") then lines[#lines + 1] = it.key .. "=" .. t end
    end
    local cands, err = FC27.findPlayer(table.concat(lines, "\n"))
    if not cands then showMessage("FC27: " .. err) return end
    showCands(cands)
    local best, second = cands[1], cands[2]
    if best and best.score == FC27.fp.total and best.score >= 4 and (not second or second.score < best.score) then
      FC27.usePlayerCandidate(1)
      done("auto")
    elseif best then
      setStatus("Varios candidatos: elige uno de la lista y pulsa USAR SELECCIONADO.")
    end
  end)
  button(f, 218, yAfter, 200, "USAR SELECCIONADO", function()
    local i = (lb.ItemIndex or -1) + 1
    if i < 1 then showMessage("FC27: selecciona un candidato.") return end
    local ok, n = FC27.usePlayerCandidate(i)
    if not ok then showMessage("FC27: " .. n) return end
    done("auto")
  end)
  button(f, 424, yAfter, 200, "AUTO-DETECTAR", function()
    local cands, how = FC27.autoDetectPlayer(nil)
    if not cands then showMessage("FC27: " .. how) return end
    showCands(cands)
    done(how)
  end)

  -- Foto antes / despues
  local yS = yAfter + 164
  mk(createLabel, f, 12, yS, 610, nil,
    "Confirmar con un cambio (lo mas preciso): 1) FOTO ANTES  2) mejora un atributo en el juego")
  mk(createLabel, f, 12, yS + 18, 610, nil,
    "3) elige el atributo y escribe su valor antes y despues  4) FOTO DESPUES")
  button(f, 12, yS + 42, 140, "FOTO ANTES", function()
    local n, err = FC27.snapshotBefore()
    if not n then showMessage("FC27: " .. err) end
  end)
  local snapItems = {}
  for _, fd in ipairs(FIELDS) do
    if PACK[fd.type] then snapItems[#snapItems + 1] = fd end
  end
  local names = {}
  for _, fd in ipairs(snapItems) do names[#names + 1] = fd.key .. " - " .. fd.label end
  local cbSnap = combo(f, 160, yS + 44, 200, names, 0)
  mk(createLabel, f, 368, yS + 48, nil, nil, "antes")
  local eOld = mk(createEdit, f, 404, yS + 44, 50)
  mk(createLabel, f, 460, yS + 48, nil, nil, "despues")
  local eNewV = mk(createEdit, f, 510, yS + 44, 50)
  button(f, 12, yS + 74, 140, "FOTO DESPUES", function()
    local fd = snapItems[(cbSnap.ItemIndex or 0) + 1]
    local matches, how = FC27.snapshotAfter(fd and fd.key, eOld.Text, eNewV.Text)
    if not matches then showMessage("FC27: " .. how) return end
    if how == "confirmado" then
      showMessage("FC27: " .. FC27.status)
    else
      local lines = {}
      for i = 1, math.min(#matches, 10) do lines[#lines + 1] = "  " .. hex(matches[i].addr) end
      showMessage("FC27: " .. FC27.status .. "\n" .. table.concat(lines, "\n"))
    end
  end)

  f.OnClose = function()
    FC27.playerForm = nil
    return caFree
  end
  f.show()
end

-- ------------------------------------------------------------
-- Automatico: espera al juego, se conecta y detecta al jugador si hay
-- plantilla. Se repite si cierras y vuelves a abrir el juego.
-- ------------------------------------------------------------
function FC27.autoTick()
  if FC27.busy then return end
  FC27.busy = true
  local ok, err = pcall(function()
    local pid = findGamePid()
    if pid == 0 then
      if cfg.pid ~= 0 then cfg.pid = 0; FC27.playerFound = false end
      setStatus("Esperando a que abras el juego (" .. cfg.process .. ")...")
      return
    end
    if pid ~= cfg.pid or openedPid() ~= pid then
      FC27.playerFound = false
      if not FC27.connect(true) then return end
    end
    if not FC27.playerFound and not FC27.autoTried and FC27.loadProfile() then
      FC27.autoTried = true
      local cands, how = FC27.autoDetectPlayer(nil, true)
      if how ~= "auto" then
        setStatus("Conectado. No pude detectar al jugador solo: abre BUSCAR MI JUGADOR.")
      end
    end
  end)
  FC27.busy = false
  if not ok then setStatus("Error en modo automatico: " .. tostring(err)) end
end

function FC27.startAuto()
  if FC27.autoTimer then return end
  FC27.autoTimer = createTimer(nil, false)
  FC27.autoTimer.Interval = 3000
  FC27.autoTimer.OnTimer = function() FC27.autoTick() end
  FC27.autoTimer.Enabled = true
  FC27.autoTick()
end

function FC27.stopAuto()
  if FC27.autoTimer then pcall(function() FC27.autoTimer.destroy() end) end
  FC27.autoTimer = nil
end

-- ------------------------------------------------------------
-- Casillas de la tabla: se enganchan con OnActivate. La accion se ejecuta
-- al marcar la casilla y la activacion se cancela, asi que no se ensambla
-- ningun script Auto Assembler y la casilla no se queda marcada.
-- ------------------------------------------------------------
local function autoDetectAction()
  local cands, how = FC27.autoDetectPlayer(nil)
  if not cands then showMessage("FC27: " .. how)
  elseif how == "auto" then showMessage("FC27: " .. FC27.status)
  else FC27.playerMenu() end
end

local function toggleMirror(mr)
  if FC27.mirrorTimer then FC27.stopMirror() else FC27.startMirror() end
  if mr then
    local base = tostring(mr.Description):gsub("^%[ACTIVO%] ", "")
    mr.Description = (FC27.mirrorTimer and "[ACTIVO] " or "") .. base
  end
end

FC27.ACTIONS = {
  [2]  = function() FC27.menu() end,
  [6]  = function() FC27.connect(false) end,
  [3]  = function() FC27.register(); showMessage("FC27: " .. FC27.status) end,
  [4]  = function() FC27.apply(false) end,
  [97] = function() FC27.diagnose() end,
  [7]  = function()
    local v = inputQuery("FC27", "Valor actual de los fondos del club", "")
    if v ~= nil and v ~= "" then FC27.scanMoney(v) end
  end,
  [8]  = function() FC27.scanPreview() end,
  [9]  = function() FC27.scanAssign(0, "ClubFunds") end,
  [98] = function() FC27.playerMenu() end,
  [99] = autoDetectAction,
  [100] = function() FC27.potentialMenu() end,
  [104] = function() FC27.blockMenu() end,
  [96] = toggleMirror,
}

function FC27.hookEntries()
  local al = getAddressList()
  local n = 0
  for i = 0, al.Count - 1 do
    local mr = al.getMemoryRecord(i)
    local action = mr and FC27.ACTIONS[mr.ID]
    if action then
      mr.OnActivate = function(m, before)
        if before then
          FC27.defer(function() action(m) end)
          return false          -- no ensamblar el script; la casilla no se marca
        end
        return true
      end
      n = n + 1
    end
  end
  return n
end

-- ------------------------------------------------------------
-- Menu "FC27" en la barra de Cheat Engine (no depende de las casillas)
-- ------------------------------------------------------------
function FC27.installMenu()
  local mf = getMainForm()
  local mm = mf and mf.Menu
  if not mm then return false end
  local items = mm.Items
  for i = items.Count - 1, 0, -1 do
    if items[i].Caption == "FC27" then items.delete(i) end
  end
  local root = createMenuItem(mm)
  root.Caption = "FC27"
  items.add(root)
  local entries = {
    {"Modo facil", function() FC27.simpleMenu() end},
    {"Abrir panel (avanzado)", function() FC27.menu() end},
    {"Buscar mi jugador", function() FC27.playerMenu() end},
    {"Auto-detectar jugador", autoDetectAction},
    {"Conectar con el juego", function() FC27.connect(false) end},
    {"Aplicar valores por defecto", function() FC27.apply(false) end},
    {"Buscar potencial / global real", function() FC27.potentialMenu() end},
    {"Comprobar ficha del jugador", function() FC27.blockMenu() end},
    {"Diagnostico", function() FC27.diagnose() end},
  }
  for _, e in ipairs(entries) do
    local mi = createMenuItem(mm)
    mi.Caption = e[1]
    mi.OnClick = safe(e[2])
    root.add(mi)
  end
  return true
end

local function stopAutoRefresh()
  if FC27.ui and FC27.ui.timer then
    pcall(function() FC27.ui.timer.destroy() end)
    FC27.ui.timer = nil
  end
end

function FC27.blockMenu()
  if FC27.blockForm then pcall(function() FC27.blockForm.destroy() end) end
  local f = createForm(false)
  f.Caption = "FC27 - Comprobar ficha del jugador"
  f.Width, f.Height = 560, 520
  f.Position = "poScreenCenter"
  f.BorderStyle = "bsSingle"
  FC27.blockForm = f

  mk(createLabel, f, 12, 8, 530, nil,
    "Con tu jugador abierto, escribe el valor REAL de cada atributo (el que ves en el juego).")
  mk(createLabel, f, 12, 26, 530, nil,
    "Si todos valen 99 no sirve: ponlos distintos en el juego primero. Deja vacios los que no sepas.")

  local keys = {
    "Pace", "Shooting", "Passing", "Dribbling", "Defending", "Physical",
    "SprintSpeed", "Agility", "Finishing", "ShortPass", "BallControl", "Stamina",
  }
  local edits = {}
  for i, key in ipairs(keys) do
    local col, row = (i - 1) % 2, (i - 1) // 2
    local x, y = 12 + col * 270, 56 + row * 28
    local fd = FIELD[key]
    mk(createLabel, f, x, y + 4, 150, nil, fd and fd.label or key)
    local e = mk(createEdit, f, x + 160, y, 80)
    edits[#edits + 1] = {key = key, edit = e}
  end
  local yA = 56 + math.ceil(#keys / 2) * 28 + 8

  button(f, 12, yA, 240, "COMPROBAR FICHA", function()
    local values = {}
    for _, it in ipairs(edits) do
      if it.edit.Text and it.edit.Text:match("%S") then values[it.key] = it.edit.Text end
    end
    local txt, err = FC27.checkPlayerBlock(values)
    if not txt then showMessage("FC27: " .. err) end
  end)
  button(f, 262, yA, 280, "USAR ESTE BLOQUE (si salio fiable)", function()
    local ok, err = FC27.useBlock()
    showMessage("FC27: " .. (ok and FC27.status or tostring(err)))
  end)

  f.OnClose = function() FC27.blockForm = nil; return caFree end
  f.show()
end

-- ------------------------------------------------------------
-- MODO FACIL: un solo boton lo intenta todo.
-- Conecta, y si hay plantilla/offsets guardados detecta al jugador solo.
-- Si no, abre la ventana de datos para pedir lo minimo una vez.
-- ------------------------------------------------------------
function FC27.findEverything()
  if not FC27.connect(true) then
    return false, "No encuentro el juego. Abrelo y vuelve a pulsar."
  end
  -- Si ya hay plantilla guardada, detecta al jugador sin preguntar nada.
  if FC27.loadProfile() then
    local cands, how = FC27.autoDetectPlayer(nil, true)
    if how == "auto" then
      return true, "Listo: jugador encontrado y campos asignados."
    end
  end
  -- No se pudo solo: hay que dar los datos una vez.
  return "ask", "Conectado. Dame los datos de tu jugador una vez (se abre la ventana)."
end

local function countAssigned()
  local n = 0
  for _, f in ipairs(FIELDS) do if cfg.direct[f.key] then n = n + 1 end end
  return n
end

function FC27.simpleMenu()
  if FC27.simpleForm then pcall(function() FC27.simpleForm.destroy() end) end
  local f = createForm(false)
  f.Caption = "FC27 - Facil"
  f.Width, f.Height = 460, 300
  f.Position = "poScreenCenter"
  f.BorderStyle = "bsSingle"
  FC27.simpleForm = f

  local title = mk(createLabel, f, 20, 16, 420, nil, "FC27 - Editor facil")
  pcall(function() title.Font.Size = 14; title.Font.Style = "fsBold" end)

  local info = mk(createLabel, f, 20, 50, 420, 60,
    "1) Abre el juego.\n2) Pulsa el boton grande.\n3) Edita los valores en la tabla con doble clic.")

  local bigBtn = mk(createButton, f, 20, 120, 420, 50, "ENCONTRAR TODO")
  pcall(function() bigBtn.Font.Size = 13; bigBtn.Font.Style = "fsBold" end)

  local state = mk(createLabel, f, 20, 180, 420, 40, "Listo. Abre el juego y pulsa ENCONTRAR TODO.")

  local function refresh()
    local n = countAssigned()
    if n > 0 then
      state.Caption = "Campos listos: " .. n .. ". Editalos en la tabla (doble clic en el valor)."
    end
  end

  bigBtn.OnClick = safe(function()
    state.Caption = "Buscando..."
    pcall(processMessages)
    local ok, msg = FC27.findEverything()
    if ok == true then
      state.Caption = msg .. " Campos: " .. countAssigned()
    elseif ok == "ask" then
      state.Caption = msg
      FC27.playerMenu()
    else
      state.Caption = msg
    end
  end)

  button(f, 20, 230, 135, "VER MI JUGADOR", function()
    FC27.playerMenu()
  end)
  button(f, 162, 230, 135, "DINERO / CLUB", function()
    local v = inputQuery("FC27", "Fondos del club que ves ahora en el juego", "")
    if v and v ~= "" then
      FC27.scanMoney(v)
      FC27.menu()
      setStatus("Busque los fondos: en el panel, elige el resultado y asignalo a Fondos del club.")
    end
  end)
  button(f, 304, 230, 136, "MODO AVANZADO", function()
    FC27.menu()
  end)

  refresh()
  f.OnClose = function() FC27.simpleForm = nil; return caFree end
  f.show()
end

function FC27.menu()
  if FC27.panel then pcall(function() FC27.panel.destroy() end) end
  stopAutoRefresh()

  local f = createForm(false)
  f.Caption = "FC27 - Toolkit offline v" .. FC27.VERSION
  f.Width, f.Height = 680, 640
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

  button(f, 12, 562, 652, "BUSCAR MI JUGADOR AUTOMATICAMENTE (huella / plantilla)", FC27.playerMenu)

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
    pcall(FC27.hookEntries)
    local okM, errM = pcall(FC27.installMenu)
    if not okM then setStatus("No se pudo crear el menu FC27: " .. tostring(errM)) end
    local ok, err = pcall(FC27.simpleMenu)
    if not ok then reportError(err) end
    pcall(FC27.startAuto)
  end
  t.Enabled = true
end
