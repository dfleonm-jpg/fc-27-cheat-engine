"""Prueba FC27.CT con un simulador de la API Lua de Cheat Engine.

Requiere:  pip install lupa
Uso:       python3 tests/run_tests.py

Carga el script Lua tal como esta dentro de FC27.CT y recorre los flujos
principales: conectar, buscar, refinar varias veces (el caso que daba access
violation), asignar, aplicar, espejo, sesion, recarga y acciones de la tabla.
"""
import re
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

import lupa

ROOT = Path(__file__).resolve().parent.parent
ct = ET.parse(ROOT / "FC27.CT").getroot()
TABLE_LUA = ct.find("LuaScript").text
MOCK_LUA = (ROOT / "tests" / "mock_ce.lua").read_text(encoding="utf-8")
VT = {"Byte": 0, "2 Bytes": 1, "4 Bytes": 2, "8 Bytes": 3, "Float": 4, "Double": 5}

failures = []


def call2(L, expr):
    """Evalua una llamada Lua y devuelve siempre (primer valor, segundo valor)."""
    t = L.eval(f"table.pack({expr})")
    return t[1], t[2]


def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        failures.append(msg)


def new_runtime():
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK_LUA)
    tmp = tempfile.mkdtemp() + "/"
    L.execute(f'MOCK.tmp = "{tmp}"')
    L.execute("FC27 = {NO_AUTO_PANEL = true}")
    # Entradas de la tabla con direccion simbolica, como las crea CE
    for e in ct.iter("CheatEntry"):
        addr, vt = e.find("Address"), e.find("VariableType")
        eid = e.find("ID").text
        desc = e.find("Description").text.strip('"').replace('"', "'")
        a = f'Address="{addr.text}", ' if addr is not None else ""
        t = f"Type={VT[vt.text]}, " if vt is not None and vt.text in VT else ""
        L.execute(f'MOCK.memrecs[#MOCK.memrecs+1] = {{{a}{t}ID={eid}, Description="{desc}"}}')
    return L


def setup_game(L):
    L.execute("""
      MOCK.procs[4242] = "FC27.exe"
      MOCK.map(0x10000, 0x100)
      MOCK.set(0x10040, vtDword, 5000000)   -- fondos del club
      MOCK.set(0x10080, vtDword, 5000000)   -- otro valor igual (senuelo)
      MOCK.set(0x10010, vtByte, 85)         -- OVR
      MOCK.set(0x10020, vtByte, 90)         -- potencial real
      MOCK.set(0x10021, vtByte, 70)         -- potencial mostrado
      MOCK.set(0x10030, vtDword, 7)         -- interes
    """)


def msgs(L):
    return list(L.eval("MOCK.messages").values())


def lua_errors(L):
    return [m for m in msgs(L) if "error Lua" in m or "ACCESS VIOLATION" in m]


def memrec_type(L, key):
    return L.eval(f"""(function() for _, m in ipairs(MOCK.memrecs) do
      if m.Address == "FC27_{key}" then return m.Type end end end)()""")


# ---------------------------------------------------------------
print("0. Al cargar la tabla se abre el panel y las acciones estan a la vista")
L0 = new_runtime()
L0.execute("FC27 = nil")
L0.execute('MOCK.procs[4242] = "FC27.exe"; MOCK.map(0x10000, 0x10)')
L0.execute(TABLE_LUA)
L0.execute("MOCK.tick()")
check(L0.eval("FC27.simpleForm ~= nil"), "la ventana facil se abre sola al cargar la tabla")
check("Facil" in L0.eval("MOCK.form.Caption"), "titulo de la ventana facil")
top = [e.find("Description").text for e in ct.find("CheatEntries")]
check(any("ABRIR PANEL" in d for d in top), "ABRIR PANEL esta en el primer nivel de la tabla")
check(all(e.find("CheatEntries") is None for e in ct.iter("CheatEntry")), "no hay grupos plegables")
check(L0.eval('MOCK.menuItem("FC27/Modo facil") ~= nil'), "menu FC27 tiene Modo facil")
check(L0.eval('MOCK.menuItem("FC27/Auto-detectar jugador") ~= nil'), "menu tiene Auto-detectar jugador")
check(L0.eval("FC27.autoTimer ~= nil"), "modo automatico arrancado")
check(L0.eval("getOpenedProcessID()") == 4242, "modo automatico se conecta solo al juego")
action_ids = [int(e.find("ID").text) for e in ct.iter("CheatEntry") if e.find("AssemblerScript") is not None]
for aid in action_ids:
    res = L0.eval(f"MOCK.check({aid})")
    L0.execute("MOCK.tick()")
    check(res == "cancelado", f"casilla {aid}: ejecuta la accion sin ensamblar el script")
