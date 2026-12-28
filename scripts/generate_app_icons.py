from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

root = Path(__file__).resolve().parents[1] / "LXTsoftScanner" / "Assets.xcassets" / "AppIcon.appiconset"
root.mkdir(parents=True, exist_ok=True)
size = 1024
image = Image.new("RGB", (size, size), "#0D5B47")

# Subtle diagonal background
pixels = image.load()
for y in range(size):
    for x in range(size):
        t = (x + y) / (2 * size)
        pixels[x, y] = (
            int(12 + 5 * t),
            int(78 + 28 * t),
            int(58 + 24 * t),
        )

draw = ImageDraw.Draw(image, "RGBA")
# Soft accent circle
layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
ldraw = ImageDraw.Draw(layer)
ldraw.ellipse((470, -170, 1210, 570), fill=(120, 220, 176, 38))
layer = layer.filter(ImageFilter.GaussianBlur(50))
image = Image.alpha_composite(image.convert("RGBA"), layer).convert("RGB")
draw = ImageDraw.Draw(image, "RGBA")

# Paper
paper = (190, 130, 838, 900)
draw.rounded_rectangle(paper, radius=78, fill=(255, 252, 240, 255))
# Paper shadow
shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
sdraw = ImageDraw.Draw(shadow)
sdraw.rounded_rectangle((206, 150, 854, 920), radius=82, fill=(0, 0, 0, 90))
shadow = shadow.filter(ImageFilter.GaussianBlur(24))
image = Image.alpha_composite(image.convert("RGBA"), shadow).convert("RGB")
draw = ImageDraw.Draw(image, "RGBA")
draw.rounded_rectangle(paper, radius=78, fill=(255, 252, 240, 255))

# Text lines
for i, width in enumerate([440, 500, 390, 465, 330]):
    y = 355 + i * 86
    draw.rounded_rectangle((292, y, 292 + width, y + 20), radius=10, fill=(17, 58, 49, 115))

# Smart scan corner marks
accent = (36, 179, 127, 255)
thick = 28
length = 130
corners = [(215, 195, 1, 1), (813, 195, -1, 1), (215, 835, 1, -1), (813, 835, -1, -1)]
for x, y, dx, dy in corners:
    draw.rounded_rectangle((min(x, x + dx * length), y - thick // 2, max(x, x + dx * length), y + thick // 2), radius=14, fill=accent)
    draw.rounded_rectangle((x - thick // 2, min(y, y + dy * length), x + thick // 2, max(y, y + dy * length)), radius=14, fill=accent)

image.save(root / "AppIcon-1024.png")
for filename in [
    "AppIcon-40.png", "AppIcon-60.png", "AppIcon-58.png", "AppIcon-87.png",
    "AppIcon-80.png", "AppIcon-120.png", "AppIcon-180.png", "AppIcon-1024.png"
]:
    dimension = int(filename.split("-")[1].split(".")[0])
    image.resize((dimension, dimension), Image.Resampling.LANCZOS).save(root / filename, optimize=True)
print("Generated app icon set in", root)
