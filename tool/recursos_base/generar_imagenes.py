#!/usr/bin/env python3
"""Genera las imágenes de la biblioteca base (fondos de escena, retratos y
figuras de cuerpo entero de PNJ) con stable-diffusion.cpp y Z-Image Turbo.

Z-Image Turbo es Apache 2.0: las imágenes que produce se pueden incluir en
la app sin restricciones. Lo ejecuta el workflow
`.github/workflows/recursos-base.yml` en varios trozos en paralelo:

    python tool/recursos_base/generar_imagenes.py --sd sd-cli --modelos modelos \
        --salida salida --trozo 0 --trozos 10

Deja `salida/<carpeta>/<id>.jpg`. Con --lista sólo enseña qué generaría.
El catálogo (ids) tiene que coincidir con `lib/core/base_library.dart`
(lo comprueba test/base_library_test.dart).
"""

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
import zlib

ESTILO = ('fantasy role-playing game illustration, detailed digital painting, painterly brushwork, '
          'rich colors, dramatic cinematic lighting, high quality')

# ------------------------------------------------------------------ escenas
# id → descripción (los ids son los de lib/core/scenes.dart)
ESCENAS = {
    'mazmorra': 'a dark medieval dungeon corridor with stone walls, iron cell doors, chains, flickering torches and puddles on the floor',
    'cripta': 'an ancient underground crypt with stone sarcophagi, carved skulls, cobwebs and pale candlelight',
    'cueva': 'a vast natural cave with stalactites, glowing crystals and an underground stream, mysterious light',
    'castillo': 'a grand medieval castle on a hill with tall towers, banners and high walls at golden hour',
    'ciudad': 'a bustling medieval fantasy town square with timber-framed houses, market stalls and a stone fountain, daytime',
    'taberna': 'the warm interior of a cozy medieval tavern with wooden beams, a roaring fireplace, barrels, tables and mugs of ale',
    'templo': 'the interior of a majestic ancient temple with tall columns, stained glass, an altar and rays of light',
    'bosque': 'a deep enchanted forest with huge old trees, moss, ferns and sunbeams through the mist',
    'montana': 'a rugged mountain pass with snowy peaks, a narrow path along cliffs and clouds below',
    'mar': 'a rocky coast with a wooden pier and a sailing ship on a stormy sea at dusk',
    'pantano': 'a gloomy swamp with twisted dead trees, murky water, fog and will-o-wisps',
    'desierto': 'a vast desert with golden dunes, ancient half-buried ruins and a blazing sun',
    'ruinas': 'overgrown ancient ruins with broken columns and crumbling arches covered in vines',
    'camino': 'a winding dirt road through green rolling hills and fields with a distant village, sunny day',
}

