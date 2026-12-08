#!/bin/bash
# uninstall.sh — quita el Modo Bar y deja el Mac durmiendo con la tapa como siempre.
#
# Uso: ./uninstall.sh [--dry-run] [--no-system]
#   --dry-run    enseña lo que haría sin tocar nada
#   --no-system  solo ficheros del usuario: sin sudo, sin launchctl ni servicios
#
# NO desinstala skhd ni sleepwatcher (puede que los uses para otras cosas): te da los comandos.
# NO borra ~/.barmode.log ni las copias .bak-* (por si hay que mirar algo después).
set -euo pipefail

DRY=0; NOSYS=0
for a in "$@"; do
  case "$a" in
    --dry-run)   DRY=1 ;;
    --no-system) NOSYS=1 ;;
    -h|--help)   sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Opción desconocida: $a" >&2; exit 2 ;;
  esac
done

LABEL=io.github.holasoydani.modo-bar
STAMP=$(date +%Y%m%d-%H%M%S)
say() { printf '%s\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then say "    [dry] $*"; else "$@"; fi; }
rm_if() { if [ -e "$1" ]; then run rm -f "$1"; say "  - $1"; fi; }

say "🏠 Desinstalando Modo Bar de $HOME$([ "$DRY" = 1 ] && echo ' (dry-run)')"

if [ "$NOSYS" = 0 ]; then
  say "• Watcher y energía"
  UIDN=$(id -u)
  if launchctl print "gui/$UIDN/$LABEL" >/dev/null 2>&1; then
    run launchctl bootout "gui/$UIDN/$LABEL" || true; say "  - watcher descargado"
  fi
  # Lo primero que hay que deshacer: que el Mac vuelva a dormir al cerrar la tapa
  run sudo /usr/bin/pmset -a disablesleep 0; say "  - disablesleep 0 (vuelve a dormir con la tapa)"
fi

say "• Ficheros"
rm_if "$HOME/Library/LaunchAgents/$LABEL.plist"
rm_if "$HOME/.local/bin/barmode-lid-watch.sh"
rm_if "$HOME/.local/bin/clamshell-governor.py"
rm_if "$HOME/.local/bin/zzz-sleep.sh"
rm_if "$HOME/.local/libexec/segundo-plano/Modo Bar"
rm_if "$HOME/.config/modo-bar/bar-mode.zsh"
[ -d "$HOME/.config/modo-bar" ] && run rmdir "$HOME/.config/modo-bar" 2>/dev/null || true
rm_if "$HOME/.local/state/clamshell-governor.json"
rm_if "$HOME/.bar-mode-active"
rm_if "$HOME/.zzz-request"
# ~/.wakeup solo si es el nuestro
if [ -f "$HOME/.wakeup" ] && grep -q 'bar-mode-active' "$HOME/.wakeup"; then rm_if "$HOME/.wakeup"; fi

say "• ~/.zshrc y ~/.skhdrc"
if [ -f "$HOME/.zshrc" ] && grep -q 'BAR MODE - inicio' "$HOME/.zshrc"; then
  run cp -p "$HOME/.zshrc" "$HOME/.zshrc.bak-$STAMP"
  run sed -i '' '/# === BAR MODE - inicio ===/,/# === BAR MODE - fin ===/d' "$HOME/.zshrc"
  say "  - bloque BAR MODE quitado de ~/.zshrc (copia en .bak-$STAMP)"
fi
if [ -f "$HOME/.skhdrc" ] && grep -q 'zzz-request' "$HOME/.skhdrc"; then
  run cp -p "$HOME/.skhdrc" "$HOME/.skhdrc.bak-$STAMP"
  if grep -q '>>> modo-bar >>>' "$HOME/.skhdrc"; then
    run sed -i '' '/# >>> modo-bar >>>/,/# <<< modo-bar <<</d' "$HOME/.skhdrc"
  else
    run sed -i '' '/zzz-request/d' "$HOME/.skhdrc"
  fi
  say "  - atajo Cmd+Esc quitado de ~/.skhdrc (copia en .bak-$STAMP)"
fi

if [ "$NOSYS" = 0 ] && [ -e /etc/sudoers.d/pmset-nopasswd ]; then
  say "• sudoers"
  run sudo rm -f /etc/sudoers.d/pmset-nopasswd; say "  - /etc/sudoers.d/pmset-nopasswd"
fi

say ""
say "✅ Modo Bar desinstalado. Si ya no usas sus dependencias:"
say "   skhd --stop-service && brew uninstall skhd && brew untap koekeishiya/formulae"
say "   brew services stop sleepwatcher && brew uninstall sleepwatcher"
say "   y quita skhd de Ajustes > Privacidad y seguridad > Accesibilidad."
