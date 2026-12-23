"""Genera FC27.CT a partir de src/fields.json y src/fc27.lua.

Uso:  python3 tools/build_ct.py
"""
import json
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
spec = json.loads((SRC / "fields.json").read_text(encoding="utf-8"))
lua_main = (SRC / "fc27.lua").read_text(encoding="utf-8")
version = next(line.split('"')[1] for line in lua_main.splitlines()
               if line.startswith("FC27.VERSION"))

GUARD = ('if not FC27 or not FC27.defer then\n'
         '  showMessage("FC27: el script Lua de la tabla no esta cargado.\\n'
         'Cierra y abre la tabla y responde SI cuando pregunte si quieres ejecutarlo.")\n'
         '  return\n'
         'end')


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def lua_val(v):
    if v is None:
        return "nil"
    if isinstance(v, float):
        return repr(v)
    return str(v)


def indent(text, n):
    pad = " " * n
    return "\n".join(pad + line if line else line for line in text.splitlines())


def entry_header(i, d, children, color="FF0000"):
    """Fila separadora seguida de sus entradas, todas al primer nivel.
    Sin grupos plegables: si CE los muestra plegados no se ve nada."""
    return "\n".join([entry_note(i, d, color)] + children)


def entry_note(i, d, color="808080"):
    return f'''<CheatEntry>
  <ID>{i}</ID>
  <Description>"{escape(d)}"</Description>
  <Color>{color}</Color>
  <GroupHeader>1</GroupHeader>
</CheatEntry>'''


def entry_action(i, d, enable, disable="", color="FF0080", one_shot=True):
    """Accion Lua. Se ejecuta con FC27.defer, fuera del ensamblado del script.
    Si one_shot, la casilla se desmarca sola al terminar."""
    mr = "memrec" if one_shot else "nil"
    body = f"{GUARD}\nlocal mr = memrec\nFC27.defer(function()\n{indent(enable, 2)}\nend, {mr})"
    dis = f"if FC27 then\n{indent(disable, 2)}\nend" if disable else ""
    script = (f"[ENABLE]\n{{$lua}}\nif syntaxcheck then return end\n{body}\n{{$asm}}\n"
              f"[DISABLE]\n{{$lua}}\nif syntaxcheck then return end\n{dis}\n{{$asm}}\n")
    return f'''<CheatEntry>
  <ID>{i}</ID>
  <Description>"{escape(d)}"</Description>
  <Options moHideChildren="1"/>
  <Color>{color}</Color>
  <VariableType>Auto Assembler Script</VariableType>
  <AssemblerScript>{escape(script)}</AssemblerScript>
</CheatEntry>'''


def entry_value(i, key, label, typ):
    return f'''<CheatEntry>
  <ID>{i}</ID>
  <Description>"{escape(label)}"</Description>
  <VariableType>{typ}</VariableType>
  <Address>FC27_{key}</Address>
</CheatEntry>'''


# ---------- Tabla Lua de campos ----------
lua_fields = ["FC27 = FC27 or {}", "FC27.FIELDS = {"]
for g in spec["groups"]:
    for i, key, label, typ, default in g["fields"]:
        lua_fields.append(f"  {{key={lua_str(key)}, label={lua_str(label)}, "
                          f"type={lua_str(typ)}, default={lua_val(default)}}},")
lua_fields.append("}")
lua = "\n".join(lua_fields) + "\n\n" + lua_main

# ---------- Entradas ----------
entries = []
entries.append(entry_header(1, "========== CONTROL (empieza aqui) ==========", [
    entry_action(100, "BUSCAR POTENCIAL / GLOBAL REAL (jugadores ojeados)", "FC27.potentialMenu()",
                 color="00C000"),
    entry_action(104, "COMPROBAR SI LOS ATRIBUTOS FORMAN FICHA (fiabilidad)", "FC27.blockMenu()",
                 color="00FFFF"),
    entry_action(98, "BUSCAR MI JUGADOR (primera vez)", "FC27.playerMenu()", color="00C000"),
    entry_action(99, "AUTO-DETECTAR MI JUGADOR (con plantilla)",
                 'local c, how = FC27.autoDetectPlayer(nil)\n'
                 'if not c then showMessage("FC27: " .. how) elseif how == "auto" then '
                 'showMessage("FC27: " .. FC27.status) else FC27.playerMenu() end', color="00C000"),
    entry_action(2, "ABRIR PANEL (buscar / refinar / asignar)", "FC27.menu()"),
    entry_action(6, "CONECTAR CON EL JUEGO", "FC27.connect(false)"),
    entry_action(3, "REGISTRAR SIMBOLOS DE NUEVO",
                 'FC27.register()\nshowMessage("FC27: " .. FC27.status)'),
    entry_action(4, "APLICAR VALORES POR DEFECTO (solo campos asignados)", "FC27.apply()"),
    entry_action(97, "DIAGNOSTICO (marca esto y copiame el mensaje)", "FC27.diagnose()",
                 color="00FFFF"),
    entry_action(7, "BUSCAR FONDOS DEL CLUB (pregunta el valor actual)",
                 'local v = inputQuery("FC27", "Valor actual de los fondos del club", "")\n'
                 'if v ~= nil and v ~= "" then FC27.scanMoney(v) end'),
    entry_action(8, "VER RESULTADOS DEL ULTIMO ESCANEO", "FC27.scanPreview()"),
    entry_action(9, "ASIGNAR RESULTADO 1 A FONDOS DEL CLUB", 'FC27.scanAssign(0, "ClubFunds")'),
    entry_note(5, "NOTA: ?? = ese campo aun no tiene direccion. Tambien hay un menu FC27 arriba en Cheat Engine."),
]))

for g in spec["groups"]:
    children = [entry_value(i, key, label, typ) for i, key, label, typ, _ in g["fields"]]
    if g["id"] == 90:
        children.append(entry_action(
            96, "ESPEJO potencial/OVR real + interes (clic = activar / desactivar)",
            "if FC27.mirrorTimer then FC27.stopMirror() else FC27.startMirror() end",
            "", one_shot=True))
    entries.append(entry_header(g["id"], f"========== {g['title']} ==========", children))

ct = f'''<?xml version="1.0" encoding="utf-8"?>
<CheatTable CheatEngineTableVersion="45">
  <CheatEntries>
{indent(chr(10).join(entries), 4)}
  </CheatEntries>
  <UserdefinedSymbols/>
  <Comments>FC27 OFFLINE TOOLKIT v{version}</Comments>
  <LuaScript>{escape(lua)}</LuaScript>
</CheatTable>
'''
(ROOT / "FC27.CT").write_text(ct, encoding="utf-8", newline="\r\n")
print(f"FC27.CT v{version} generado")
