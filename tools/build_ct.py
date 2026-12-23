"""Genera FC27.CT a partir de src/fc27.lua. Uso: python3 tools/build_ct.py"""
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
lua = (ROOT / "src" / "fc27.lua").read_text(encoding="utf-8")
E = []


def header(i, d, color="FF0000"):
    E.append(f'''    <CheatEntry>
      <ID>{i}</ID>
      <Description>"{escape(d)}"</Description>
      <Color>{color}</Color>
      <GroupHeader>1</GroupHeader>
    </CheatEntry>''')


def action(i, d, enable, disable="", color="FF0080"):
    # La accion se ejecuta via FC27.defer, fuera del ensamblado del script.
    body = f"FC27.defer(function()\n{enable}\nend)"
    E.append(f'''    <CheatEntry>
      <ID>{i}</ID>
      <Description>"{escape(d)}"</Description>
      <Options moHideChildren="1"/>
      <Color>{color}</Color>
      <VariableType>Auto Assembler Script</VariableType>
      <AssemblerScript>[ENABLE]
{{$lua}}
if syntaxcheck then return end
{escape(body)}
{{$asm}}
[DISABLE]
{{$lua}}
if syntaxcheck then return end
{escape(disable)}
{{$asm}}
</AssemblerScript>
    </CheatEntry>''')


def val(i, d, t, sym, color=None):
    col = f"\n      <Color>{color}</Color>" if color else ""
    E.append(f'''    <CheatEntry>
      <ID>{i}</ID>
      <Description>"{escape(d)}"</Description>{col}
      <VariableType>{t}</VariableType>
      <Address>FC27_{sym}</Address>
    </CheatEntry>''')


header(1, "========== CONFIGURACION (leeme primero) ==========")
action(2, "ABRIR PANEL (buscar / refinar / asignar)", "FC27.menu()")
action(6, "CONECTAR CON EL JUEGO", "FC27.connect(false)")
action(3, "REGISTRAR SIMBOLOS CON LAS DIRECCIONES ACTUALES",
       'FC27.register()\nshowMessage("FC27: " .. FC27.status)')
action(4, "APLICAR VALORES POR DEFECTO (solo campos asignados)", "FC27.apply()")
action(7, "BUSCAR DINERO DEL CLUB (pregunta el valor actual)",
       'local v = inputQuery("FC27", "Valor actual del dinero del club", "0")\n'
       'if v ~= nil then FC27.scanMoney(v) end')
action(8, "VER RESULTADOS DEL ULTIMO ESCANEO", "FC27.scanPreview()")
action(9, "ASIGNAR RESULTADO 1 AL DINERO DEL CLUB", 'FC27.scanAssign(0, "ClubFunds")')
action(97, "DIAGNOSTICO (marca esto y copiame el mensaje)", "FC27.diagnose()", color="FFFF00")
header(5, "NOTA: si un valor muestra ?? es que ese campo aun no tiene direccion asignada", "808080")

header(10, "========== DINERO Y PUNTOS ==========")
for i, d, t, s in [
    (11, "Monedas / creditos (8 Bytes; cambia a 4 Bytes si no funciona)", "8 Bytes", "Money"),
    (12, "Puntos FC (son de servidor; offline no suelen existir)", "4 Bytes", "FCPoints"),
    (13, "Puntos de carrera", "4 Bytes", "CareerPoints"),
    (14, "Fondos del club", "8 Bytes", "ClubFunds"),
    (15, "Presupuesto de fichajes (entrenador)", "8 Bytes", "ManagerBudget"),
    (16, "Masa salarial (entrenador)", "8 Bytes", "ManagerWage"),
    (17, "Reputacion del club", "4 Bytes", "ManagerRep"),
]:
    val(i, d, t, s)

header(20, "========== EDITOR DE JUGADOR (Carrera jugador) ==========")
player = [
    (21, "Edad", "Byte", "Age"), (22, "Valoracion global (OVR)", "Byte", "Ovr"),
    (23, "Valor de mercado", "4 Bytes", "Value"), (24, "Salario", "4 Bytes", "Wage"),
    (25, "Energia", "Byte", "Energy"), (26, "Puntos de habilidad", "4 Bytes", "SkillPoints"),
    (27, "Puntos de atributo", "4 Bytes", "AttrPoints"),
]
attrs = [
    ("Ritmo / Pace", "Pace"), ("Tiro / Shooting", "Shooting"), ("Pase / Passing", "Passing"),
    ("Regate / Dribbling", "Dribbling"), ("Defensa / Defending", "Defending"),
    ("Fisico / Physical", "Physical"), ("Fuerza", "Strength"),
    ("Velocidad de sprint", "SprintSpeed"), ("Agilidad", "Agility"),
    ("Reacciones", "Reactions"), ("Control del balon", "BallControl"),
    ("Pase corto", "ShortPass"), ("Pase largo", "LongPass"),
    ("Remate / Finishing", "Finishing"), ("Potencia de tiro", "ShotPower"),
    ("Tiros lejanos", "LongShots"), ("Cabezazo", "Heading"),
    ("Intercepcion", "Interception"), ("Entradas / Tackling", "Tackling"),
    ("Posicionamiento", "Positioning"), ("Resistencia", "Stamina"), ("Salto", "Jumping"),
    ("Equilibrio", "Balance"), ("Compostura", "Composure"),
]
for n, (d, s) in enumerate(attrs):
    player.append((28 + n, d, "Byte", s))
for i, d, t, s in player:
    val(i, d, t, s)
val(52, "Emblemas / rasgos (mascara 4 Bytes)", "4 Bytes", "Badges", "FF00FF")
for n in range(1, 9):
    val(52 + n, f"Emblema / rasgo {n}", "Byte", f"Badge{n}")

header(70, "========== CARRERA ENTRENADOR ==========")
for i, d, t, s in [
    (71, "Moral del equipo", "Byte", "Morale"),
    (72, "Confianza de la directiva", "Byte", "Confidence"),
    (73, "Relacion con jugadores", "Byte", "Relation"),
    (74, "Puntos de entrenamiento", "4 Bytes", "TrainingPts"),
    (75, "Objetivos cumplidos (flag 0/1)", "Byte", "Objectives"),
]:
    val(i, d, t, s)

header(80, "========== EXTRAS OFFLINE ==========")
val(81, "Velocidad del juego (Float; 1.0 normal)", "Float", "GameSpeed")

header(90, "========== POTENCIAL/OVR REAL E INTERES ==========")
val(91, "Potencial real (Byte)", "Byte", "RealPotential", "FF00FF")
val(92, "OVR real (Byte)", "Byte", "RealOvr", "FF00FF")
val(93, "Potencial que muestra la UI (Byte)", "Byte", "DisplayPotential")
val(94, "OVR que muestra la UI (Byte)", "Byte", "DisplayOvr")
val(95, "Interes en el club (4 Bytes; 1 = siempre si)", "4 Bytes", "Interest")
action(96, "ACTIVAR: copiar potencial/OVR reales a la UI e interes siempre si",
       "FC27.startMirror()", "FC27.stopMirror()")

nl = "\n"
ct = f'''<?xml version="1.0" encoding="utf-8"?>
<CheatTable CheatEngineTableVersion="45">
  <CheatEntries>
{nl.join(E)}
  </CheatEntries>
  <UserdefinedSymbols/>
  <Comments>FC27 OFFLINE TOOLKIT v5.1</Comments>
  <LuaScript>{escape(lua)}</LuaScript>
</CheatTable>
'''
(ROOT / "FC27.CT").write_text(ct, encoding="utf-8", newline="\r\n")
print("FC27.CT generado")
