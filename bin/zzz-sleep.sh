#!/bin/bash
# Dormir el Mac a demanda. NO ejecuta sudo ni pmset directamente: solo pide al watcher
# de bar-mode que lo haga (mismo mecanismo que el atajo Cmd+Esc → sin race, sin sandbox).
# Latencia ~1s (el watcher hace polling). El watcher baja disablesleep y hace sleepnow.
/usr/bin/touch "$HOME/.zzz-request"
echo "💤 Petición de reposo enviada (el Mac dormirá en ~1s)"
