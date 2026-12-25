"""Складывает готовые кадры render.py в App/Nature. Запуск: python pack.py <папка с кадрами> <папка с картами, PLAN=1>. Нужен Pillow."""
import glob, json, os, sys
from PIL import Image, ImageFilter
from concurrent.futures import ThreadPoolExecutor
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "App", "Nature")
os.makedirs(out, exist_ok=True)
# focus: главное по горизонтали; water: доля кадра снизу, где колышется вода; effect: см. effects() в scenes.txt
SET = {"animals-1": (.51, 0, 5), "animals-2": (.61, 0, 0), "animals-3": (.63, 0, 3), "aurora-1": (.58, 0, 1), "aurora-2": (.4, 0, 1),
       "beach-1": (.22, 0, 0), "beach-2": (.72, 0, 0), "beach-3": (.8, 0, 0), "doves-1": (.5, .30, 6), "doves-2": (.5, .32, 6),
       "forest-1": (.5, .08, 4), "forest-2": (.6, .22, 7), "forest-3": (.6, .08, 4), "forest-4": (.62, .22, 5), "roads-1": (.88, 0, 0), "roads-2": (.86, 0, 0),
       "sea-1": (.5, .44, 0), "sea-2": (.55, .28, 0), "sea-3": (.5, .36, 0), "sea-4": (.6, .36, 3), "ski-1": (.64, 0, 1), "ski-2": (.46, 0, 1),
       "snow-1": (.35, 0, 1), "snow-2": (.25, 0, 0), "snow-3": (.55, .32, 0), "snow-4": (.3, 0, 1), "sunset-1": (.55, .42, 0), "sunset-2": (.6, 0, 0), "sunset-3": (.6, .36, 0)}
if __name__ == "__main__":
  for f in glob.glob(out + "/*.webp") + glob.glob(out + "/*.png"): os.remove(f)
def crisp(i):
    """Местный контраст, затем резкость мелких деталей: на экране iPhone одна точка картины – одна точка экрана."""
    return i.filter(ImageFilter.UnsharpMask(45, 22, 0)).filter(ImageFilter.UnsharpMask(2.2, 70, 1)).filter(ImageFilter.UnsharpMask(0.8, 60, 2))
def plan(n):
    """r близость, g вода, b небо. Границы глубины расширены и сглажены, иначе при сдвиге планов обрезаются верхушки деревьев."""
    near, sea, sky = Image.open(f"{sys.argv[2]}/{n}.png").convert("RGB").split()
    drawn = sky.point(lambda v: 255 if 100 < v < 156 else 0)  # пальмы, птицы и звери поверх пейзажа
    near.paste(140, mask=drawn); sea.paste(0, mask=drawn); sky.paste(0, mask=drawn)
    small = lambda i: i.resize((800, 600), Image.BOX)
    near = small(near.filter(ImageFilter.MaxFilter(9))).filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.GaussianBlur(5))
    sky = small(sky.filter(ImageFilter.MinFilter(5))).filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(1))
    return Image.merge("RGB", (near, small(sea), sky))
def one(n):
    plan(n).save(f"{out}/{n}-plan.png", optimize=True)
    crisp(Image.open(f"{sys.argv[1]}/{n}.png").convert("RGB")).save(f"{out}/{n}.webp", "WEBP", quality=75, method=5)
if __name__ == "__main__":
  with ThreadPoolExecutor(4) as pool: list(pool.map(one, SET))
  rows = [dict(file=n + ".webp", theme=n[:-2], focus=f, water=0, effect=e) for n, (f, w, e) in SET.items()]
  json.dump(rows, open(out + "/scenes.json", "w", encoding="utf8", newline="\n"), indent=1)
  print(len(rows), "картин", round(sum(os.path.getsize(f"{out}/{r['file']}") for r in rows) / 1e6, 1), "МБ")
