#!/usr/bin/env python3
"""Descarga la música de la biblioteca base (assets/base/musica.json) y la
deja en assets/base/musica/<situación>/<pista>.mp3, recomprimida a 96 kbps
para que el APK no crezca demasiado.

Todas las pistas son de Kevin MacLeod (incompetech.com) con licencia
Creative Commons Atribución 4.0: la app enseña los créditos en Ajustes ›
Biblioteca base. Lo ejecuta el workflow `musica-base.yml` (hace falta
ffmpeg); el resultado se guarda en el repositorio.
"""

import json
import os
import subprocess
import sys
import time
import urllib.request

RAIZ = os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'base')


def main():
    catalogo = json.load(open(os.path.join(RAIZ, 'musica.json'), encoding='utf-8'))
    fallos = []
    for t in catalogo['pistas']:
        destino = os.path.join(RAIZ, 'musica', t['fichero'])
        if os.path.exists(destino):
            continue
        os.makedirs(os.path.dirname(destino), exist_ok=True)
        tmp = destino + '.orig'
        print(f"{t['situacion']}: {t['titulo']}", flush=True)
        for i in range(5):
            try:
                req = urllib.request.Request(t['fuente'], headers={'User-Agent': 'Mozilla/5.0'})
                with urllib.request.urlopen(req, timeout=120) as r, open(tmp, 'wb') as f:
                    f.write(r.read())
                break
            except Exception as e:  # noqa: BLE001
                print(f'  reintento {i + 1}: {e}', file=sys.stderr)
                time.sleep(5 * (i + 1))
        else:
            fallos.append(t['titulo'])
            continue
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', tmp, '-map_metadata', '-1', '-vn',
                        '-ac', '2', '-ar', '44100', '-b:a', '96k',
                        '-metadata', f"title={t['titulo']}", '-metadata', f"artist={t['autor']}",
                        '-metadata', f"comment={t['licencia']} - incompetech.com", destino], check=True)
        os.remove(tmp)
        print(f'  {os.path.getsize(destino) // 1024} KB', flush=True)
    if fallos:
        raise SystemExit('No se pudieron descargar: ' + ', '.join(fallos))


if __name__ == '__main__':
    main()
