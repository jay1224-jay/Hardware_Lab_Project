
from collections import Counter
import re

def analyze_coe(filename):
    with open(filename, "r") as f:
        content = f.read()

    # Extract initialization data after memory_initialization_vector=
    match = re.search(
        r"memory_initialization_vector\s*=\s*(.*?);",
        content,
        re.IGNORECASE | re.DOTALL
    )

    if not match:
        raise ValueError("Invalid COE file: initialization vector not found")

    data = match.group(1)

    # Extract hexadecimal color codes
    colors = re.findall(r"\b[0-9A-Fa-f]+\b", data)

    # Count occurrences
    counter = Counter(color.upper() for color in colors)

    total_pixels = sum(counter.values())
    unique_colors = len(counter)

    print(f"Total pixels: {total_pixels:,}")
    print(f"Different colors: {unique_colors:,}")
    print("-" * 45)

    print(f"{'Color':<12}{'Frequency':<15}{'Percentage'}")
    print("-" * 45)

    for color, count in counter.most_common():
        percentage = count / total_pixels * 100
        print(f"{color:<12}{count:<15,}{percentage:.4f}%")

    print("-" * 45)

    # Estimate colors needed for different coverage levels
    print("\nPalette coverage analysis:")

    for target in [90, 95, 98, 99, 99.5, 100]:
        accumulated = 0
        needed = 0

        for count in counter.most_common():
            accumulated += count[1]
            needed += 1

            if accumulated / total_pixels * 100 >= target:
                break

        print(
            f"{target:5.1f}% coverage: "
            f"{needed:5d} colors"
        )


if __name__ == "__main__":
    analyze_coe("bat_ui.coe")
