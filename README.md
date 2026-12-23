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
