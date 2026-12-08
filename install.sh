#!/bin/bash
# install.sh — instala el Modo Bar en este Mac. Idempotente: si algo ya está igual, no lo toca;
# si existe y es distinto, deja copia .bak-<fecha> antes de sobrescribir.
#
# Uso: ./install.sh [--dry-run] [--no-system]
#   --dry-run    enseña lo que haría sin tocar nada
#   --no-system  solo ficheros del usuario: sin sudo, sin launchctl ni servicios (para probar con un HOME falso)
#
# NO instala dependencias de Homebrew (skhd, sleepwatcher): si faltan, te dice el comando y para.
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
DRY=0; NOSYS=0
for a in "$@"; do
  case "$a" in
    --dry-run)   DRY=1 ;;
    --no-system) NOSYS=1 ;;
    -h|--help)   sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "Opción desconocida: $a" >&2; exit 2 ;;
  esac
done

LABEL=io.github.holasoydani.modo-bar
STAMP=$(date +%Y%m%d-%H%M%S)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

say()  { printf '%s\n' "$*"; }
run()  { if [ "$DRY" = 1 ]; then say "    [dry] $*"; else "$@"; fi; }
die()  { say "❌ $*" >&2; exit 1; }
# Sustituye los marcadores de las plantillas por los valores de este Mac
render() { sed -e "s|__HOME__|$HOME|g" -e "s|__USER__|$(id -un)|g" "$1" > "$2"; }

# install_file ORIGEN DESTINO MODO
install_file() {
  local src=$1 dst=$2 mode=$3
  if [ -e "$dst" ] && cmp -s "$src" "$dst"; then say "  = $dst (sin cambios)"; return; fi
  if [ -e "$dst" ]; then run cp -p "$dst" "$dst.bak-$STAMP"; say "  ↺ copia de seguridad: $dst.bak-$STAMP"; fi
  run mkdir -p "$(dirname "$dst")"
  run cp "$src" "$dst"
  run chmod "$mode" "$dst"
  say "  + $dst"
}

say "🍺 Instalando Modo Bar en $HOME$([ "$DRY" = 1 ] && echo ' (dry-run)')"

# ── 0. Comprobaciones ────────────────────────────────────────────────────────
[ "$(uname -s)" = Darwin ] || die "esto es solo para macOS"
[ "$(uname -m)" = arm64 ] || say "⚠️  Solo se ha probado en Apple Silicon (macOS 26 y 27)."
missing=()
command -v skhd >/dev/null 2>&1 || missing+=("brew install koekeishiya/formulae/skhd")
command -v sleepwatcher >/dev/null 2>&1 || [ -x /opt/homebrew/opt/sleepwatcher/sbin/sleepwatcher ] \
  || missing+=("brew install sleepwatcher")
