#!/usr/bin/env python3
"""Regenera Sources/BovedaCore/RelatedSitesData.swift: webs que comparten cuenta (microsoft.com y live.com…).

Uso: python3 scripts/update-related-sites.py [ruta a shared-credentials.json] [ruta a su LICENSE.md]
Sin ruta descarga la lista de Apple (https://github.com/apple/password-manager-resources, licencia MIT)
y le añade los grupos grandes que esa lista no trae (MANUAL, abajo).
"""
import json
import sys
import urllib.request
from pathlib import Path

URL = "https://raw.githubusercontent.com/apple/password-manager-resources/main/quirks/shared-credentials.json"
LICENSE_URL = "https://raw.githubusercontent.com/apple/password-manager-resources/main/LICENSE.md"

# Grupos que no están en la lista de Apple. Solo cuentas que de verdad son la misma en todas sus webs.
MANUAL = [
    ["bing.com", "hotmail.com", "live.com", "microsoft.com", "microsoftonline.com", "msn.com", "office.com",
     "office365.com", "onedrive.com", "outlook.com", "skype.com", "xbox.com"],
    ["gmail.com", "google.com", "google.co.uk", "google.com.br", "google.com.mx", "google.de", "google.es",
     "google.fr", "google.it", "youtube.com"],
    ["amazon.ca", "amazon.co.jp", "amazon.co.uk", "amazon.com", "amazon.com.au", "amazon.com.br", "amazon.com.mx",
     "amazon.de", "amazon.es", "amazon.fr", "amazon.in", "amazon.it", "amazon.nl", "amazon.pl", "amazon.se"],
    ["apple.com", "icloud.com"],
]

if len(sys.argv) > 1:
    data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
else:
    data = json.loads(urllib.request.urlopen(URL).read().decode("utf-8"))
if len(sys.argv) > 2:
    license_text = Path(sys.argv[2]).read_text(encoding="utf-8")
else:
    license_text = urllib.request.urlopen(LICENSE_URL).read().decode("utf-8")
# La licencia MIT pide copiar su aviso con los datos: va entero en la cabecera del archivo generado.
notice = "".join(f"// {line}".rstrip() + "\n" for line in license_text.strip().splitlines())

shared = [sorted(set(group)) for group in MANUAL]
directed = []
for item in data:
    if "shared" in item:
        shared.append(sorted(set(item["shared"])))
    elif "from" in item and "to" in item:
        directed.append((sorted(set(item["from"])), sorted(set(item["to"]))))

def line(domains):
    return "[" + ", ".join(json.dumps(d) for d in domains) + "]"

out = Path(__file__).resolve().parent.parent / "Sources/BovedaCore/RelatedSitesData.swift"
out.write_text(
    "// Generado por scripts/update-related-sites.py a partir de la lista de Apple\n"
    "// (https://github.com/apple/password-manager-resources, licencia MIT) más unos grupos a mano. No editar a mano.\n"
    "//\n// Licencia de la lista de Apple:\n//\n" + notice + "\n"
    "enum RelatedSitesData {\n"
    "    /// Webs que comparten cuenta entre sí.\n"
    "    static let shared: [[String]] = [\n"
    + "".join(f"        {line(g)},\n" for g in shared)
    + "    ]\n\n"
    "    /// Las cuentas de «from» también valen en «to» (dominios antiguos o absorbidos), no al revés.\n"
    "    static let directed: [(from: [String], to: [String])] = [\n"
    + "".join(f"        ({line(f)}, {line(t)}),\n" for f, t in directed)
    + "    ]\n"
    "}\n",
    encoding="utf-8",
)
print(f"{len(shared)} grupos compartidos, {len(directed)} en un sentido → {out}")