check(not lua_errors(L0), "ninguna casilla produce error Lua")
L0.execute('MOCK.menuItem("FC27/Diagnostico").OnClick()')
check(any(m.startswith("FC27 toolkit") for m in msgs(L0)), "el menu FC27 ejecuta acciones")

print("1. Carga de la tabla y conexion")
L = new_runtime()
setup_game(L)
L.execute(TABLE_LUA)
check(L.eval("FC27.VERSION") is not None, "el script de la tabla carga")
check(L.eval("#FC27.FIELDS") > 50, "FC27.FIELDS generado desde fields.json")
check(L.eval("FC27.connect(true)") is True, "conecta con FC27.exe")
check(L.eval("getOpenedProcessID()") == 4242, "proceso abierto por PID")

print("2. Buscar y refinar varias veces (antes: access violation)")
L.execute('FC27.firstScan("5000000", "4 Bytes")')
check(L.eval("FC27.fl.Count") == 2, "BUSCAR encuentra 2 resultados")
L.execute("MOCK.set(0x10080, vtDword, 5000001)")
L.execute('FC27.nextScan(soExactValue, "5000000")')
check(L.eval("FC27.fl.Count") == 1, "REFINAR deja 1 resultado")
L.execute('FC27.nextScan(soUnchanged, "")')
L.execute('FC27.nextScan(soExactValue, "5000000")')
check(L.eval("FC27.fl.Count") == 1, "tercer y cuarto refinado sin fallo")
L.execute('FC27.firstScan("5000000", "4 Bytes")')
check(L.eval("FC27.fl.Count") == 1, "segundo BUSCAR reutiliza la lista sin fallo")
check(not lua_errors(L), "sin errores Lua ni access violation")

print("3. Asignar y aplicar")
L.execute('FC27.scanAssign(0, "ClubFunds", true)')
check(L.eval("MOCK.symbols.FC27_ClubFunds") == 0x10040, "simbolo FC27_ClubFunds registrado")
L.execute('FC27.firstScan("85", "Byte")')
check(L.eval("FC27.fl.Count") == 1, "OVR (Byte) encontrado")
L.execute('FC27.scanAssign(0, "Money", true)')  # Money es 8 Bytes en la tabla
check(memrec_type(L, "Money") == VT["Byte"], "la entrada Money se ajusta al tipo buscado (Byte)")
L.execute('FC27.cfg.direct.Money, FC27.cfg.types.Money = nil, nil; FC27.register(true)')
L.execute('FC27.scanAssign(0, "Ovr", true)')
n = L.eval("FC27.apply(true)")
check(n == 2, f"APLICAR escribe 2 campos (escribio {n})")
check(L.eval("readInteger(0x10040)") == 999999999, "fondos = 999999999")
check(L.eval("readBytes(0x10010,1,true)[1]") == 99, "OVR = 99")
check(L.eval("MOCK.get(0x10044, vtDword)") == 0, "no pisa los bytes de al lado")

