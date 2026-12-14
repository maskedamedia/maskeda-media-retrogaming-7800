#!/usr/bin/env python3
import sys


def read_ppm(path: str):
    with open(path, "rb") as fh:
        magic = fh.readline().strip()
        if magic != b"P6":
            raise ValueError(f"{path}: expected P6 PPM")

        def next_token():
            while True:
                line = fh.readline()
                if not line:
                    raise ValueError(f"{path}: unexpected EOF")
                stripped = line.strip()
                if stripped.startswith(b"#") or not stripped:
                    continue
                return stripped

        width, height = map(int, next_token().split())
        max_value = int(next_token())
        if max_value != 255:
            raise ValueError(f"{path}: unsupported max value {max_value}")
        pixels = fh.read()
        expected = width * height * 3
        if len(pixels) != expected:
            raise ValueError(f"{path}: expected {expected} bytes, found {len(pixels)}")
        return width, height, pixels


def main():
    if len(sys.argv) != 3:
        print("usage: frame-diff.py before.ppm after.ppm", file=sys.stderr)
        return 2

    before = read_ppm(sys.argv[1])
    after = read_ppm(sys.argv[2])
    if before[:2] != after[:2]:
        raise ValueError("frame sizes differ")

    width, height = before[:2]
    changed = 0
    min_x, min_y = width, height
    max_x, max_y = -1, -1
    before_pixels = before[2]
    after_pixels = after[2]

    for index in range(0, len(before_pixels), 3):
        if before_pixels[index : index + 3] == after_pixels[index : index + 3]:
            continue
        pixel_index = index // 3
        x = pixel_index % width
        y = pixel_index // width
        changed += 1
        min_x = min(min_x, x)
        min_y = min(min_y, y)
        max_x = max(max_x, x)
        max_y = max(max_y, y)

    print(f"changed_pixels={changed}")
    if changed:
        print(f"bbox={min_x},{min_y} -> {max_x},{max_y}")
        percent = (changed / (width * height)) * 100.0
        print(f"changed_percent={percent:.4f}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
