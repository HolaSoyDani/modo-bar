# === BAR MODE - inicio ===
# Mantener el Mac despierto con la tapa cerrada (clamshell sin monitor externo),
# APAGANDO la pantalla al cerrar la tapa, y pudiendo dormir a mano cuando quieras.
# El flag ~/.bar-mode-active es la fuente de la verdad (lo leen el watcher y sleepwatcher).

# 🍺 Activar: la tapa ya no manda (despierto + pantalla apagada al cerrar)
alias bar-on='sudo pmset -a disablesleep 1 && touch "$HOME/.bar-mode-active" && echo "🍺 Modo bar ON: tapa cerrada = despierto + pantalla apagada"'

# 🏠 Desactivar: vuelve al comportamiento normal
alias bar-off='sudo pmset -a disablesleep 0 && rm -f "$HOME/.bar-mode-active" && echo "🏠 Modo bar OFF: el Mac vuelve a dormir con la tapa"'

# 💤 Dormir AHORA, atravesando bar mode (no borra el flag → al despertar vuelve a bar mode)
alias zzz='"$HOME/.local/bin/zzz-sleep.sh"'

# 🔍 Ver estado actual
bar-status() {
  echo "disablesleep : $(pmset -g | awk '/SleepDisabled/{print $2}')"
  [ -f "$HOME/.bar-mode-active" ] && echo "flag bar-mode : ON (~/.bar-mode-active)" || echo "flag bar-mode : OFF"
  if launchctl list 2>/dev/null | grep -q io.github.holasoydani.modo-bar; then
    echo "watcher tapa : corriendo ✅"
  else
    echo "watcher tapa : PARADO ⚠️"
  fi
}

# 🍻 Modo bar con auto-apagado (anti-olvidos). Default 3h.
# Uso: bar-on-for          → 3h
#      bar-on-for 5        → 5h
bar-on-for() {
  local hours=${1:-3}
  sudo pmset -a disablesleep 1
  touch "$HOME/.bar-mode-active"
  echo "🍺 Modo bar ON durante ${hours}h (auto-OFF al terminar)"
  ( sleep $((hours * 3600)) \
    && sudo pmset -a disablesleep 0 \
    && rm -f "$HOME/.bar-mode-active" \
    && osascript -e 'display notification "Modo bar OFF automático" with title "Mac"' \
  ) &!
}

# ☕ Caffeinate: tapa ABIERTA, evitar suspensión por inactividad.
# Cancelar con Ctrl+C o cerrando la terminal.
alias caf='caffeinate -dimsu'

# ⏱️ Caffeinate por X horas en background. Default 2h.
# Uso: caf-for             → 2h
#      caf-for 4           → 4h
caf-for() {
  local hours=${1:-2}
  caffeinate -dimsu -t $((hours * 3600)) &!
  echo "☕ Despierto ${hours}h en background (PID $!). Mata con: kill $!"
}
# === BAR MODE - fin ===
