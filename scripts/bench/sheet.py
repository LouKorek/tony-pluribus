# contact sheets: several phone screens side by side, each cut to its first part, to look at many screens at once
import sys, glob, os
from PIL import Image, ImageDraw
src, size, per, cut = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
names = sys.argv[5].split(',') if len(sys.argv) > 5 and sys.argv[5] else None
files = sorted(glob.glob(f'{src}/*.{size}.png'))
if names: files = [f for f in files if any(n in os.path.basename(f) for n in names)]
os.makedirs(f'{src}/sheets', exist_ok=True)
for i in range(0, len(files), per):
    ims = []
    for f in files[i:i+per]:
        im = Image.open(f).convert('RGB'); im = im.crop((0, 0, im.width, min(im.height, cut)))
        ims.append((os.path.basename(f).replace(f'.{size}.png', ''), im, Image.open(f).height))
    w = sum(im.width for _, im, _ in ims) + 12 * (len(ims) + 1); h = max(im.height for _, im, _ in ims) + 40
    sheet = Image.new('RGB', (w, h), (90, 90, 90)); d = ImageDraw.Draw(sheet); x = 12
    for name, im, full in ims:
        d.text((x, 6), f'{name}  (full height {full})', fill=(255, 255, 255)); sheet.paste(im, (x, 28)); x += im.width + 12
    out = f'{src}/sheets/{size}-{i//per+1:02d}.png'; sheet.save(out); print(out, sheet.size)
