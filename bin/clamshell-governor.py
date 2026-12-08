#!/usr/bin/env python3
"""
clamshell-governor — gobernador térmico consciente de la tapa (pensado para MacBooks sin ventilador).

Idea: cuando la tapa se cierra (Modo Bar / clamshell despierto), el chasis caliente
queda a milímetros de la pantalla. Sin ventilador, la única palanca
para bajar temperatura es reducir CPU. Así que al cerrar la tapa, este governor
throttlea los procesos PESADOS del usuario a E-cores (taskpolicy -b); al abrirla,
restaura SOLO los que él mismo throttleó.

Detección : ioreg AppleClamshellState  (Yes = cerrada, No = abierta)
Palanca   : taskpolicy -b (throttle a E-cores) / -B (restaurar), reversible
Seguridad : nunca toca procesos que YA estaban en background (p. ej. trabajos largos
            lanzados con taskpolicy -b a propósito). Solo restaura lo suyo.

Uso:
  clamshell-governor.py --status              # estado tapa + procesos calientes + tracking
  clamshell-governor.py --once                # una pasada según el estado REAL de la tapa
  clamshell-governor.py --once --dry-run      # una pasada, dice qué haría sin tocar nada
  clamshell-governor.py --once --force-closed # simula tapa cerrada (para pruebas)
  clamshell-governor.py --once --force-open   # simula tapa abierta (para pruebas)
  clamshell-governor.py --daemon              # loop (lo usa el LaunchAgent)
"""
import subprocess, sys, os, time, json, argparse, datetime

CPU_UMBRAL = 15.0   # % CPU mínimo para considerar un proceso "caliente" (candidato a throttle)
INTERVALO  = 5      # segundos entre sondas en modo --daemon
PRI_NORMAL_MIN = 21 # PRI > 20 = proceso en foreground normal; <=20 = ya throttled/background
STATE_FILE = os.path.expanduser("~/.local/state/clamshell-governor.json")
EXCLUIR = {"WindowServer", "loginwindow", "launchd", "clamshell-governor.py", "clamshell-governor",
           "claude", "node"}   # no throttlear herramientas interactivas (Claude Code / dev)

def log(msg):
    print(f"{datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')} {msg}", flush=True)

def tapa_cerrada(force=None):
    """True = tapa cerrada. force='closed'/'open' para pruebas."""
    if force == "closed": return True
    if force == "open":   return False
    try:
        out = subprocess.check_output(["ioreg", "-r", "-k", "AppleClamshellState"],
                                      text=True, stderr=subprocess.DEVNULL)
        for line in out.splitlines():
            if "AppleClamshellState" in line:
                return "Yes" in line
    except Exception:
        pass
    return False   # fail-safe: si no se puede leer, asumir abierta (no throttlear)

def cargar_estado():
    try:
        with open(STATE_FILE) as f:
            return json.load(f)          # {"throttled": [pid, ...]}
    except Exception:
        return {"throttled": []}

def guardar_estado(st):
    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    with open(STATE_FILE, "w") as f:
        json.dump(st, f)

def vivo(pid):
    try:
        os.kill(pid, 0); return True
    except Exception:
        return False

def procesos_calientes():
    """Procesos del usuario actual con CPU > umbral y PRI normal (no ya-throttled)."""
    uid, mypid = os.getuid(), os.getpid()
    out = subprocess.check_output(["ps", "-axo", "pid=,uid=,pri=,%cpu=,comm="], text=True)
    res = []
    for line in out.splitlines():
        parts = line.split(None, 4)
        if len(parts) < 5:
            continue
        spid, suid, spri, scpu, comm = parts
        try:
            pid, puid, pri, cpu = int(spid), int(suid), int(spri), float(scpu)
        except ValueError:
            continue
        if puid != uid or pid == mypid:      continue   # solo los míos, no yo mismo
        if pri < PRI_NORMAL_MIN:             continue   # ya throttled/background -> NO tocar
        if cpu < CPU_UMBRAL:                 continue   # no calienta
        base = os.path.basename(comm)
        if base in EXCLUIR:                  continue
        res.append((pid, cpu, base))
    return res

def throttle(pid):
    subprocess.run(["taskpolicy", "-b", "-p", str(pid)], check=False)

def restaurar(pid):
    subprocess.run(["taskpolicy", "-B", "-p", str(pid)], check=False)

def pasada(force=None, dry=False):
    st = cargar_estado()
    ya = set(st.get("throttled", []))
    cerrada = tapa_cerrada(force)

    if cerrada:
        nuevos = 0
        for pid, cpu, name in procesos_calientes():
            if pid in ya:
                continue
            if dry:
                log(f"[dry] throttlearía {name} (pid {pid}, {cpu:.0f}% CPU)")
            else:
                throttle(pid)
                ya.add(pid)
                log(f"[throttle] {name} (pid {pid}, {cpu:.0f}% CPU) -> E-cores")
                nuevos += 1
        if not dry and nuevos:
            st["throttled"] = sorted(ya)
            guardar_estado(st)
        return "cerrada", nuevos
    else:
        # tapa abierta: restaurar SOLO lo que throttleé yo
        restaurados = 0
        quedan = []
        for pid in ya:
            if not vivo(pid):
                continue                 # murió, olvidar
            if dry:
                log(f"[dry] restauraría pid {pid} -> P-cores")
                quedan.append(pid)
            else:
                restaurar(pid)
                log(f"[restore] pid {pid} -> P-cores")
                restaurados += 1
        if not dry:
            st["throttled"] = quedan
            guardar_estado(st)
        return "abierta", restaurados

def status():
    cerrada = tapa_cerrada()
    st = cargar_estado()
    print(f"tapa: {'CERRADA' if cerrada else 'abierta'} (AppleClamshellState)")
    print(f"tracking (throttled por mí): {st.get('throttled', [])}")
    print("procesos calientes candidatos ahora:")
    calientes = procesos_calientes()
    if not calientes:
        print("  (ninguno > %.0f%% CPU)" % CPU_UMBRAL)
    for pid, cpu, name in calientes:
        print(f"  {name} (pid {pid}) {cpu:.0f}% CPU")

def daemon():
    log(f"[daemon] clamshell-governor arrancado (intervalo {INTERVALO}s, umbral {CPU_UMBRAL}% CPU)")
    prev = None
    while True:
        try:
            estado, n = pasada()
            if estado != prev:
                log(f"[daemon] tapa {estado}" + (f", {n} procesos afectados" if n else ""))
                prev = estado
        except Exception as e:
            log(f"[daemon] error en pasada (continúo): {e}")
        time.sleep(INTERVALO)

def main():
    ap = argparse.ArgumentParser(description="Gobernador térmico consciente de la tapa")
    ap.add_argument("--status", action="store_true")
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--daemon", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--force-closed", action="store_true")
    ap.add_argument("--force-open", action="store_true")
    a = ap.parse_args()
    force = "closed" if a.force_closed else ("open" if a.force_open else None)

    if a.status:
        status()
    elif a.daemon:
        daemon()
    elif a.once:
        estado, n = pasada(force=force, dry=a.dry_run)
        log(f"[once] tapa {estado}, {n} procesos {'(dry-run)' if a.dry_run else 'afectados'}")
    else:
        ap.print_help()

if __name__ == "__main__":
    main()