print("4. Validacion de entradas")
before = len(msgs(L))
L.execute('FC27.firstScan("abc", "Byte")')
L.execute('FC27.firstScan("300", "Byte")')
L.execute('FC27.firstScan("1.5", "4 Bytes")')
new = msgs(L)[before:]
check(len(new) == 3 and all("FC27:" in m for m in new), "rechaza texto, fuera de rango y decimales")
ok, err = call2(L, 'FC27.writeField("Ovr", "999")')
check(ok is False and "Byte" in str(err), "ESCRIBIR rechaza 999 en un Byte")

print("5. Valor desconocido + aumento")
L.execute('FC27.firstScan("", "Byte", soUnknownValue)')
check(L.eval("FC27.regionScan") is True, "BUSCAR DESCONOCIDO queda pendiente de refinar")
check(L.eval('FC27.scanAssign(0, "Age", true)') is False, "no deja asignar antes de refinar")
L.execute("MOCK.set(0x10020, vtByte, 91)")
L.execute('FC27.nextScan(soIncreasedValue, "")')
check(L.eval("FC27.fl.Count") == 1 and L.eval("FC27.fl.Address[0]") == "10020", "AUMENTO encuentra el byte")
L.execute('FC27.scanAssign(0, "RealPotential", true)')
L.execute('FC27.firstScan("70", "Byte"); FC27.scanAssign(0, "DisplayPotential", true)')
L.execute('FC27.firstScan("7", "4 Bytes"); FC27.scanAssign(0, "Interest", true)')

print("6. Espejo")
check(L.eval("FC27.startMirror()") is True, "espejo arranca")
L.execute("MOCK.tick()")
check(L.eval("readBytes(0x10021,1,true)[1]") == 91, "potencial mostrado = real (91)")
check(L.eval("readInteger(0x10030)") == 1, "interes = 1")
L.execute("FC27.stopMirror()")
check(L.eval("FC27.mirrorTimer") is None, "espejo se detiene")

print("7. Panel")
L.execute("FC27.menu()")
check(L.eval("FC27.panel ~= nil"), "panel creado")
L.execute("MOCK.tick()")
check(L.eval("FC27.ui.list.Items.Count") == 1, "lista de resultados rellenada")
for b in ["CONECTAR", "DIAGNOSTICO", "BUSCAR", "EXACTO", "AUMENTO", "DISMINUYO", "CAMBIO",
          "SIN CAMBIO", "ASIGNAR", "ESCRIBIR EN EL CAMPO", "GUARDAR COMO VALOR POR DEFECTO",
          "APLICAR VALORES POR DEFECTO", "BUSCAR DESCONOCIDO", "QUITAR DIRECCION"]:
    L.execute(f'MOCK.click("{b}")')
check(not lua_errors(L), "todos los botones responden sin error Lua")
diag = [m for m in msgs(L) if m.startswith("FC27 toolkit")]
check(diag and "Interest" in diag[-1], "DIAGNOSTICO lista los campos asignados")

print("8. Recarga de la tabla con el panel abierto")
L.execute("FC27.startMirror()")
L.execute(TABLE_LUA)
check(L.eval("FC27.mirrorTimer") is None and L.eval("FC27.panel") is None, "recarga limpia espejo y panel")
check(L.eval("MOCK.liveTimers()") == 0, "no quedan timers vivos")
check(L.eval("FC27.cfg.direct.ClubFunds") == 0x10040, "conserva direcciones si el juego sigue abierto")

print("9. Sesion tras reiniciar Cheat Engine")
L.execute("FC27.saveSession()")
tmp = L.eval("MOCK.tmp")
L2 = new_runtime()
setup_game(L2)
L2.execute(f'MOCK.tmp = "{tmp}"')
L2.execute(TABLE_LUA)
L2.execute("FC27.connect(true)")
check(L2.eval("FC27.cfg.direct.ClubFunds") == 0x10040, "recupera direcciones del archivo de sesion")
check(L2.eval("MOCK.symbols.FC27_ClubFunds") == 0x10040, "y vuelve a registrar los simbolos")

