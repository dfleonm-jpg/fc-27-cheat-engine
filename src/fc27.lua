-- ============================================================
-- FC27 OFFLINE - Toolkit para Modo Carrera (uso personal, sin conexion)
-- Flujo: CONECTAR -> BUSCAR -> REFINAR/CAMBIO -> ASIGNAR a un campo
-- Las direcciones se encuentran escaneando; no hay offsets inventados.
-- ============================================================
FC27 = FC27 or {}
FC27.cfg = FC27.cfg or {
  process = "FC27.exe",
  playerBase = 0,
  direct = {},
  val = {
    Money = 999999999, FCPoints = 999999, CareerPoints = 999999,
    ClubFunds = 999999999, ManagerBudget = 999999999,
    ManagerWage = 999999999, ManagerRep = 100, GameSpeed = 1.0,
    Ovr = 99, RealOvr = 99, DisplayOvr = 99,
    RealPotential = 99, DisplayPotential = 99, Interest = 1,
    Age = 16, Energy = 100, Morale = 100, Confidence = 100, Relation = 100,
    Pace = 99, Shooting = 99, Passing = 99, Dribbling = 99, Defending = 99, Physical = 99,
    Value = 999999999, Wage = 999999, SkillPoints = 999, AttrPoints = 999, TrainingPts = 999,
    Objectives = 1, Badges = 4294967295
  }
}

local c = FC27.cfg
c.direct = c.direct or {}
FC27.addr = FC27.addr or {}
FC27.symbols = FC27.symbols or {}
FC27.scanActive = false
FC27.ms = nil  -- no reutilizar un MemScan de una carga anterior de la tabla
FC27.fl = nil

local baseFields = {
  "Money","FCPoints","CareerPoints","ClubFunds",
  "ManagerBudget","ManagerWage","ManagerRep","GameSpeed"
}
local playerKeys = {
  "Age","Ovr","Value","Wage","Energy","SkillPoints","AttrPoints",
  "Pace","Shooting","Passing","Dribbling","Defending","Physical",
  "Strength","SprintSpeed","Agility","Reactions","BallControl",
  "ShortPass","LongPass","Finishing","ShotPower","LongShots",
  "Heading","Interception","Tackling","Positioning","Stamina",
  "Jumping","Balance","Composure","Badges","Badge1","Badge2","Badge3",
  "Badge4","Badge5","Badge6","Badge7","Badge8","Morale","Confidence",
  "Relation","TrainingPts","Objectives","RealPotential","RealOvr",
  "DisplayPotential","DisplayOvr","Interest"
}
local defaultKinds = {
  Money="int64", FCPoints="int", CareerPoints="int", ClubFunds="int64",
  ManagerBudget="int64", ManagerWage="int64", ManagerRep="int", GameSpeed="float",
  Value="int", Wage="int", Badges="int", Interest="int",
  SkillPoints="int", AttrPoints="int", TrainingPts="int"
}

