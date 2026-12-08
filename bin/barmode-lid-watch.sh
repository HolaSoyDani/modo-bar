#!/bin/bash
# Watcher de BAR MODE — único proceso privilegiado del sistema. Trabajos:
#  1) Al arrancar (login/boot): rearmar disablesleep si el flag está (persistencia).
#  2) Bucle: si hay petición de dormir (~/.zzz-request, creada con `touch` por zzz/Cmd+Esc),
#     duerme el Mac. El watcher es el ÚNICO que ejecuta el sleep → sin race, sin sudo en el atajo.
#  3) Bucle: si flag presente y disablesleep se ha caído (p.ej. tras un wake), lo rearma.
#     Respaldo de sleepwatcher: aunque ~/.wakeup falle, el bar mode se recupera solo.
#  4) Bucle: si flag + tapa cerrada + sin monitor externo → displaysleepnow (apaga pantalla).

FLAG="$HOME/.bar-mode-active"
SLEEP_REQ="$HOME/.zzz-request"
LOG="$HOME/.barmode.log"
log() { echo "$(/bin/date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

# (1) Rearme al boot/login
if [ -f "$FLAG" ]; then
  /usr/bin/sudo /usr/bin/pmset -a disablesleep 1
  log "boot: flag presente -> disablesleep 1"
fi

PREV="No"
SUPPRESS=0
LAST_DSLEEP=0     # epoch del último `pmset displaysleepnow` (ver trabajo 4)
DBEAT=30          # latido de seguridad: como mucho 1 displaysleepnow cada 30s en reposo
DTHROTTLE=3       # mínimo entre disparos cuando el usuario acaba de tocar algo
while true; do
  # (2) Petición de dormir a demanda
  if [ -f "$SLEEP_REQ" ]; then
    /bin/rm -f "$SLEEP_REQ"
    log "zzz-request: durmiendo (killer sostenido de caffeinate + sleepnow)"
    /usr/bin/sudo /usr/bin/pmset -a disablesleep 0
    # Claude Code (y otras apps) RELANZAN caffeinate al instante. Matarlo una vez no basta:
    # lo matamos en bucle de fondo (~10s) para que no pueda mantener la assertion
    # 'PreventUserIdleSystemSleep' que impide que sleepnow duerma. Issue claude-code #21432.
    ( for k in $(/usr/bin/seq 1 34); do /usr/bin/killall caffeinate 2>/dev/null; /bin/sleep 0.3; done ) &
    KPID=$!
    /usr/bin/pmset displaysleepnow   # apaga display -> libera "prevent sleep while display on"
    /bin/sleep 0.6
    /usr/bin/pmset sleepnow
    /bin/sleep 6   # si duerme, el proceso se congela aquí hasta el wake
    /bin/kill "$KPID" 2>/dev/null
    log "zzz-request: fin del intento de sleep"
    /bin/sleep 1
    continue
  fi

  if [ -f "$FLAG" ]; then
    # (3) Rearme de bar mode SOLO cuando el usuario está ACTIVO (acaba de tocar teclado/ratón
    # = despertó el Mac de verdad). En dark wakes de mantenimiento (nadie tocando, idle alto)
    # NO rearma, para que el Mac se MANTENGA dormido tras un zzz hasta que el usuario vuelva.
    DS=$(/usr/bin/pmset -g | /usr/bin/awk '/SleepDisabled/{print $2}')
    if [ "$DS" != "1" ]; then
      IDLE=$(/usr/sbin/ioreg -c IOHIDSystem | /usr/bin/awk -F'= ' '/HIDIdleTime/{print int($2/1000000000); exit}')
      if [ "${IDLE:-999}" -lt 4 ]; then
        /usr/bin/sudo /usr/bin/pmset -a disablesleep 1
        log "usuario activo (idle=${IDLE}s) -> rearmado bar mode"
      fi
    fi

    # (4) Con la tapa cerrada: (a) apagar pantalla si no hay monitor externo;
    #     (b) THROTTLE TÉRMICO -> bajar los procesos pesados a E-cores para que el chasis
    #     caliente no cueza la pantalla cerrada (clamshell-governor, motor Python ya probado).
    CLAM=$(/usr/sbin/ioreg -r -k AppleClamshellState 2>/dev/null | /usr/bin/grep -m1 AppleClamshellState | /usr/bin/grep -oE 'Yes|No')
    GOV="$HOME/.local/bin/clamshell-governor.py"
    if [ "$CLAM" = "Yes" ]; then
      if [ "$PREV" != "Yes" ]; then
        # flanco de cierre: chequear monitor externo (solo afecta al apagado de pantalla)
        NDISP=$(/usr/sbin/system_profiler SPDisplaysDataType 2>/dev/null | /usr/bin/grep -c "Resolution:")
        if [ "${NDISP:-1}" -gt 1 ]; then SUPPRESS=1; else SUPPRESS=0; fi
        # throttle térmico inmediato de lo que ya corre (independiente del monitor externo)
        /usr/bin/python3 "$GOV" --once --force-closed >> "$LOG" 2>&1
      fi
      # (4a) Apagado de pantalla — NO en cada vuelta del bucle.
      # Cada `pmset` abre una conexión nueva con SkyLight ("New conn / Closing conn" en el log
      # del WindowServer). Llamarlo en cada vuelta del bucle (~3.600 veces/hora con la tapa
      # cerrada) acaba tumbando el WindowServer, y loginwindow cierra la sesión entera
      # (directLogoutReason: WindowServerExited).
      # Ahora se dispara: (1) en el FLANCO de cierre, (2) si el usuario acaba de tocar teclado/
      # ratón — único modo de reencender la pantalla con la tapa cerrada — con un mínimo de
      # DTHROTTLE s entre disparos, y (3) un latido cada DBEAT s por si algo la enciende sin HID.
      # En reposo: ~120 invocaciones/hora en vez de 3.600 (30x menos).
      if [ "$SUPPRESS" = "0" ]; then
        NOW=$(/bin/date +%s)
        SINCE=$((NOW - LAST_DSLEEP))
        DIDLE=$(/usr/sbin/ioreg -c IOHIDSystem | /usr/bin/awk -F'= ' '/HIDIdleTime/{print int($2/1000000000); exit}')
        if [ "$PREV" != "Yes" ] \
           || { [ "${DIDLE:-999}" -lt 3 ] && [ "$SINCE" -ge "$DTHROTTLE" ]; } \
           || [ "$SINCE" -ge "$DBEAT" ]; then
          /usr/bin/pmset displaysleepnow
          LAST_DSLEEP=$NOW
        fi
      fi
      # GARANTÍA anti "cores a todo trapo con tapa cerrada": en CADA vuelta (1s) una detección
      # BARATA en bash — si aparece cualquier proceso del usuario en P-cores (PRI>=21) por encima
      # del umbral, dispara el governor al instante. Solo arranca Python si hay algo que bajar,
      # así que vigilar en continuo NO cuesta CPU. Ventana de reacción ~1s.
      HOT=$(/bin/ps -axo uid=,pri=,%cpu=,comm= | /usr/bin/awk -v u="$UID" \
            '$1==u && $2>=21 && $3>15.0 { n=split($4,a,"/"); b=a[n]; if (b!="claude" && b!="node") { print b; exit } }')
      if [ -n "$HOT" ]; then
        /usr/bin/python3 "$GOV" --once --force-closed >> "$LOG" 2>&1
      fi
    elif [ "$PREV" = "Yes" ]; then
      # flanco de apertura: restaurar a P-cores SOLO lo que throttleó el governor
      /usr/bin/python3 "$GOV" --once --force-open >> "$LOG" 2>&1
    fi
    PREV="$CLAM"
  else
    PREV="No"
  fi

  /bin/sleep 1
done