print("10. Juego reiniciado (PID nuevo)")
L2.execute('MOCK.procs = {[5555] = "FC27.exe"}; MOCK.opened = 0')
L2.execute("FC27.connect(true)")
check(L2.eval("next(FC27.cfg.direct)") is None, "descarta direcciones del PID anterior")

print("11. Acciones de la tabla (scripts Auto Assembler)")
L3 = new_runtime()
setup_game(L3)
L3.execute(TABLE_LUA)
for e in ct.iter("CheatEntry"):
    s = e.find("AssemblerScript")
    if s is None:
        continue
    desc = e.find("Description").text
    enable = s.text.split("[DISABLE]")[0]
    for block in re.findall(r"\{\$lua\}(.*?)\{\$asm\}", enable, re.S):
        L3.execute("memrec = {Active = true}")
        L3.execute("local syntaxcheck = false\n" + block)
        L3.execute("MOCK.tick()")
        one_shot = e.find("ID").text != "96"
        if one_shot:
            check(L3.eval("memrec.Active") is False, f"{desc} -> se desmarca sola")
check(not lua_errors(L3), "ninguna accion produce error Lua")

L4 = new_runtime()
L4.execute("memrec = {Active = true}")
block = re.findall(r"\{\$lua\}(.*?)\{\$asm\}",
                   next(e for e in ct.iter("AssemblerScript")).text, re.S)[0]
L4.execute("local syntaxcheck = false\n" + block)
check(any("no esta cargado" in m for m in msgs(L4)), "aviso claro si el Lua de la tabla no se ejecuto")

print("12. Buscar mi jugador (huella) y auto-deteccion con plantilla")
FP_SETUP = """
  MOCK.procs[4242] = "FC27.exe"
  MOCK.map(0x20000, 0x3000)
  -- mi jugador: salario 45000; edad, ritmo y tiro cerca
  local function player(base, wage, age, pace, sho)
    MOCK.set(base, vtDword, wage)
    MOCK.set(base + 0x10, vtByte, age)
    MOCK.set(base + 0x14, vtByte, pace)
    MOCK.set(base + 0x15, vtByte, sho)
  end
  player(0x20800, 45000, 24, 88, 81)
  player(0x21800, 45000, 30, 60, 55)   -- otro jugador con el mismo salario
"""
L5 = new_runtime()
L5.execute(FP_SETUP)
L5.execute(TABLE_LUA)
cands, err = call2(L5, 'FC27.findPlayer("Wage=45000\\nAge=24\\nPace=88\\nShooting=81")')
check(cands is not None, f"findPlayer devuelve candidatos ({err})")
best = L5.eval("FC27.fp.cands[1]")
check(best is not None and best.addr == 0x20800 and best.score == 3, "el mejor candidato es mi jugador con 3/3")
check(L5.eval("FC27.fp.cands[2] == nil or FC27.fp.cands[2].score < 3"), "el otro jugador puntua menos")
L5.execute("FC27.usePlayerCandidate(1)")
check(L5.eval("FC27.cfg.direct.Pace") == 0x20814 and L5.eval("FC27.cfg.direct.Age") == 0x20810,
      "asigna Pace y Age en su sitio")
check(L5.eval("FC27.loadProfile() ~= nil and FC27.loadProfile().offsets.Pace == 0x14"), "plantilla guardada")
ok, err = call2(L5, 'FC27.findPlayer("Wage=45000\\nAge=24")')
check(ok is None and "al menos 3" in str(err), "pide al menos 3 datos")
ok, err = call2(L5, 'FC27.findPlayer("Wage=45000\\nFoo=1\\nAge=2")')
check(ok is None and "desconocido" in str(err), "rechaza campos desconocidos")

tmp5 = L5.eval("MOCK.tmp")
L6 = new_runtime()
L6.execute(f'MOCK.tmp = "{tmp5}"')
L6.execute(FP_SETUP.replace("0x20800, 45000, 24, 88, 81", "0x22000, 52000, 25, 89, 82")
                   .replace("0x21800, 45000, 30", "0x21800, 52000, 0"))
