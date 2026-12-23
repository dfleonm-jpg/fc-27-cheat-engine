# FC27 Cheat Table (offline)

Tabla de Cheat Engine para el Modo Carrera de FC27 jugado sin conexion, para
uso personal.

## Usar (facil)

1. Descarga: <https://github.com/dfleonm-jpg/fc-27-cheat-engine/archive/refs/heads/fc27-v5.zip>
2. Abre `FC27.CT` en Cheat Engine y responde **Si** al script.
3. Abre el juego y entra en tu partida.
4. Se abre la ventana **FC27 - Facil**. Pulsa **ENCONTRAR TODO**.
   - La primera vez te pide los datos de tu jugador una vez (salario y unos
     atributos, tal como salen en el juego: admite `45.000`, `12,5M`, `850K`).
   - Las siguientes veces lo encuentra solo.
5. Edita los valores en la tabla con doble clic.

Botones de la ventana facil:

- **ENCONTRAR TODO**: conecta y localiza a tu jugador.
- **VER MI JUGADOR**: la pantalla para dar/ajustar sus datos.
- **DINERO / CLUB**: busca los fondos del club por su valor.
- **MODO AVANZADO**: abre el panel completo (escaner, offsets, potencial).

## Si no encuentra algo

- Si al pulsar ENCONTRAR TODO dice que no encuentra el juego, abre el juego
  primero. Si el ejecutable no se llama `FC27.exe`, usa MODO AVANZADO y
  escribe el nombre correcto en **Proceso**.
- Si tus atributos valen todos 99, ponlos a valores distintos en el juego
  antes de buscar: con valores repetidos no se pueden localizar.
- El potencial real y el global real tienen su propia pantalla en
  MODO AVANZADO (**Buscar potencial / global real**).

## Avanzado

El panel completo tiene el escaner manual (buscar / refinar / asignar),
offsets reales, buscar al jugador por huella, foto antes/despues y el espejo
de potencial. Esta todo en MODO AVANZADO y en el menu **FC27** de la barra de
Cheat Engine.

## Desarrollo

- `src/fields.json`: lista de campos.
- `src/fc27.lua`: script de la tabla.
- `tools/build_ct.py`: genera `FC27.CT`.
- `tests/`: simulador de la API de Cheat Engine y pruebas (`tests/check.sh`).

```bash
pip install lupa
tests/check.sh
```

No edites `FC27.CT` a mano: cambia `src/` y regenera.
