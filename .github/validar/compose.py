"""Valida deploy/ con los valores de prueba de .env.example. Uso: compose.py <carpeta deploy>"""
import json
import re
import subprocess
import sys
from pathlib import Path

import yaml

deploy = Path(sys.argv[1])
fallos = []

r = subprocess.run(
    ["docker", "compose", "--env-file", str(deploy / ".env.example"),
     "-f", str(deploy / "docker-compose.yml"), "config", "--format", "json"],
    capture_output=True, text=True, encoding="utf-8")
if r.returncode:
    sys.exit(f"MAL docker compose config: {r.stderr.strip()}")
# Una variable sin definir es solo un aviso para Compose: la deja vacia y termina con 0.
if r.stderr.strip():
    fallos.append(f"docker compose config avisa: {r.stderr.strip()}")

servicios = json.loads(r.stdout)["services"]
entorno = servicios["fenrir"]["environment"]
for nombre, s in servicios.items():
    if "@sha256:" not in s["image"]:
        fallos.append(f"{nombre}: imagen sin digest (ADR-0003)")
    for p in s.get("ports", []):
        if p.get("host_ip") != entorno["FRIGATE_LAN_IP"]:
            fallos.append(f"{nombre}: el puerto {p['target']} no se limita a FRIGATE_LAN_IP (T5)")
        if p["target"] in (5000, 8554):
            fallos.append(f"{nombre}: el puerto {p['target']} no pide contrasena y no se publica (T6)")

texto = (deploy / "frigate/config.yml").read_text(encoding="utf-8")
try:
    yaml.safe_load(texto)
except yaml.YAMLError as e:
    fallos.append(f"config.yml no es YAML valido: {e}")
# Frigate aborta con KeyError si le falta una variable que usa el config.
for v in sorted(set(re.findall(r"{(FRIGATE_[A-Z0-9_]+)}", texto)) - set(entorno)):
    fallos.append(f"config.yml usa {v}, que el Compose no pasa al contenedor")

for f in fallos:
    print("MAL", f)
print("deploy/ correcto" if not fallos else f"{len(fallos)} errores")
sys.exit(bool(fallos))