L6.execute(TABLE_LUA)
cands, how = call2(L6, 'FC27.autoDetectPlayer("52000")')
check(how == "auto", f"auto-detecta con solo el salario nuevo ({how})")
check(L6.eval("FC27.cfg.direct.Pace") == 0x22014, "y ubica Pace en la ficha que se movio")
check(L6.eval("readBytes(FC27.cfg.direct.Shooting, 1, true)[1]") == 82, "Shooting apunta al valor correcto")

print("12a. Numeros sueltos por casualidad no cuentan como jugador (caso real del usuario)")
L8 = new_runtime()
L8.execute("""
  MOCK.procs[4242] = "FC27.exe"
  MOCK.map(0x30000, 0x3000)
  -- falso: mismo salario y los mismos numeros, pero repartidos lejos unos de otros
  MOCK.set(0x30800, vtDword, 550)
  MOCK.set(0x30800 - 0x300, vtByte, 18); MOCK.set(0x30800 + 0x90, vtByte, 75)
  MOCK.set(0x30800 + 0x1E0, vtByte, 82); MOCK.set(0x30800 + 0x260, vtByte, 64)
  -- real: los atributos juntos
  MOCK.set(0x31C00, vtDword, 550)
  MOCK.bytes(0x31C00 + 0x40, {18, 75, 82, 64})
""")
L8.execute(TABLE_LUA)
cands, err = call2(L8, 'FC27.findPlayer("Wage=550\\nAge=18\\nSprintSpeed=75\\nFinishing=82\\nShortPass=64")')
best = L8.eval("FC27.fp.cands[1]")
check(best is not None and best.addr == 0x31C00 and best.score == 4, "gana el candidato con los datos juntos (4/4)")
second = L8.eval("FC27.fp.cands[2]")
check(second is None or second.score <= 1, "el de numeros sueltos no puntua sus bytes")

print("12d. Nombre y foto antes/despues")
L9 = new_runtime()
L9.execute("""
  MOCK.procs[4242] = "FC27.exe"
  MOCK.map(0x40000, 0x4000)
  local function player(base, name)
    MOCK.set(base, vtDword, 550)
    MOCK.bytes(base + 0x40, {18, 75, 82, 64})
    if name then
      local t = {}
      for i = 1, #name do t[#t + 1] = name:byte(i); t[#t + 1] = 0 end
      MOCK.bytes(base + 0x100, t)
    end
  end
  player(0x40800, "Dario Leon")      -- mi jugador, nombre en UTF-16
  player(0x42800, nil)               -- copia identica sin nombre (p. ej. la de la UI)
""")
L9.execute(TABLE_LUA)
call2(L9, 'FC27.findPlayer("Name=Dario Leon\\nWage=550\\nAge=18\\nSprintSpeed=75\\nFinishing=82")')
best = L9.eval("FC27.fp.cands[1]")
check(best.addr == 0x40800 and best.hasName, "el nombre desempata entre dos fichas iguales")
n, err = call2(L9, "FC27.snapshotBefore()")
check(n == 2, f"foto antes de los candidatos ({n} {err})")
L9.execute("MOCK.set(0x40841, vtByte, 76)")   # en el juego: Velocidad de sprint 75 -> 76
m, how = call2(L9, 'FC27.snapshotAfter("SprintSpeed", "75", "76")')
check(how == "confirmado", f"foto despues confirma el dato ({how})")
check(L9.eval("FC27.cfg.direct.SprintSpeed") == 0x40841, "SprintSpeed asignado al byte que cambio")
check(L9.eval("FC27.cfg.direct.Wage") == 0x40800, "y el resto de la ficha confirmada se asigna")
m, err = call2(L9, 'FC27.snapshotAfter("SprintSpeed", "80", "81")')
check(m is None and "ningun byte" in str(err), "avisa si no cambio nada")
L9.execute("FC27.playerMenu()")
for b in ["FOTO ANTES", "FOTO DESPUES"]:
    L9.execute(f'MOCK.click("{b}")')
