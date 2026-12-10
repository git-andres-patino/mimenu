<p align="center"><img src="docs/icon.png" width="128" alt="Logo de MiMenu"></p>

# MiMenu

App personal para la barra de menú de macOS. Reúne en un solo panel lo que hace OneMenu Pro: monitor del sistema, gestor de ventanas, Alt-Tab, historial del portapapeles con editor de imágenes y varias herramientas de mantenimiento.

Requiere macOS 15 o más nuevo y una Mac con chip de Apple (M1 o posterior).

## Funciones

| Función | Qué hace |
|---|---|
| Monitoreo | Anillos de CPU, memoria y disco, actualizados cada 2 segundos |
| Gestor de ventanas | Mueve la ventana activa a una mitad, la maximiza o la centra con atajos |
| Alt-Tab | Cambia entre ventanas con miniaturas, como en Windows |
| Historial del portapapeles | Guarda todo lo que copias, texto e imágenes, sin límite. No guarda contraseñas de gestores de contraseñas |
| Texto a archivo | Sobre un texto del historial, los botones **txt** y **md** lo guardan completo en `/tmp/mimenu/` y copian la ruta del archivo. Sirve para pasarle textos muy largos a Claude ("lee este archivo"). macOS vacía `/tmp` al reiniciar |
| Editor de imágenes | Sobre una imagen del historial: lápiz, resaltador, rectángulos, flechas y texto, en 6 colores y 3 grosores |
| Limpiar teclado | Bloquea el teclado para limpiarlo; se desbloquea con un clic |
| No dormir | Evita que la pantalla se apague |
| Brillo del monitor externo | Oscurece por software los monitores externos |
| Liberar memoria | Corre `purge`. Pide tu contraseña en la ventana de macOS |
| Limpiar disco | Borra cachés, logs y DerivedData, pidiendo confirmación antes |

## Atajos

| Atajo | Acción |
|---|---|
| ⌃⌥ ← / → | Mitad izquierda / derecha |
| ⌃⌥ ↑ | Maximizar |
| ⌃⌥ ↓ | Centrar |
| ⌥ Tab / ⌥⇧ Tab | Siguiente / anterior ventana |
| ⌘⇧ V | Historial del portapapeles |
| ⌘Z, ⌘S, Esc | En el editor: deshacer, guardar, cancelar |

## Compilar e instalar

Necesitas las herramientas de línea de comandos de Xcode (`xcode-select --install`). No hace falta Xcode completo.

```bash
./build.sh
```

```bash
mv MiMenu.app /Applications/ && open /Applications/MiMenu.app
```

La primera vez:

1. Si macOS dice que no puede verificar la app, ve a Ajustes del Sistema → Privacidad y seguridad y toca "Abrir de todos modos".
2. Dale permiso de **Accesibilidad** a MiMenu en Ajustes del Sistema → Privacidad y seguridad → Accesibilidad. Sin ese permiso no funcionan Alt-Tab, el gestor de ventanas, pegar desde el historial ni Limpiar teclado.
3. Para que arranque sola, activa "Abrir al iniciar sesión" en Preferencias.

La app se firma sin cuenta de desarrollador. Cada vez que la recompilas, macOS puede quitarle el permiso de Accesibilidad y hay que volver a dárselo.

## Pruebas

```bash
./build.sh test
```

Corre las pruebas automáticas dentro de la app (103 pruebas, unos segundos).

```bash
./uitest.sh
```

Abre la app real y la maneja con clics y teclado (85 pruebas, unos 8 minutos). Al terminar deja todo como estaba: portapapeles, historial, interruptores y brillo. No borra archivos ni escribe contraseñas. No toques el mouse ni el teclado mientras corre.

## Estructura

| Archivo | Contenido |
|---|---|
| `Sources/App.swift` | Panel de la barra de menú, preferencias, ícono de la barra |
| `Sources/System.swift` | CPU, memoria, disco, no dormir, brillo, limpiar disco, liberar memoria |
| `Sources/Input.swift` | Atajos globales, gestor de ventanas, Alt-Tab, limpiar teclado, portapapeles |
| `Sources/Annotate.swift` | Editor de imágenes |
| `Sources/SelfTest.swift` | Pruebas automáticas (`--selftest`) |
| `icon.swift` | Dibuja el logo y crea `AppIcon.icns` (`swift icon.swift`) |
| `build.sh` | Compila y arma `MiMenu.app` |
| `uitest.sh` | Pruebas con la app real |

Los datos del historial se guardan en `~/Library/Application Support/MiMenu/`.
