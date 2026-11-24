"""Assemble docs/assets/kanban.gif from the frames written by e2e/shots.mjs."""

import glob
from PIL import Image

FILES = sorted(glob.glob('/tmp/moonstage-frames/f*.png'))
if not FILES:
    raise SystemExit('no frames: run node e2e/shots.mjs first')

frames = []
for path in FILES:
    image = Image.open(path).convert('RGB')
    width = 600
    height = round(image.height * width / image.width)
    frames.append(image.resize((width, height), Image.LANCZOS))

frames[0].save(
    'docs/assets/kanban.gif',
    save_all=True,
    append_images=frames[1:],
    duration=110,
    loop=0,
    optimize=True,
    colors=128,
)
print(f'{len(frames)} frames -> docs/assets/kanban.gif')