check(not lua_errors(L9), "botones de foto sin error Lua")

print("14. Buscar potencial real con rangos de varios jugadores")
LP = new_runtime()
LP.execute("""
  MOCK.procs[4242] = "FC27.exe"
  -- memoria de fondo con bytes fijos variados
  MOCK.map(0x60000, 0x2000)
  local seed = 12345
  local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed % 256 end
  for a = 0x60000, 0x61FFF do MOCK.mem[a] = rnd() end
  -- 'imagen' que cambia sola
  MOCK.map(0x70000, 0x400)
  function MOCK.churn() for a = 0x70000, 0x703FF do MOCK.mem[a] = rnd() end end
  MOCK.churn()
  -- ficha de la pantalla: min mostrado, max mostrado, potencial real
  MOCK.map(0x50000, 0x40)
  function MOCK.show(lo, hi, real)
    MOCK.set(0x50000, vtByte, lo); MOCK.set(0x50001, vtByte, hi); MOCK.set(0x50008, vtByte, real)
  end
""")
LP.execute(TABLE_LUA)
for lo, hi, real in [(78, 86, 83), (70, 80, 75), (60, 72, 66), (81, 89, 85), (65, 77, 70)]:
    LP.execute(f"MOCK.show({lo}, {hi}, {real})")
    n, err = call2(LP, f'FC27.potStep("{lo}", "{hi}", "Byte")')
    LP.execute("MOCK.churn()")
    call2(LP, "FC27.potSame()")
    LP.execute("MOCK.churn()")
    call2(LP, "FC27.potSame()")
lst, err = call2(LP, "FC27.potClassify()")
check(lst is not None, f"clasifica resultados ({err})")
first = LP.eval("FC27.pot.list[1]")
check(first.addr == 0x50008 and first.kind == "real", "el primero es el potencial real")
kinds = {LP.eval(f"FC27.pot.list[{i}].addr"): LP.eval(f"FC27.pot.list[{i}].kind")
         for i in range(1, LP.eval("#FC27.pot.list") + 1)}
check(kinds.get(0x50000) == "min" and kinds.get(0x50001) == "max", "detecta solos el minimo y el maximo mostrados")
check(not any(0x70000 <= a < 0x70400 for a in kinds), "la imagen que cambia sola queda fuera")
reals = [a for a, k in kinds.items() if k == "real"]
check(len(reals) <= 3, f"pocos falsos 'real' ({len(reals)})")
LP.execute('FC27.potWatch(1, "RealPotential")')
LP.execute("MOCK.show(77, 88, 84)")
check(LP.eval('readBytes(FC27.cfg.direct.RealPotential, 1, true)[1]') == 84, "vigila el potencial real del jugador abierto")
LP.execute("FC27.potentialMenu()")
for b in ["ANADIR JUGADOR", "MISMA FICHA", "VER RESULTADOS", "VIGILAR EL SELECCIONADO", "EMPEZAR DE NUEVO"]:
    LP.execute(f'MOCK.click("{b}")')
LP.execute("MOCK.tick()")
check(not lua_errors(LP), "botones de la ventana de potencial sin error Lua")
LP.execute('FC27.potWatch(1, "RealPotential")')
ok, err = call2(LP, 'FC27.potWrite("RealPotential", "95")')
check(ok is True and LP.eval("readBytes(0x50008,1,true)[1]") == 95, "ESCRIBIR cambia el valor vigilado")
on, err = call2(LP, 'FC27.potFreeze("RealPotential", "97")')
LP.execute("MOCK.show(70, 80, 75)")       # el juego reescribe la copia al abrir otra ficha
LP.execute("MOCK.tick()")
check(on is True and LP.eval("readBytes(0x50008,1,true)[1]") == 97, "FIJAR lo mantiene aunque el juego lo reescriba")
on, err = call2(LP, 'FC27.potFreeze("RealPotential", "97")')
check(on is False and LP.eval("FC27.freezeTimer") is None, "SOLTAR lo libera")
ok, err = call2(LP, 'FC27.potWrite("RealPotential", "300")')
check(ok is False, "rechaza 300 en un Byte")
LP.execute('FC27.playerMenu({RealPotential = "83"})')
check(LP.eval("FC27.playerForm ~= nil"), "BUSCAR SU FICHA ORIGINAL abre la ficha con el potencial ya puesto")
LP.execute("FC27.potentialMenu()")
for b in ["ESCRIBIR", "FIJAR / SOLTAR", "BUSCAR SU FICHA ORIGINAL"]:
    LP.execute(f'MOCK.click("{b}")')
