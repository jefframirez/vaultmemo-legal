"""Regenerate the universal iOS app icon with Pillow."""

from pathlib import Path

from PIL import Image, ImageDraw


def generate():
    # Draw on a 256-unit grid and supersample the diagonal and curved edges.
    scale = 16
    slate = "#1C2936"
    amber = "#FFAB32"
    image = Image.new("RGB", (256 * scale, 256 * scale), slate)
    draw = ImageDraw.Draw(image)

    def box(*values):
        return tuple(value * scale for value in values)

    # The microphone capsule doubles as a sheet with a folded upper corner.
    draw.polygon([box(91, 40), box(136, 40), box(165, 69),
                  box(165, 122), box(91, 122)], fill=amber)
    draw.pieslice(box(91, 85, 165, 159), 0, 180, fill=amber)
    draw.line([box(134, 40), box(134, 71), box(165, 71)], fill=slate, width=5 * scale)
    for y in (90, 104):
        draw.rounded_rectangle(box(105, y, 126, y + 5), radius=2.5 * scale, fill=slate)

    # Open U-shaped yoke, stem and foot form one continuous silhouette.
    draw.arc(box(65, 61, 191, 187), 0, 180, fill=amber, width=13 * scale)
    for x in (65, 178):
        draw.rounded_rectangle(box(x, 111, x + 13, 128), radius=6.5 * scale, fill=amber)
    draw.rectangle(box(121, 183, 135, 208), fill=amber)
    draw.rounded_rectangle(box(99, 204, 157, 216), radius=6 * scale, fill=amber)

    target = Path(__file__).resolve().parents[1] / "VaultMemo/Assets.xcassets/AppIcon.appiconset/VaultMemo.png"
    image.resize((1024, 1024), Image.Resampling.LANCZOS).save(target, optimize=True)


if __name__ == "__main__":
    generate()
