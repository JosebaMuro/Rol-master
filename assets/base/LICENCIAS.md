# Biblioteca base: procedencia y licencias

La app trae estos recursos de serie (ver `lib/core/base_library.dart`).
La propia app enseña los créditos en **Ajustes › Biblioteca base › Créditos y licencias**.

## Imágenes (`imagenes/`)

- `escenas/<tipo>.jpg`: un fondo para cada tipo de escena de `lib/core/scenes.dart` (1024×576).
- `retratos/<arquetipo>.jpg` (512×512) y `cuerpo/<arquetipo>.jpg` (512×768): arquetipos de PNJ,
  con sufijo `_m`/`_f` (hombre/mujer) salvo las criaturas.

Las dibujó para esta app el modelo **Z-Image Turbo** (Tongyi-MAI, licencia **Apache 2.0**) con
stable-diffusion.cpp, mediante `tool/recursos_base/generar_imagenes.py` y el workflow
`.github/workflows/recursos-base.yml`. No reproducen obras de terceros; se pueden usar,
modificar y redistribuir libremente con la app.

## Música (`musica/`)

Todas las pistas son de **Kevin MacLeod** (incompetech.com) y se distribuyen con licencia
**Creative Commons Atribución 4.0** (https://creativecommons.org/licenses/by/4.0/).
Se han recomprimido a MP3 de 96 kbps (`tool/recursos_base/descargar_musica.py`) sin otros cambios.

Atribución: «Título» Kevin MacLeod (incompetech.com). Licensed under Creative Commons: By Attribution 4.0 License.

| Situación | Título | Autor | Licencia | Fuente |
|---|---|---|---|---|
| Exploración | Teller of the Tales | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Teller%20of%20the%20Tales.mp3 |
| Exploración | Skye Cuillin | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Skye%20Cuillin.mp3 |
| Combate | Five Armies | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Five%20Armies.mp3 |
| Combate | Rynos Theme | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Rynos%20Theme.mp3 |
| Jefe final | Volatile Reaction | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Volatile%20Reaction.mp3 |
| Jefe final | Clash Defiant | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Clash%20Defiant.mp3 |
| Taberna | The Britons | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/The%20Britons.mp3 |
| Taberna | Master of the Feast | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Master%20of%20the%20Feast.mp3 |
| Ciudad | Thatched Villagers | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Thatched%20Villagers.mp3 |
| Ciudad | Village Consort | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Village%20Consort.mp3 |
| Viaje | Lord of the Land | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Lord%20of%20the%20Land.mp3 |
| Viaje | Celtic Impulse | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Celtic%20Impulse.mp3 |
| Mazmorra | Ossuary 6 - Air | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Ossuary%206%20-%20Air.mp3 |
| Mazmorra | Dark Fog | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Dark%20Fog.mp3 |
| Misterio | Moonlight Hall | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Moonlight%20Hall.mp3 |
| Misterio | Rites | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Rites.mp3 |
| Terror | Unseen Horrors | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Unseen%20Horrors.mp3 |
| Terror | Gathering Darkness | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Gathering%20Darkness.mp3 |
| Tristeza | Sad Trio | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Sad%20Trio.mp3 |
| Tristeza | Heartbreaking | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Heartbreaking.mp3 |
| Victoria | Heroic Age | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Heroic%20Age.mp3 |
| Victoria | Thaxted (Holst) | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Thaxted.mp3 |
| Calma | Midnight Tale | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Midnight%20Tale.mp3 |
| Calma | Dreamer | Kevin MacLeod | CC BY 4.0 | https://incompetech.com/music/royalty-free/mp3-royaltyfree/Dreamer.mp3 |
