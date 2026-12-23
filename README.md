# FC27 Cheat Engine (offline)

Tabla de Cheat Engine para el Modo Carrera de FC27 jugado sin conexion y para
uso personal. No incluye nada para Ultimate Team ni para modos online: esos
datos (monedas, Puntos FC) estan en los servidores de EA.

## Descargar

- ZIP: <https://github.com/dfleonm-jpg/fc-27-cheat-engine/archive/refs/heads/fc27-v5.zip>
- Dentro esta `FC27.CT`. Abrelo con Cheat Engine y responde **Si** cuando
  pregunte si quieres ejecutar el script Lua de la tabla.

## Uso rapido

1. Abre el juego y entra en tu partida de carrera.
2. Marca **ABRIR PANEL** en la tabla. El panel se conecta solo al juego.
3. **Buscar**: escribe el valor que ves en pantalla (por ejemplo `85` para el
   OVR), elige el tipo y pulsa **BUSCAR**.
4. **Refinar**: cambia ese valor dentro del juego y pulsa **EXACTO** con el valor
   nuevo. Tambien puedes usar **AUMENTO**, **DISMINUYO**, **CAMBIO** o
   **SIN CAMBIO**. Repite hasta que queden pocos resultados.
5. **Usar**: selecciona el resultado en la lista, elige el campo y pulsa
   **ASIGNAR**. A partir de ahi el campo se edita con doble clic en la tabla,
   o desde el panel con **ESCRIBIR EN EL CAMPO**.

### Modo automatico

Al abrir la tabla:

- Se abre el panel y aparece un menu **FC27** en la barra de arriba de
  Cheat Engine con todas las acciones.
- La tabla espera a que abras el juego y se conecta sola. Si cierras y abres
  el juego, se vuelve a conectar.
- Si ya tienes plantilla de tu jugador, lo detecta solo, sin escribir nada.

Las casillas de la tabla ejecutan su accion al hacer clic y no se quedan
marcadas. La del espejo cambia su texto a `[ACTIVO]` mientras funciona.

### Buscar mi jugador

Casilla **BUSCAR MI JUGADOR (primera vez)** o menu **FC27 > Buscar mi jugador**.

**La primera vez:** rellena los datos que veas de tu jugador en la ficha
(salario o valor de mercado, edad y al menos 3 atributos) y pulsa
**BUSCAR MI JUGADOR**. Los numeros se pueden escribir como salen en el juego:
`45.000`, `12,5M`, `850K`. Si solo hay un sitio en memoria donde estan todos
juntos, se asigna solo. Si hay varios, elige uno y pulsa **USAR SELECCIONADO**.

Si escribes el **nombre** del jugador (opcional), los candidatos que tengan ese
nombre cerca suman un punto. Sirve para desempatar cuando hay copias de la
misma ficha.

**Confirmar con un cambio (lo mas preciso):**

1. Despues de BUSCAR MI JUGADOR, pulsa **FOTO ANTES**.
2. En el juego, mejora un atributo (por ejemplo Velocidad de sprint de 75 a 76).
3. Elige ese atributo, escribe `75` en *antes* y `76` en *despues* y pulsa
   **FOTO DESPUES**.
4. Si solo un byte cambio asi, es el dato real: se asigna y se confirma la
   ficha entera. Si cambiaron varios, haz otra foto con otro cambio.

Se guarda una plantilla (`%TEMP%\fc27_player_profile.txt`) con la posicion de
cada dato y sus ultimos valores.

**Las siguientes veces:** no hace falta hacer nada; al abrir el juego la tabla
busca la ficha con la plantilla. Si no la encuentra (por ejemplo porque te
han subido el salario), pulsa **AUTO-DETECTAR** o vuelve a rellenar los datos.

La plantilla vale mientras no cambie la version del juego.

### Buscar el potencial o el global real

Casilla **BUSCAR POTENCIAL / GLOBAL REAL** o menu **FC27 > Buscar potencial / global real**.

El juego muestra un rango (por ejemplo 78-86) y el valor real esta dentro.
La herramienta busca "valor entre minimo y maximo" con varios jugadores y
distingue sola los sitios que solo guardan el minimo o el maximo mostrados.

1. Abre la ficha de un jugador ojeado con rango. Escribe minimo y maximo y
   pulsa **ANADIR JUGADOR**.
