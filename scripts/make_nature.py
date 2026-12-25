"""Готовит снимки природы для заставок: уменьшает оригиналы с Викисклада и пишет App/Nature/photos.json.
Запуск: python scripts/make_nature.py <выбор.json> <папка с оригиналами>. Нужен Pillow."""
import json, os, re, sys
from PIL import Image, ImageOps

picks = json.load(open(sys.argv[1], encoding="utf8"))
source, out = sys.argv[2], os.path.join(os.path.dirname(__file__), "..", "App", "Nature")
counts, rows = {}, []
for p in picks:
    n = counts[p["theme"]] = counts.get(p["theme"], 0) + 1
    name = f'{p["theme"]}-{n:02d}.jpg'
    image = ImageOps.exif_transpose(Image.open(os.path.join(source, p["key"]))).convert("RGB")
    # На iPhone снимок занимает всю высоту экрана, поэтому важна короткая сторона.
    k = min(1, 1500 / min(image.size))
    image = image.resize((round(image.width * k), round(image.height * k)), Image.LANCZOS)
    image.save(os.path.join(out, name), quality=82, optimize=True, progressive=True)
    title = re.sub(r"\.(jpe?g|png|tiff?)$", "", p["title"], flags=re.I).replace("_", " ")
    rows.append(dict(file=name, theme=p["theme"], focus=p["focus"], water=p["water"], effect=p["effect"],
                     title=title, author=p["author"], license=p["license"], page=p["page"]))
json.dump(rows, open(os.path.join(out, "photos.json"), "w", encoding="utf8", newline="\n"), ensure_ascii=False, indent=1)
print(len(rows), "снимков", counts, round(sum(os.path.getsize(os.path.join(out, r["file"])) for r in rows) / 1e6), "МБ")