# ---------------------------------------------------------------- arquetipos
# id → (descripción masculina, descripción femenina). None = un solo modelo.
ARQUETIPOS = {
    'guerrero': ('a battle-hardened male warrior with a scarred face, steel armor, sword and shield',
                 'a battle-hardened female warrior with braided hair, steel armor, sword and shield'),
    'mago': ('a male wizard with a long beard, starry blue robes, a pointed hat and a glowing staff',
             'a female sorceress with long hair, elegant arcane robes and a glowing staff'),
    'posadero': ('a jovial plump male innkeeper with an apron, a mustache, holding a tankard of ale',
                 'a cheerful female innkeeper with an apron and rolled sleeves, holding a tankard of ale'),
    'noble': ('a proud male nobleman in rich velvet clothes with gold embroidery, a fur cloak and a signet ring',
              'an elegant noblewoman in a rich silk gown with jewels and a small tiara'),
    'clerigo': ('a male priest in white and gold vestments with a holy symbol pendant',
                'a female priestess in white and gold vestments with a holy symbol pendant'),
    'picaro': ('a sly male rogue in a dark hooded leather outfit with daggers at his belt',
               'a sly female rogue in a dark hooded leather outfit with daggers at her belt'),
    'mercader': ('a shrewd male merchant with a turban-like hat, colorful fine clothes and a coin purse',
                 'a shrewd female merchant in colorful fine clothes with a coin purse and a ledger'),
    'campesino': ('a humble male peasant farmer in simple linen clothes and a straw hat, holding a pitchfork',
                  'a humble female peasant in a simple linen dress and headscarf, holding a basket of bread'),
    'bardo': ('a charming male bard with a feathered cap, colorful doublet and a lute',
              'a charming female bard with a feathered cap, colorful dress and a lute'),
    'cazador': ('a male ranger in a green hooded cloak with a longbow and a quiver of arrows',
                'a female ranger in a green hooded cloak with a longbow and a quiver of arrows'),
    'anciano': ('a wise old man with a long white beard, simple grey robes and a walking stick',
                'a wise old woman with long white hair, simple grey robes and a walking stick'),
    'brujo': ('a mysterious male warlock of the woods in ragged dark robes with herbs, bones and charms',
              'a mysterious witch in ragged dark robes with herbs, bones, charms and a crooked hat'),
    'guardia': ('a male city guard in a chainmail tunic and a helmet, holding a halberd',
                'a female city guard in a chainmail tunic and a helmet, holding a halberd'),
    'herrero': ('a burly male blacksmith with a leather apron, soot-covered arms and a hammer',
                'a strong female blacksmith with a leather apron, soot-covered arms and a hammer'),
    'marinero': ('a weathered old male sailor with a short grey beard, a knitted wool cap, a striped shirt, a coil of rope and a cutlass',
                 'a weathered female pirate captain with a tricorn hat, a cutlass and a long coat'),
    'nigromante': ('a sinister male necromancer in black robes with a skull staff and pale skin',
                   'a sinister female necromancer in black robes with a skull staff and pale skin'),
    'enano': ('a stout male dwarf with a huge braided red beard, heavy armor and a war axe',
              'a stout female dwarf with braided hair, heavy armor and a war hammer'),
    'elfo': ('a graceful male elf with long silver hair, pointed ears and elegant green and silver clothes',
             'a graceful female elf with long golden hair, pointed ears and elegant green and silver clothes'),
    'nino': ('a young peasant boy about ten years old in simple ragged clothes',
             'a young peasant girl about ten years old in a simple ragged dress'),
    'druida': ('a male druid with antlers on his hood, robes of leaves and a wooden staff',
               'a female druid with a crown of leaves, robes of moss and a wooden staff'),
    'mendigo': ('a thin male beggar in torn dirty rags with a wooden bowl',
                'a thin female beggar in torn dirty rags with a shawl and a wooden bowl'),
    'viajero': ('a male traveler in a weathered brown hooded cloak with a backpack',
                'a female traveler in a weathered brown hooded cloak with a backpack'),
    'orco': ('a fearsome green-skinned orc warrior with tusks, crude armor and a cleaver', None),
    'goblin': ('a small sneaky goblin with green skin, big ears, sharp teeth and a rusty dagger', None),
    'esqueleto': ('an undead skeleton warrior with glowing eyes, rusty armor and a notched sword', None),
    'zombi': ('a rotting zombie with torn clothes, grey skin and outstretched arms', None),
    'vampiro': ('a pale aristocratic vampire with red eyes, fangs and a high-collared black cape', None),
    'demonio': ('a menacing red demon with horns, bat wings and burning eyes', None),
    'licantropo': ('a snarling werewolf with grey fur, claws and torn clothes', None),
    'troll': ('a huge hulking troll with grey-green warty skin, a club and a dim expression', None),
    'fantasma': ('a translucent glowing ghost of a woman in a tattered dress, ethereal blue light', None),
    'dragon': ('a majestic red dragon with scales, horns, spread wings and smoke from its nostrils', None),
}

# Huella del prompt de cada imagen ya generada: al cambiar el catálogo sólo
# se vuelven a dibujar las que cambian (o faltan).
REGISTRO = os.path.join(os.path.dirname(__file__), 'prompts.json')
ASSETS = os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'base', 'imagenes')


def huella(t):
    return hashlib.sha1(json.dumps(t).encode()).hexdigest()[:12]


def registrar():
    """Apunta la huella de cada imagen que ya está en assets."""
    reg = {}
    for t in trabajos():
        if os.path.exists(os.path.join(ASSETS, t[0], f'{t[1]}.jpg')):
            reg[f'{t[0]}/{t[1]}'] = huella(t)
    with open(REGISTRO, 'w', encoding='utf-8') as f:
        json.dump(reg, f, indent=1, sort_keys=True)
    print(len(reg), 'imágenes registradas')


