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
        if addr is not None and vt is not None:
            L.execute(f'MOCK.memrecs[#MOCK.memrecs+1] = {{Address="{addr.text}", Type={VT[vt.text]}}}')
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
L0 = lupa.LuaRuntime(unpack_returned_tuples=True)
L0.execute(MOCK_LUA)
L0.execute('MOCK.procs[4242] = "FC27.exe"; MOCK.map(0x10000, 0x10)')
L0.execute(TABLE_LUA)
L0.execute("MOCK.tick()")
check(L0.eval("FC27.panel ~= nil"), "el panel se abre solo al cargar la tabla")
check(L0.eval("MOCK.form.Caption").endswith(L0.eval("FC27.VERSION")), "el titulo del panel muestra la version")
top = [e.find("Description").text for e in ct.find("CheatEntries")]
check(any("ABRIR PANEL" in d for d in top), "ABRIR PANEL esta en el primer nivel de la tabla")
check(all(e.find("CheatEntries") is None for e in ct.iter("CheatEntry")), "no hay grupos plegables")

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
ok, err = L.eval('FC27.writeField("Ovr", "999")')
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

print()
if failures:
    print(f"{len(failures)} pruebas fallidas")
    sys.exit(1)
print("Todas las pruebas pasan")