2. Sin salir de la ficha, pulsa **MISMA FICHA** un par de veces.
3. Abre otro jugador con otro rango y repite. Con 4-6 jugadores suele bastar.
4. Pulsa **VER RESULTADOS**. Los marcados **POSIBLE REAL** salen primero.
5. Selecciona uno y pulsa **VIGILAR EL SELECCIONADO**. Al abrir fichas, el
   numero grande muestra el valor real del jugador que estas viendo.

Para cambiarlo: escribe el valor en **Nuevo valor** y pulsa **ESCRIBIR**, o
**FIJAR / SOLTAR** para mantenerlo. Ese sitio suele ser la copia de la
pantalla: si al cerrar y abrir la ficha vuelve al valor de antes, pulsa
**BUSCAR SU FICHA ORIGINAL** con ese jugador abierto. Se abre BUSCAR MI
JUGADOR con el potencial ya puesto; anade nombre, edad y global y busca su
ficha. Lo que escribas en la ficha original es lo que el juego guarda.

Si no queda ningun resultado, prueba con **4 Bytes**. Si solo quedan
"es el minimo" y "es el maximo", el juego no guarda el valor real en esa
pantalla.

### Comprobar si tus atributos se pueden editar

Casilla **COMPROBAR SI LOS ATRIBUTOS FORMAN FICHA** o menu **FC27 > Comprobar
ficha del jugador**.

Algunos builds de FC27 guardan los atributos como bytes sueltos en una ficha
compacta (editables) y otros los guardan comprimidos (no editables con este
metodo). Esta comprobacion lo dice:

1. En el juego, pon los atributos de tu jugador a valores DISTINTOS
   (si todos valen 99, cualquier 99 de la memoria coincide y no sirve).
2. Abre la ventana, escribe el valor real de 4-6 atributos y pulsa
   **COMPROBAR FICHA**.
3. Si salen juntos en pocos bytes, dice que SI forman ficha y da sus offsets
   internos; pulsa **USAR ESTE BLOQUE** para asignarlos.
4. Si salen dispersos, avisa de que ese build no guarda los atributos como
   bytes sueltos: no son editables por direccion y Live Editor es la opcion.

### Que tipo de dato elegir

| Dato | Tipo habitual |
| --- | --- |
| OVR, potencial, atributos, edad, moral | Byte |
| Presupuesto, fondos, salario, valor de mercado | 4 Bytes (si no aparece, 8 Bytes) |
| Velocidad del juego | Float |

Si un valor no aparece, prueba otro tipo. Para valores que no se ven en
pantalla (por ejemplo el potencial real), usa **BUSCAR DESCONOCIDO** y despues
**AUMENTO** / **DISMINUYO** / **SIN CAMBIO** segun lo que ocurra en el juego.

### Otras funciones

- **APLICAR VALORES POR DEFECTO** escribe en todos los campos asignados el
  valor por defecto (99 en atributos, 999999999 en dinero, etc.). Puedes
  cambiar el de cada campo con **GUARDAR COMO VALOR POR DEFECTO**.
- **ANADIR A TABLA** crea una entrada nueva con el resultado seleccionado,
  para valores que no estan en la lista de campos.
- **ACTIVAR: copiar potencial/OVR reales...** copia cada 250 ms el potencial y
  el OVR reales a los que muestra la interfaz y fija el interes en 1. Necesita
  esos campos asignados.
- **DIAGNOSTICO** muestra version, proceso, campos asignados y sus valores.
  Si algo falla, copia ese mensaje.

### Cosas a saber

- Las direcciones cambian cada vez que abres el juego. Se guardan en
  `%TEMP%\fc27_session.txt` y se recuperan solas si reabres Cheat Engine o la
  tabla con el mismo juego abierto. Si reinicias el juego, hay que buscarlas
  otra vez.
- Si el ejecutable no se llama `FC27.exe`, escribe el nombre correcto en el
  campo **Proceso** del panel y pulsa **CONECTAR**.
- Guarda tu partida antes de escribir valores. Una direccion equivocada puede
  cerrar el juego o corromper el guardado.

## Desarrollo

- `src/fields.json`: lista de campos (clave, descripcion, tipo, valor por defecto).
- `src/fc27.lua`: script Lua de la tabla.
- `tools/build_ct.py`: genera `FC27.CT` a partir de los dos anteriores.
- `tests/`: simulador de la API Lua de Cheat Engine y pruebas.

```bash
pip install lupa
tests/check.sh        # regenera FC27.CT y ejecuta las pruebas
```

No edites `FC27.CT` a mano: cambia `src/` y vuelve a generarlo.
