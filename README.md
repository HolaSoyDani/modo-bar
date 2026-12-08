# Modo Bar

**Cierra la tapa del MacBook y que siga trabajando.** Sin monitor externo, sin apps de pago: la pantalla se apaga, la sesión se bloquea y lo que tenías en marcha (SSH, descargas, compilaciones, agentes…) sigue corriendo. Cuando quieras que duerma de verdad, **Cmd+Esc**.

Por debajo son unos pocos scripts sobre `pmset`, `launchd` y `taskpolicy`: reposo a demanda, rearme automático al despertar y un gobernador térmico que pasa los procesos pesados a los E-cores mientras la tapa está cerrada, para que el chasis no se caliente contra la pantalla.

**Compatibilidad:** macOS 26 y 27 en Apple Silicon. Requiere Homebrew, zsh, [`skhd`](https://github.com/koekeishiya/skhd) y [`sleepwatcher`](https://www.bernhard-baehr.de/).

## Funcionalidades

- **Clamshell sin monitor externo:** `pmset disablesleep 1` mientras el modo está activo.
- **Pantalla apagada y sesión bloqueada al cerrar la tapa** (`pmset displaysleepnow`). Se omite si hay un monitor externo conectado.
- **Reposo a demanda:** Cmd+Esc (vía `skhd`) o `zzz`. Al despertar, el modo sigue activo.
- **Rearme solo con actividad del usuario:** los *dark wakes* de mantenimiento no lo reactivan, así que el reposo se mantiene hasta que alguien toca el teclado o el ratón.
- **Gobernador térmico:** con la tapa cerrada, los procesos del usuario por encima del 15 % de CPU pasan a E-cores (`taskpolicy -b`). Al abrir la tapa se restauran solo los que bajó el gobernador.
- **Persistente entre reinicios:** el estado vive en `~/.bar-mode-active`.
- **Nombre legible** en *Ajustes › General › Ítems de inicio* («Modo Bar» en lugar de `bash`).

## Uso

| Comando | Acción |
|---|---|
| `bar-on` | Activa el modo |
| `bar-off` | Lo desactiva: el Mac vuelve a dormir al cerrar la tapa |
| `bar-on-for [h]` | Lo activa durante `h` horas (por defecto 3) y lo desactiva con una notificación |
| `bar-status` | Estado actual |
| `zzz` / **Cmd+Esc** | Reposo inmediato |
| `caf` / `caf-for [h]` | `caffeinate -dimsu` para la tapa abierta (por defecto 2 h) |

```console
$ bar-status
disablesleep : 1
flag bar-mode : ON (~/.bar-mode-active)
watcher tapa : corriendo ✅
```

## Arquitectura

```mermaid
flowchart LR
    B["bar-on / bar-off"] -->|crea o borra| F["~/.bar-mode-active"]
    B -->|sudo pmset| P["pmset: disablesleep, displaysleepnow, sleepnow"]
    T["Cmd+Esc (skhd)"] -->|touch| R["~/.zzz-request"]
    Z["zzz"] -->|touch| R
    F --> W["Watcher: LaunchAgent, bucle de 1 s"]
    R --> W
    W -->|sudo pmset| P
    W -->|tapa cerrada y CPU alta| G["clamshell-governor.py"]
    G -->|taskpolicy| C["P-cores / E-cores"]
    S["sleepwatcher"] -->|al despertar| H["~/.wakeup"]
    H -->|si hay actividad HID| P
```

- **`~/.bar-mode-active` es la fuente de verdad.** Lo leen el watcher y el hook de despertar; al estar en disco, sobrevive a los reinicios.
- **El watcher es el único ejecutor privilegiado.** El atajo y `zzz` solo crean `~/.zzz-request`: sin carreras entre procesos y sin `sudo` en el atajo.

### Watcher

`barmode-lid-watch.sh` corre como LaunchAgent (`RunAtLoad` + `KeepAlive`). En cada vuelta de 1 s:

1. **Arranque:** si el flag existe, aplica `disablesleep 1`.
2. **Petición de reposo** (`~/.zzz-request`): `disablesleep 0` → `displaysleepnow` → `sleepnow`, matando en bucle cualquier `caffeinate` durante ~10 s.
3. **Rearme:** si el flag existe y `disablesleep` se ha caído, lo reaplica solo si `HIDIdleTime` < 4 s.
4. **Tapa cerrada** (`ioreg AppleClamshellState`):
   - En el flanco de cierre: comprueba si hay monitor externo y lanza el gobernador.
   - `displaysleepnow` en el flanco de cierre, ante actividad HID (como mucho cada 3 s) y con un latido de 30 s.
   - Detección en `ps` + `awk` de procesos con más del 15 % de CPU en P-cores: si aparece alguno, invoca el gobernador en ese mismo ciclo.
5. **Flanco de apertura:** el gobernador restaura lo que bajó.

Log: `~/.barmode.log`.

### Gobernador térmico

`clamshell-governor.py` (solo librería estándar de Python):

- **Candidatos:** procesos del usuario con más del 15 % de CPU y `PRI ≥ 21`. Excluye `WindowServer`, `loginwindow`, `launchd`, `claude` y `node`.
- **Acción:** `taskpolicy -b -p PID` (a E-cores) y `taskpolicy -B -p PID` (restaurar). No detiene ni mata procesos.
- **Estado:** los PID bajados se guardan en `~/.local/state/clamshell-governor.json`; al abrir la tapa se restauran solo esos. Los procesos que ya estaban en segundo plano (`PRI < 21`) no se tocan.

```bash
clamshell-governor.py --status            # estado de la tapa, candidatos y PID bajados
clamshell-governor.py --once --dry-run    # qué haría ahora, sin aplicar nada
```

## Instalación

```bash
brew install koekeishiya/formulae/skhd sleepwatcher
git clone https://github.com/HolaSoyDani/modo-bar.git
cd modo-bar
./install.sh --dry-run    # muestra los cambios sin aplicarlos
./install.sh
```

Pasos manuales:

1. *Ajustes › Privacidad y seguridad › Accesibilidad:* permitir `skhd` (necesario para Cmd+Esc).
2. Abrir una terminal nueva y ejecutar `bar-on`.

`install.sh` es idempotente: omite lo que ya coincide y guarda una copia `.bak-<fecha>` de cualquier fichero que sobrescriba. No instala dependencias de Homebrew; si falta alguna, indica el comando y se detiene. Opciones: `--dry-run` y `--no-system` (solo ficheros de usuario, sin `sudo` ni `launchctl`).

### Ficheros instalados

| Origen | Destino | Función |
|---|---|---|
| `bin/barmode-lid-watch.sh` | `~/.local/bin/` | Watcher |
| `bin/clamshell-governor.py` | `~/.local/bin/` | Gobernador térmico |
| `bin/zzz-sleep.sh` | `~/.local/bin/` | Petición de reposo |
| `hooks/wakeup` | `~/.wakeup` | Hook de `sleepwatcher` |
| `shell/bar-mode.zsh` | `~/.config/modo-bar/` | Comandos de shell (se carga desde `~/.zshrc`) |
| `config/skhdrc` | `~/.skhdrc` | Atajo Cmd+Esc (se añade al final si el fichero existe) |
| `launchd/io.github.holasoydani.modo-bar.plist` | `~/Library/LaunchAgents/` | LaunchAgent del watcher |
| `sudoers/pmset-nopasswd` | `/etc/sudoers.d/` | `sudo` sin contraseña solo para `/usr/bin/pmset` |
| (generado) | `~/.local/libexec/segundo-plano/Modo Bar` | Wrapper `exec "$@"` que da nombre al ítem en segundo plano |

> **Seguridad:** cambiar `disablesleep` requiere root. La regla de sudoers se limita a `/usr/bin/pmset`, pero permite a cualquier proceso del usuario modificar los ajustes de energía sin contraseña.

## Desinstalación

```bash
./uninstall.sh --dry-run
./uninstall.sh
```

Restaura `disablesleep 0`, descarga el LaunchAgent y elimina los ficheros, el bloque de `~/.zshrc`, el atajo de `~/.skhdrc` (con copia de seguridad de ambos) y la regla de sudoers. `skhd` y `sleepwatcher` se mantienen; el script muestra los comandos para quitarlos.

## Diagnóstico

| Comprobación | Comando |
|---|---|
| Estado | `bar-status` |
| Actividad | `tail -f ~/.barmode.log` |
| Reposo real | `sysctl kern.waketime` antes y después, o `pmset -g log \| grep -E "Entering Sleep\|Wake from"` |
| Gobernador | `clamshell-governor.py --status` |
| LaunchAgent | `launchctl print gui/$(id -u)/io.github.holasoydani.modo-bar` |

Una pantalla apagada no implica reposo: la verificación fiable es `kern.waketime` o el log de `pmset`.

## Notas de diseño

- **`disablesleep 1` bloquea todas las transiciones de energía**, incluido el apagado de pantalla, por lo que hay que forzar `displaysleepnow`. Con `disablesleep 1`, `pmset sleepnow` se ignora sin error: hay que bajarlo antes de dormir.
- **`caffeinate`:** algunas herramientas lo lanzan y lo relanzan al terminar (por ejemplo Claude Code, [anthropics/claude-code#21432](https://github.com/anthropics/claude-code/issues/21432)). Su aserción `PreventUserIdleSystemSleep` impide `sleepnow`, de ahí el bucle que lo mata durante el reposo.
- **Cmd+Esc** está reservado por macOS y Atajos.app no puede ejecutar `sudo` desde su sandbox. `skhd` captura la tecla antes que el sistema y el atajo solo crea un fichero.
- **Dark wakes:** rearmar ante cualquier despertar reactivaba `disablesleep` durante los despertares de mantenimiento y el equipo dejaba de dormir. El rearme exige `HIDIdleTime` < 4 s.
- **`displaysleepnow` por eventos, no por ciclo:** cada invocación de `pmset` abre una conexión con WindowServer. A 1 Hz sostenido (~3.600 llamadas/h) puede acabar tumbando WindowServer, lo que cierra la sesión. Disparando por flanco, actividad HID y latido se queda en ~120 llamadas/h en reposo.
- **Sondas no fiables en Apple Silicon:** `IOMobileFramebufferShim/CurrentPowerState` devuelve `1` con la pantalla apagada e `IODisplayWrangler` no existe. `HIDIdleTime` (`ioreg -c IOHIDSystem`) sí es fiable para detectar actividad del usuario.
- **SSH durante el reposo:** con `tcpkeepalive` activo, macOS hace *dark wakes* para responder a los keepalives TCP y las conexiones sobreviven conectado a corriente. Con batería, macOS limita este comportamiento y un reposo largo puede cerrarlas.

## Limitaciones

- Con la tapa cerrada y sin cargador, el equipo no duerme hasta que se pide con `zzz` / Cmd+Esc o se desactiva el modo: consume batería.
- Latencia de hasta 1-2 s (bucle de 1 s).
- El monitor externo solo se detecta en el flanco de cierre ([#1](https://github.com/HolaSoyDani/modo-bar/issues/1)).
- Los comandos de shell son para zsh.
- Para cambiar la etiqueta del LaunchAgent (`io.github.holasoydani.modo-bar`) hay que editarla en el plist, en `bar-status` y en `install.sh` / `uninstall.sh`.

## Licencia

[MIT](LICENSE): úsalo, cámbialo y compártelo como quieras.
