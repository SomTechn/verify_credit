#!/usr/bin/env python3
"""
Estimador de horas de trabajo invertidas en VerifyCredit, a partir del historial
de commits de GitHub. No forma parte de la aplicación (no lo carga index.html);
es una herramienta para el dashboard de Novedades/Horas que Somar usa para ver
el tiempo invertido en el proyecto.

Cómo funciona (en palabras simples):
- Se trae la fecha y hora de cada commit publicado en el repositorio.
- Los commits que ocurren con poca diferencia de tiempo entre sí (menos de
  GAP_MIN minutos) se agrupan como una sola "sesión de trabajo".
- La duración de cada sesión es el tiempo entre el primer y el último commit
  de esa sesión, más un margen (BUFFER_MIN) porque el trabajo real (pensar,
  probar, escribir) empieza antes del primer commit y sigue un poco después
  del último.
- Se calculan dos cifras: una "baja" (solo el tramo entre commits, sin margen)
  y una "estimada" (con el margen). La real está en algún punto entre ambas.

Esto es una aproximación: no mide el tiempo exacto que Somar estuvo frente a
la pantalla, sino que lo calcula a partir de cuándo se publicaron los cambios.

Requiere: gh (GitHub CLI) ya autenticado, o la variable de entorno GH_TOKEN.

Uso:
    python3 horas_trabajo.py > sesiones.json
"""
import json
import subprocess
import sys
from datetime import datetime, timedelta, timezone

REPO = "SomTechn/verify_credit"
GAP_MIN = 60       # commits con menos de esto entre sí -> misma sesión
BUFFER_MIN = 20    # margen que se suma a cada sesión (antes del primer commit)
MIN_SESION_MIN = 15  # duración mínima de una sesión (incluso con un solo commit)
TZ_HN = timezone(timedelta(hours=-6))  # Honduras, sin horario de verano


def obtener_commits():
    """Trae todos los commits del repo (todas las páginas) vía gh api."""
    out = subprocess.run(
        ["gh", "api", "--paginate", f"repos/{REPO}/commits?per_page=100",
         "--jq", ".[] | {fecha: .commit.author.date, sha: .sha, msg: .commit.message, autor: .commit.author.name}"],
        capture_output=True, text=True, check=True,
    ).stdout
    commits = [json.loads(l) for l in out.splitlines() if l.strip()]
    for c in commits:
        c["dt"] = datetime.fromisoformat(c["fecha"].replace("Z", "+00:00")).astimezone(TZ_HN)
        c["msg1"] = c["msg"].splitlines()[0][:140]
    commits.sort(key=lambda c: c["dt"])
    return commits


def agrupar_sesiones(commits):
    sesiones = []
    actual = []
    for c in commits:
        if actual and (c["dt"] - actual[-1]["dt"]) > timedelta(minutes=GAP_MIN):
            sesiones.append(actual)
            actual = []
        actual.append(c)
    if actual:
        sesiones.append(actual)

    filas = []
    for s in sesiones:
        ini, fin = s[0]["dt"], s[-1]["dt"]
        min_bruto = max((fin - ini).total_seconds() / 60, 0)
        min_estimado = max(min_bruto + BUFFER_MIN, MIN_SESION_MIN)
        filas.append({
            "fecha": ini.date().isoformat(),
            "inicio": ini.strftime("%H:%M"),
            "fin": fin.strftime("%H:%M"),
            "min_bajo": round(min_bruto, 1),
            "min_estimado": round(min_estimado, 1),
            "commits": len(s),
            "primero": s[0]["msg1"],
            "ultimo": s[-1]["msg1"],
        })
    return filas


def por_dia(sesiones):
    dias = {}
    for s in sesiones:
        d = dias.setdefault(s["fecha"], {"fecha": s["fecha"], "min_bajo": 0, "min_estimado": 0, "commits": 0, "sesiones": 0})
        d["min_bajo"] += s["min_bajo"]
        d["min_estimado"] += s["min_estimado"]
        d["commits"] += s["commits"]
        d["sesiones"] += 1
    return sorted(dias.values(), key=lambda x: x["fecha"])


def main():
    commits = obtener_commits()
    if not commits:
        print(json.dumps({"error": "sin commits"}), file=sys.stdout)
        return
    sesiones = agrupar_sesiones(commits)
    dias = por_dia(sesiones)
    total_bajo = sum(s["min_bajo"] for s in sesiones) / 60
    total_est = sum(s["min_estimado"] for s in sesiones) / 60
    salida = {
        "generado_en": datetime.now(TZ_HN).isoformat(),
        "repo": REPO,
        "parametros": {"gap_min": GAP_MIN, "buffer_min": BUFFER_MIN, "min_sesion_min": MIN_SESION_MIN},
        "totales": {
            "horas_bajo": round(total_bajo, 1),
            "horas_estimado": round(total_est, 1),
            "commits": len(commits),
            "sesiones": len(sesiones),
            "dias_trabajados": len(dias),
            "desde": commits[0]["dt"].date().isoformat(),
            "hasta": commits[-1]["dt"].date().isoformat(),
        },
        "por_dia": dias,
        "sesiones": list(reversed(sesiones)),  # más reciente primero
    }
    print(json.dumps(salida, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