LP.execute("MOCK.tick()")
check(not lua_errors(LP), "botones de modificar sin error Lua")

print("12b. Modo automatico: abrir el juego de nuevo detecta al jugador solo")
L7 = new_runtime()
L7.execute(f'MOCK.tmp = "{tmp5}"')
# la plantilla quedo con los ultimos valores vistos (52000, 25, 89, 82)
L7.execute(FP_SETUP.replace("MOCK.procs[4242]", "MOCK.procs[7777]")
                   .replace("0x20800, 45000, 24, 88, 81", "0x22400, 52000, 25, 89, 82")
                   .replace("0x21800, 45000, 30", "0x21800, 52000, 0"))
L7.execute("FC27 = nil")
L7.execute(TABLE_LUA)
L7.execute("MOCK.tick()")
check(L7.eval("FC27.playerFound") is True, "detecta al jugador sin escribir nada")
check(L7.eval("FC27.cfg.direct.Pace") == 0x22414, "Pace en la ficha nueva")
check(not lua_errors(L7), "sin errores Lua")

print("12c. Formatos de numero del juego")
for txt, typ, want in [("45.000", "4 Bytes", 45000), ("45,000", "4 Bytes", 45000), ("12,5M", "4 Bytes", 12500000),
                       ("850K", "4 Bytes", 850000), ("1.250.000", "4 Bytes", 1250000), ("88", "Byte", 88),
                       ("1,5", "Float", 1.5)]:
    r = L7.eval(f'FC27.parseValue("{txt}", "{typ}")')
    check(r == want, f"'{txt}' como {typ} = {want} (dio {r})")

print("13. Ventana Buscar mi jugador")
L5.execute("FC27.playerMenu()")
for b in ["BUSCAR MI JUGADOR", "USAR SELECCIONADO", "AUTO-DETECTAR"]:  # sin datos: avisos, no errores
    L5.execute(f'MOCK.click("{b}")')
check(not lua_errors(L5), "los botones de la ventana responden sin error Lua")
L5.execute("FC27.menu()")
L5.execute('MOCK.click("BUSCAR MI JUGADOR AUTOMATICAMENTE (huella / plantilla)")')
check(L5.eval("FC27.playerForm ~= nil"), "el panel principal abre la ventana")

print("14b. Modo facil: ENCONTRAR TODO detecta al jugador con la plantilla")
import tempfile as _tf
_t = _tf.mkdtemp() + "/"
# sesion A: crea la plantilla con un jugador
LFA = new_runtime()
LFA.execute(f'MOCK.tmp = "{_t}"')
LFA.execute("""
  MOCK.procs[4242] = "FC27.exe"
  MOCK.map(0x20000, 0x3000)
  local function player(b,w,a,p,s)
    MOCK.set(b, vtDword, w); MOCK.set(b+0x10, vtByte, a)
    MOCK.set(b+0x14, vtByte, p); MOCK.set(b+0x15, vtByte, s)
  end
  player(0x20800, 45000, 24, 88, 81)
""")
LFA.execute(TABLE_LUA)
call2(LFA, 'FC27.findPlayer("Wage=45000\\nAge=24\\nPace=88\\nShooting=81")')
LFA.execute("FC27.usePlayerCandidate(1)")
check(LFA.eval("FC27.loadProfile() ~= nil"), "sesion A guarda la plantilla")

