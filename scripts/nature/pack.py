"""Складывает готовые кадры render.py в App/Nature. Запуск: python pack.py <папка с кадрами>. Нужен Pillow."""
import glob, json, os, sys
from PIL import Image
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "App", "Nature")
os.makedirs(out, exist_ok=True)
# focus: главное по горизонтали; water: доля кадра снизу, где колышется вода; effect: см. effects() в scenes.txt
SET = {"animals-1": (.55, 0, 5), "animals-2": (.45, 0, 0), "animals-3": (.63, 0, 3), "aurora-1": (.58, 0, 1), "aurora-2": (.4, 0, 1),
       "beach-1": (.22, 0, 0), "beach-2": (.72, 0, 0), "beach-3": (.8, 0, 0), "doves-1": (.5, .30, 6), "doves-2": (.5, .32, 6),
       "forest-1": (.5, .08, 4), "forest-2": (.6, .22, 7), "forest-3": (.6, .08, 4), "forest-4": (.62, .22, 5), "roads-1": (.88, 0, 0), "roads-2": (.86, 0, 0),
       "sea-1": (.5, .44, 0), "sea-2": (.55, .28, 0), "sea-3": (.5, .36, 0), "sea-4": (.6, .36, 3), "ski-1": (.64, 0, 1), "ski-2": (.46, 0, 1),
       "snow-1": (.35, 0, 1), "snow-2": (.25, 0, 0), "snow-3": (.55, .32, 0), "snow-4": (.3, 0, 1), "sunset-1": (.55, .42, 0), "sunset-2": (.6, 0, 0), "sunset-3": (.6, .36, 0)}
for f in glob.glob(out + "/*.jpg"): os.remove(f)
rows = []
for n, (focus, water, effect) in SET.items():
    Image.open(f"{sys.argv[1]}/{n}.png").convert("RGB").save(f"{out}/{n}.jpg", quality=80, optimize=True, progressive=True)
    rows.append(dict(file=n + ".jpg", theme=n[:-2], focus=focus, water=water, effect=effect))
json.dump(rows, open(out + "/scenes.json", "w", encoding="utf8", newline="\n"), indent=1)
print(len(rows), "картин", round(sum(os.path.getsize(f"{out}/{r['file']}") for r in rows) / 1e6, 1), "МБ")