if [ ${#missing[@]} -gt 0 ]; then
  say "⚠️  Faltan dependencias (no las instalo yo):"
  for m in "${missing[@]}"; do say "     $m"; done
  [ "$NOSYS" = 1 ] || die "instálalas y vuelve a lanzar ./install.sh"
fi

# ── 1. Scripts ───────────────────────────────────────────────────────────────
say "• Scripts"
install_file "$REPO/bin/barmode-lid-watch.sh"  "$HOME/.local/bin/barmode-lid-watch.sh" 755
install_file "$REPO/bin/clamshell-governor.py" "$HOME/.local/bin/clamshell-governor.py" 755
install_file "$REPO/bin/zzz-sleep.sh"          "$HOME/.local/bin/zzz-sleep.sh" 755
# Wrapper con nombre: es lo que enseña Ajustes > General > Ítems de inicio ("Modo Bar" y no "bash")
printf '#!/bin/sh\n# Nombre visible en Ajustes > Ítems de inicio para launchd %s\nexec "$@"\n' "$LABEL" > "$TMP/wrapper"
install_file "$TMP/wrapper" "$HOME/.local/libexec/segundo-plano/Modo Bar" 755

# ── 2. Hook de sleepwatcher ──────────────────────────────────────────────────
say "• Hook al despertar"
install_file "$REPO/hooks/wakeup" "$HOME/.wakeup" 700

# ── 3. Comandos de terminal (bar-on, bar-off, zzz…) ──────────────────────────
say "• Comandos de shell"
if [ -f "$HOME/.zshrc" ] && grep -q 'BAR MODE - inicio' "$HOME/.zshrc" && ! grep -q 'modo-bar/bar-mode\.zsh' "$HOME/.zshrc"; then
  say "  = ~/.zshrc ya tiene el bloque BAR MODE pegado a mano: no lo toco"
elif [ -f "$HOME/.zshrc" ] && grep -q 'modo-bar/bar-mode\.zsh' "$HOME/.zshrc"; then
  install_file "$REPO/shell/bar-mode.zsh" "$HOME/.config/modo-bar/bar-mode.zsh" 644
  say "  = ~/.zshrc ya carga el Modo Bar"
else
  install_file "$REPO/shell/bar-mode.zsh" "$HOME/.config/modo-bar/bar-mode.zsh" 644
  if [ "$DRY" = 1 ]; then say "    [dry] añadir a ~/.zshrc: source ~/.config/modo-bar/bar-mode.zsh"
  else
    printf '\n# === BAR MODE - inicio ===\n[ -f "$HOME/.config/modo-bar/bar-mode.zsh" ] && source "$HOME/.config/modo-bar/bar-mode.zsh"\n# === BAR MODE - fin ===\n' >> "$HOME/.zshrc"
  fi
  say "  + ~/.zshrc (source de bar-mode.zsh)"
fi

# ── 4. Atajo Cmd+Esc (skhd) ──────────────────────────────────────────────────
say "• Atajo Cmd+Esc"
render "$REPO/config/skhdrc" "$TMP/skhdrc"
if [ ! -e "$HOME/.skhdrc" ]; then
  install_file "$TMP/skhdrc" "$HOME/.skhdrc" 644
elif grep -q 'zzz-request' "$HOME/.skhdrc"; then
  say "  = ~/.skhdrc ya tiene el atajo"
else
  run cp -p "$HOME/.skhdrc" "$HOME/.skhdrc.bak-$STAMP"
  if [ "$DRY" = 1 ]; then say "    [dry] añadir el atajo al final de ~/.skhdrc"
  else { printf '\n'; cat "$TMP/skhdrc"; } >> "$HOME/.skhdrc"; fi
  say "  + ~/.skhdrc (atajo añadido al final; copia en .bak-$STAMP)"
fi

# ── 5. LaunchAgent del watcher ───────────────────────────────────────────────
say "• LaunchAgent"
render "$REPO/launchd/$LABEL.plist" "$TMP/$LABEL.plist"
plutil -lint -s "$TMP/$LABEL.plist" || die "el plist generado no es válido"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
plist_changed=1; { [ -e "$PLIST" ] && cmp -s "$TMP/$LABEL.plist" "$PLIST"; } && plist_changed=0
install_file "$TMP/$LABEL.plist" "$PLIST" 644

if [ "$NOSYS" = 1 ]; then
  say "• (--no-system) me salto sudoers, launchctl y servicios"
  say "✅ Ficheros instalados."
  exit 0
fi

# ── 6. sudo sin contraseña SOLO para /usr/bin/pmset ──────────────────────────
say "• sudoers para pmset"
if sudo -n /usr/bin/pmset -g >/dev/null 2>&1; then
  say "  = sudo pmset ya va sin contraseña"
else
  render "$REPO/sudoers/pmset-nopasswd" "$TMP/pmset-nopasswd"
  /usr/sbin/visudo -cf "$TMP/pmset-nopasswd" >/dev/null || die "la regla de sudoers no valida"
  run sudo install -m 0440 -o root -g wheel "$TMP/pmset-nopasswd" /etc/sudoers.d/pmset-nopasswd
  say "  + /etc/sudoers.d/pmset-nopasswd"
fi

# ── 7. Arrancar servicios ────────────────────────────────────────────────────
say "• Servicios"
UIDN=$(id -u)
if launchctl print "gui/$UIDN/$LABEL" >/dev/null 2>&1; then
  if [ "$plist_changed" = 1 ]; then
    run launchctl bootout "gui/$UIDN/$LABEL" || true
    run launchctl bootstrap "gui/$UIDN" "$PLIST"; say "  ↻ watcher recargado"
  else
    say "  = watcher ya cargado"
  fi
else
  run launchctl bootstrap "gui/$UIDN" "$PLIST"; say "  + watcher cargado"
fi
if launchctl print "gui/$UIDN/com.koekeishiya.skhd" >/dev/null 2>&1; then
  say "  = skhd ya corre (recarga ~/.skhdrc solo)"
else
  run skhd --start-service; say "  + skhd arrancado"
fi
if launchctl print "gui/$UIDN/homebrew.mxcl.sleepwatcher" >/dev/null 2>&1; then
  say "  = sleepwatcher ya corre"
else
  run brew services start sleepwatcher; say "  + sleepwatcher arrancado"
fi

say ""
say "✅ Modo Bar instalado. Últimos pasos a mano:"
say "   1. Ajustes > Privacidad y seguridad > Accesibilidad: permitir skhd (sin esto Cmd+Esc no hace nada)."
say "   2. Abre una terminal nueva y lanza: bar-on"