# sesion B: otro dia, el jugador se movio de sitio pero mismo salario
LF = new_runtime()
LF.execute(f'MOCK.tmp = "{_t}"')
LF.execute("""
  MOCK.procs[8888] = "FC27.exe"
  MOCK.map(0x20000, 0x6000)
  local function player(b,w,a,p,s)
    MOCK.set(b, vtDword, w); MOCK.set(b+0x10, vtByte, a)
    MOCK.set(b+0x14, vtByte, p); MOCK.set(b+0x15, vtByte, s)
  end
  player(0x24000, 45000, 24, 88, 81)
""")
LF.execute("FC27 = nil")
LF.execute(TABLE_LUA)
LF.execute("FC27.simpleMenu()")
check(LF.eval("FC27.simpleForm ~= nil"), "ventana facil creada")
LF.execute('MOCK.click("ENCONTRAR TODO")')
LF.execute("MOCK.tick()")
check(LF.eval("FC27.cfg.direct.Pace") == 0x24014, "ENCONTRAR TODO asigna la ficha con un clic")
check(not lua_errors(LF), "modo facil sin error Lua")
for b in ["VER MI JUGADOR", "MODO AVANZADO"]:
    LF.execute(f'MOCK.click("{b}")')
check(not lua_errors(LF), "botones del modo facil sin error Lua")

print("15. Comprobar si los atributos forman una ficha")
# caso fiable: atributos pegados en un bloque
LB = new_runtime()
LB.execute("""
  MOCK.procs[4242] = "FC27.exe"
  MOCK.map(0x80000, 0x4000)
  local seed = 999
  local function rnd() seed = (seed*1103515245+12345)%2147483648; return seed%100 end
  for a = 0x80000, 0x83FFF do MOCK.mem[a] = rnd() end
  -- ficha compacta: valores distintos y juntos
  MOCK.set(0x82000, vtByte, 88)  -- Pace
  MOCK.set(0x82002, vtByte, 81)  -- Shooting
  MOCK.set(0x82004, vtByte, 77)  -- Passing
  MOCK.set(0x82006, vtByte, 85)  -- Dribbling
""")
LB.execute(TABLE_LUA)
txt, err = call2(LB, 'FC27.checkPlayerBlock({Pace="88", Shooting="81", Passing="77", Dribbling="85"})')
check(LB.eval("FC27.blockResult.reliable") is True, "detecta ficha compacta como fiable")
check(LB.eval("FC27.blockResult.base") == 0x82000, "base del bloque correcta")
ok, n = call2(LB, "FC27.useBlock()")
check(ok is True and LB.eval("FC27.cfg.direct.Shooting") == 0x82002, "asigna los atributos por su offset interno")

# caso NO fiable: todos a 99 dispersos (el caso real del usuario)
LC = new_runtime()
LC.execute("""
  MOCK.procs[4242] = "FC27.exe"
  MOCK.map(0x90000, 0x4000)
  for i = 0, 200 do MOCK.set(0x90000 + i*200, vtByte, 99) end  -- muchos 99 muy separados
""")
LC.execute(TABLE_LUA)
call2(LC, 'FC27.checkPlayerBlock({Pace="99", Shooting="99", Passing="99", Dribbling="99", Defending="99"})')
check(LC.eval("FC27.blockResult.reliable") is False, "avisa de que atributos dispersos NO son fiables")
ok, err = call2(LC, "FC27.useBlock()")
check(ok is False, "no deja asignar un bloque no fiable")
LB.execute("FC27.blockMenu()")
LB.execute('MOCK.click("COMPROBAR FICHA")')
LB.execute('MOCK.click("USAR ESTE BLOQUE (si salio fiable)")')
check(not lua_errors(LB), "botones de comprobar ficha sin error Lua")

print()
if failures:
    print(f"{len(failures)} pruebas fallidas")
    sys.exit(1)
print("Todas las pruebas pasan")
