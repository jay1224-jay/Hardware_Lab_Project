
import re
import argparse
from pathlib import Path
from PIL import Image


def read_coe(filename):
    """Read RGB444 pixel values from a COE file."""
    content = Path(filename).read_text()

    match = re.search(
        r"memory_initialization_vector\s*=\s*(.*?);",
        content,
        re.IGNORECASE | re.DOTALL
    )

    if not match:
        raise ValueError("Invalid COE file: initialization vector not found")

    values = re.findall(r"[0-9A-Fa-f]+", match.group(1))

    pixels = []
    for value in values:
        color = int(value, 16)

        if color > 0xFFF:
            raise ValueError(
                f"Color {value} exceeds RGB444 (12-bit) format"
            )

        # RGB444 -> RGB888
        r = ((color >> 8) & 0xF) * 17
        g = ((color >> 4) & 0xF) * 17
        b = (color & 0xF) * 17

        pixels.append((r, g, b))

    return pixels


def write_coe(filename, values, radix=16):
    """Write values into a Vivado-compatible COE file."""
    with open(filename, "w") as f:
        f.write(f"memory_initialization_radix={radix};\n")
        f.write("memory_initialization_vector=\n")

        for i, value in enumerate(values):
            ending = ";" if i == len(values) - 1 else ","
            f.write(f"{value:X}{ending}\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", help="Original RGB444 COE file")
    parser.add_argument("--width", type=int, default=640)
    parser.add_argument("--height", type=int, default=480)
    parser.add_argument("--prefix", default="background")

    args = parser.parse_args()

    # Read original pixels
    pixels = read_coe(args.input)

    expected = args.width * args.height
    if len(pixels) != expected:
        raise ValueError(
            f"Expected {expected} pixels, but found {len(pixels)}. "
            "Check image dimensions."
        )

    # Build image
    image = Image.new("RGB", (args.width, args.height))
    image.putdata(pixels)

    # Quantize to 8 colors using median cut
    quantized = image.quantize(
        colors=8,
        method=Image.Quantize.MEDIANCUT,
        dither=Image.Dither.NONE
    )

    # Extract 3-bit palette indices (0-7)
    indices = list(quantized.getdata())

    # Extract 8 RGB888 palette entries
    raw_palette = quantized.getpalette()[:8 * 3]

    # Convert RGB888 palette to RGB444
    palette = []

    for i in range(8):
        r = raw_palette[i * 3]
        g = raw_palette[i * 3 + 1]
        b = raw_palette[i * 3 + 2]

        r4 = round(r / 17)
        g4 = round(g / 17)
        b4 = round(b / 17)

        rgb444 = (r4 << 8) | (g4 << 4) | b4
        palette.append(rgb444)

    # Write indexed image COE (3 bits per pixel)
    index_file = f"{args.prefix}_index.coe"
    write_coe(index_file, indices)

    # Write palette COE (12 bits per entry)
    palette_file = f"{args.prefix}_palette.coe"
    write_coe(palette_file, palette)

    # Save preview image
    preview = Image.new("RGB", (args.width, args.height))
    preview.putdata([
        (
            ((palette[idx] >> 8) & 0xF) * 17,
            ((palette[idx] >> 4) & 0xF) * 17,
            (palette[idx] & 0xF) * 17
        )
        for idx in indices
    ])

    preview.save(f"{args.prefix}_preview.png")

    print("Conversion complete!")
    print(f"Original colors: {len(set(pixels))}")
    print(f"Palette colors:  {len(set(palette))}")
    print(f"Index COE:      {index_file}")
    print(f"Palette COE:    {palette_file}")
    print(f"Preview:        {args.prefix}_preview.png")


if __name__ == "__main__":
    main()