local allFields = {}
for _, k in ipairs(baseFields) do allFields[#allFields + 1] = k end
for _, k in ipairs(playerKeys) do allFields[#allFields + 1] = k end

local function setStatus(txt)
  FC27.status = tostring(txt)
  if FC27.statusLabel then
    pcall(function() FC27.statusLabel.Caption = "Estado: " .. FC27.status end)
  end
end

-- Ejecuta fn fuera del script Auto Assembler (en el siguiente ciclo del
-- hilo principal). Abrir procesos o recargar simbolos mientras CE ensambla
-- un script puede provocar access violation.
function FC27.defer(fn)
  local t = createTimer(nil, false)
  t.Interval = 50
  t.OnTimer = function(timer)
    timer.destroy()
    local ok, err = pcall(fn)
    if not ok then
      setStatus("Error: " .. tostring(err))
      showMessage("FC27 error Lua:\n" .. tostring(err))
    end
  end
  t.Enabled = true
end

local function getAddr(key)
  return FC27.addr["FC27_" .. key] or FC27.addr[key]
end

local function currentPid()
  local pid = 0
  pcall(function() pid = getOpenedProcessID() end)
  return pid or 0
end

local function isReadable(a)
  local ok, v = pcall(readBytes, a, 1, true)
  return ok and type(v) == "table" and v[1] ~= nil
end

function FC27.connect(silent)
  pcall(function() openProcess(c.process or "FC27.exe") end)
  local pid = currentPid()
  if pid ~= 0 then
    pcall(reinitializeSymbolhandler)
    setStatus("Conectado a " .. c.process .. " (PID: " .. pid .. ")")
    if not silent then showMessage("FC27: " .. FC27.status) end
    return true
  end
  setStatus("No se encontro " .. c.process .. ". Abre el juego primero.")
  if not silent then showMessage("FC27: " .. FC27.status) end
  return false
end

-- Registra FC27_<Campo> para cada direccion asignada, usando registerSymbol
-- directamente (mas simple y fiable que generar codigo Auto Assembler).
function FC27.register()
  if currentPid() == 0 then
    setStatus("No hay proceso abierto; no se registraron direcciones.")
    return false
  end

  for i = 1, #FC27.symbols do
    pcall(unregisterSymbol, FC27.symbols[i])
  end
  FC27.addr = {}
  FC27.symbols = {}

  for _, key in ipairs(allFields) do
    local a = tonumber(c.direct[key])
    if a and a > 0 and isReadable(a) then
      local name = "FC27_" .. key
      local ok = pcall(registerSymbol, name, string.format("%X", a), true)
      if ok then
        FC27.symbols[#FC27.symbols + 1] = name
        FC27.addr[name] = a
        FC27.addr[key] = a
      end
    end
  end

  setStatus("Simbolos validos registrados: " .. tostring(#FC27.symbols))
  return true
end

function FC27.apply(silent)
  if currentPid() == 0 then
    if not silent then showMessage("FC27: conecta el juego primero.") end
    return 0
  end

  local n, skipped = 0, 0
  local function safeWrite(address, value, kind)
    local a = tonumber(address)
    local v = tonumber(value)
    if not a or a <= 0 or not v or not isReadable(a) then
      skipped = skipped + 1
      return
    end

    local okWrite, result
    if kind == "int64" then
      okWrite, result = pcall(writeQword, a, math.floor(v))
    elseif kind == "float" then
      okWrite, result = pcall(writeFloat, a, v)
    elseif kind == "byte" then
      okWrite, result = pcall(writeBytes, a, math.min(255, math.max(0, math.floor(v))))
    else
      okWrite, result = pcall(writeInteger, a, math.floor(v))
    end

    if okWrite and result ~= false then n = n + 1 else skipped = skipped + 1 end
  end

  for _, k in ipairs(allFields) do
    safeWrite(getAddr(k), c.val[k], defaultKinds[k] or "byte")
  end

  setStatus(n .. " escrituras aceptadas; " .. skipped .. " omitidas (sin direccion).")
  if not silent then showMessage("FC27: " .. FC27.status) end
  return n
end

-- Espejo: copia potencial/OVR real a los campos que muestra la UI y fija
-- Interes = 1. Solo actua sobre los campos que tengas asignados.
function FC27.startMirror()
  if FC27.mirrorTimer then return end
  local initialPid = currentPid()
  if initialPid == 0 then
    showMessage("FC27: conecta el juego antes de activar el espejo.")
    return
  end
  if not (getAddr("RealPotential") and getAddr("DisplayPotential"))
     and not (getAddr("RealOvr") and getAddr("DisplayOvr"))
     and not getAddr("Interest") then
    showMessage("FC27: asigna primero Real/Display Potential, Real/Display Ovr o Interest con el escaner.")
    return
  end

  FC27.mirrorTimer = createTimer(nil, false)
  FC27.mirrorTimer.Interval = 500
  FC27.mirrorTimer.OnTimer = function()
    local okTimer = pcall(function()
      if currentPid() ~= initialPid then
        FC27.stopMirror()
        setStatus("Espejo detenido: el proceso cambio o se cerro.")
        return
      end

      local function copyByte(sourceKey, targetKey)
        local s, t = getAddr(sourceKey), getAddr(targetKey)
        if not s or not t then return end
        local okS, sv = pcall(readBytes, s, 1, true)
        if okS and type(sv) == "table" and sv[1] ~= nil and isReadable(t) then
          pcall(writeBytes, t, sv[1])
        end
      end

      copyByte("RealPotential", "DisplayPotential")
      copyByte("RealOvr", "DisplayOvr")

      local interest = getAddr("Interest")
      if interest and isReadable(interest) then
        pcall(writeInteger, interest, 1)
      end
    end)
    if not okTimer then
      FC27.stopMirror()
      setStatus("Espejo detenido por error de memoria.")
    end
  end
  FC27.mirrorTimer.Enabled = true
  setStatus("Espejo activo.")
end

function FC27.stopMirror()
  if not FC27.mirrorTimer then return end
  pcall(function() FC27.mirrorTimer.destroy() end)
  FC27.mirrorTimer = nil
end

function FC27.diagnose()
  FC27.connect(true)
  FC27.register()
  local lines = {
    "FC27: " .. tostring(FC27.status),
    "PID: " .. tostring(currentPid()),
    "Simbolos registrados: " .. tostring(#FC27.symbols),
  }
  for _, k in ipairs(allFields) do
    if c.direct[k] then
      lines[#lines + 1] = string.format("  %s = %X%s", k, c.direct[k],
        getAddr(k) and "" or "  (no legible)")
    end
  end
  showMessage(table.concat(lines, "\n"))
end

-- ===== ESCANER =====
local vtMap = {["Byte"]=vtByte, ["4 Bytes"]=vtDword, ["8 Bytes"]=vtQword, ["Float"]=vtSingle}

-- IMPORTANTE: la FoundList se crea UNA vez por MemScan y nunca se destruye.
-- createFoundList(ms) guarda la lista en ms.attachedFoundlist, y CE llama a
-- attachedFoundlist.Deinitialize() antes de cada newScan/firstScan/nextScan.
-- Si la lista se destruye, ese puntero queda colgando -> access violation.
local function getMemScan()
  if not FC27.ms then
    FC27.ms = createMemScan()
    FC27.fl = nil
  end
  return FC27.ms
end

local function updateResults()
  if not FC27.resultMemo then return end
  if not FC27.fl then
    FC27.resultMemo.Lines.Text = "Sin resultados listados."
    return
  end
  local cnt = FC27.fl.Count
  local lines = {"Total resultados: " .. tostring(cnt)}
  for i = 0, math.min(cnt, 30) - 1 do
    lines[#lines + 1] = string.format("%d) %s = %s", i + 1,
      tostring(FC27.fl.Address[i]), tostring(FC27.fl.Value[i]))
  end
  if cnt > 30 then lines[#lines + 1] = "... refina para reducir la lista" end
  FC27.resultMemo.Lines.Text = table.concat(lines, "\n")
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
  updateResults()
  setStatus("Escaneo listo: " .. tostring(FC27.fl.Count) .. " resultados.")
end

function FC27.firstScan(valText, typeName)
  if not FC27.connect(true) then
    showMessage("FC27: abre el juego primero antes de buscar.")
    return
  end
  local ms = getMemScan()
  ms.newScan()
  FC27.scanType = typeName

  local vt = vtMap[typeName] or vtDword
  local align = (vt == vtByte) and "1" or "4"
  ms.OnScanDone = nil

  setStatus("Buscando " .. tostring(valText) .. " (" .. tostring(typeName) .. ")...")
  ms.firstScan(
    soExactValue, vt, rtRounded, tostring(valText), "",
    0, 0x00007fffffffffff, "+W-C", fsmAligned, align,
    false, true, false, false
  )
  ms.waitTillDone()
  collectResults(ms)
end

function FC27.nextScan(option, valText)
  if not FC27.ms or not FC27.scanActive then
    showMessage("Haz primero un BUSCAR antes de refinar.")
    return
  end
  FC27.ms.OnScanDone = nil
  setStatus("Refinando resultados...")
  FC27.ms.nextScan(
    option, rtRounded, tostring(valText or ""), "",
    false, true, false, false, false, ""
  )
  FC27.ms.waitTillDone()
  collectResults(FC27.ms)
end

function FC27.scanMoney(v)
  FC27.firstScan(tostring(v or "0"), "8 Bytes")
end

function FC27.scanPreview()
  if FC27.panel then
    updateResults()
    pcall(function() FC27.panel.show() end)
  else
    FC27.menu()
  end
end

-- index empieza en 0 (resultado 1 = index 0)
function FC27.scanAssign(index, fieldName)
  if not FC27.fl or index < 0 or index >= FC27.fl.Count then
    showMessage("FC27: no hay resultados en ese indice. Haz BUSCAR primero.")
    return
  end
  local a = tonumber(FC27.fl.Address[index], 16)
  if not a or a == 0 then
    showMessage("FC27: direccion no valida.")
    return
  end
  c.direct[fieldName] = a
  FC27.register()
  setStatus(fieldName .. " asignado a " .. string.format("%X", a))
  showMessage("FC27: " .. fieldName .. " = " .. string.format("%X", a) .. " registrado.")
end

-- ===== INTERFAZ =====
local function safe(fn)
  return function()
    local ok, err = pcall(fn)
    if not ok then
      setStatus("Error: " .. tostring(err))
      showMessage("FC27 error Lua:\n" .. tostring(err))
    end
  end
end

local function mk(ctor, parent, left, top, width, height, caption)
  local o = ctor(parent)
  o.Left, o.Top = left, top
  if width then o.Width = width end
  if height then o.Height = height end
  if caption then o.Caption = caption end
  return o
end

function FC27.menu()
  if FC27.panel then pcall(function() FC27.panel.destroy() end) end

  local f = createForm(false)
  f.Caption = "FC27 - Toolkit offline v5.2"
  f.Width, f.Height = 640, 500
  f.Position = "poScreenCenter"
  FC27.panel = f

  FC27.statusLabel = mk(createLabel, f, 12, 10, 610, nil, "Estado: Listo")

  mk(createButton, f, 12, 34, 145, 28, "CONECTAR").OnClick = safe(function() FC27.connect(false) end)
  mk(createButton, f, 165, 34, 145, 28, "APLICAR VALORES").OnClick = safe(function() FC27.apply(false) end)
  mk(createButton, f, 318, 34, 145, 28, "DIAGNOSTICO").OnClick = safe(function() FC27.diagnose() end)

  -- Fila de escaneo
  mk(createLabel, f, 12, 78, nil, nil, "Valor:")
  local eVal = mk(createEdit, f, 55, 74, 100)
  eVal.Text = "85"

  local cbType = mk(createComboBox, f, 165, 74, 95)
  for _, t in ipairs({"Byte", "4 Bytes", "8 Bytes", "Float"}) do cbType.Items.Add(t) end
  cbType.ItemIndex = 0
  cbType.Style = "csDropDownList"

  mk(createButton, f, 270, 72, 80, 26, "BUSCAR").OnClick = safe(function() FC27.firstScan(eVal.Text, cbType.Text) end)
  mk(createButton, f, 358, 72, 80, 26, "REFINAR").OnClick = safe(function() FC27.nextScan(soExactValue, eVal.Text) end)
  mk(createButton, f, 446, 72, 80, 26, "CAMBIO").OnClick = safe(function() FC27.nextScan(soChanged, "") end)
  mk(createButton, f, 534, 72, 90, 26, "SIN CAMBIO").OnClick = safe(function() FC27.nextScan(soUnchanged, "") end)

  -- Fila de asignacion: resultado N -> campo
  mk(createLabel, f, 12, 116, nil, nil, "Resultado #")
  local eIdx = mk(createEdit, f, 85, 112, 50)
  eIdx.Text = "1"
  mk(createLabel, f, 145, 116, nil, nil, "al campo:")
  local cbField = mk(createComboBox, f, 210, 112, 180)
  for _, k in ipairs(allFields) do cbField.Items.Add(k) end
  cbField.ItemIndex = 0
  cbField.Style = "csDropDownList"
  mk(createButton, f, 400, 110, 100, 26, "ASIGNAR").OnClick = safe(function()
    local idx = tonumber(eIdx.Text)
    if not idx then showMessage("Numero de resultado invalido.") return end
    FC27.scanAssign(math.floor(idx) - 1, cbField.Text)
  end)

  local res = mk(createMemo, f, 12, 148, 612, 330)
  res.ReadOnly = true
  res.ScrollBars = "ssVertical"
  FC27.resultMemo = res

  f.OnClose = function()
    FC27.panel = nil
    FC27.resultMemo = nil
    FC27.statusLabel = nil
    return caFree
  end

  FC27.connect(true)
  updateResults()
  f.show()
end