def pendientes():
    try:
        reg = json.load(open(REGISTRO, encoding='utf-8'))
    except FileNotFoundError:
        reg = {}
    return [t for t in trabajos()
            if reg.get(f'{t[0]}/{t[1]}') != huella(t) or not os.path.exists(os.path.join(ASSETS, t[0], f'{t[1]}.jpg'))]


RETRATO = (512, 512)
CUERPO = (512, 768)
ESCENA = (1024, 576)


def trabajos():
    """Lista de (carpeta, id, prompt, ancho, alto)."""
    out = []
    for i, d in ESCENAS.items():
        out.append(('escenas', i, f'{d}, wide establishing shot, no people, {ESTILO}', *ESCENA))
    for i, (m, f) in ARQUETIPOS.items():
        variantes = [('_m', m), ('_f', f)] if f else [('', m)]
        for sufijo, desc in variantes:
            pid = i + sufijo
            out.append(('retratos', pid,
                        f'head and shoulders portrait of {desc}, looking at the viewer, face in focus, dark moody background, {ESTILO}',
                        *RETRATO))
            out.append(('cuerpo', pid,
                        f'full body shot of {desc}, standing, the whole figure visible from head to feet, centered, '
                        f'plain dark grey background, {ESTILO}',
                        *CUERPO))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--sd', help='ruta de sd-cli')
    ap.add_argument('--modelos', help='carpeta con z_image_turbo-Q4_K.gguf, Qwen3-4B…gguf y ae.safetensors')
    ap.add_argument('--salida', default='salida')
    ap.add_argument('--trozo', type=int, default=0)
    ap.add_argument('--trozos', type=int, default=1)
    ap.add_argument('--solo', default='', help='ids separados por comas (para pruebas)')
    ap.add_argument('--pasos', type=int, default=8)
    ap.add_argument('--lista', action='store_true')
    ap.add_argument('--registrar', action='store_true', help='apunta las huellas de lo que hay en assets')
    ap.add_argument('--todas', action='store_true', help='rehace también las que no han cambiado')
    args = ap.parse_args()

    if args.registrar:
        registrar()
        return
    todo = trabajos() if args.todas else pendientes()
    if args.solo:
        ids = set(args.solo.split(','))
        todo = [t for t in trabajos() if t[1] in ids]
    mio = [t for n, t in enumerate(todo) if n % args.trozos == args.trozo]
    if args.lista:
        print(json.dumps([t[:2] for t in mio]))
        print(len(mio), 'imágenes', file=sys.stderr)
        return

    from PIL import Image  # noqa: PLC0415

    m = args.modelos
    for carpeta, pid, prompt, w, h in mio:
        os.makedirs(os.path.join(args.salida, carpeta), exist_ok=True)
        png = os.path.join(args.salida, f'{carpeta}-{pid}.png')
        jpg = os.path.join(args.salida, carpeta, f'{pid}.jpg')
        # Semilla fija por personaje: su retrato y su cuerpo entero salen de la misma.
        seed = zlib.crc32(pid.encode()) & 0x7fffffff
        cmd = [args.sd,
               '--diffusion-model', os.path.join(m, 'z_image_turbo-Q4_K.gguf'),
               '--llm', os.path.join(m, 'Qwen3-4B-Instruct-2507-Q4_K_M.gguf'),
               '--vae', os.path.join(m, 'ae.safetensors'),
               '-p', prompt, '-W', str(w), '-H', str(h), '--steps', str(args.pasos), '--cfg-scale', '1.0',
               '-s', str(seed), '-t', str(os.cpu_count() or 4), '-o', png]
        t0 = time.time()
        print(f'→ {carpeta}/{pid} ({w}x{h})', flush=True)
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode != 0 or not os.path.exists(png):
            print(r.stdout[-3000:], r.stderr[-3000:], file=sys.stderr)
            raise SystemExit(f'falló {carpeta}/{pid}')
        Image.open(png).convert('RGB').save(jpg, 'JPEG', quality=86, optimize=True, progressive=True)
        os.remove(png)
        print(f'  {time.time() - t0:.0f} s, {os.path.getsize(jpg) // 1024} KB', flush=True)


if __name__ == '__main__':
    main()
