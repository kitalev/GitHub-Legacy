import argparse
import plistlib
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("style", choices=("legacy", "modern"))
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--bundle-id")
    parser.add_argument("--version")
    args = parser.parse_args()

    info = plistlib.loads(args.source.read_bytes())
    if args.style == "modern":
        iphone_icons = ["Icon-60@2x.png", "Icon-60@3x.png"]
        ipad_icons = ["Icon-76.png", "Icon-76@2x.png"]
        info["CFBundleIconFile"] = iphone_icons[0]
        info["CFBundleIconFiles"] = iphone_icons + ipad_icons
        info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconFiles"] = iphone_icons
        info["CFBundleIcons~ipad"]["CFBundlePrimaryIcon"]["CFBundleIconFiles"] = ipad_icons
    if args.version:
        info["CFBundleShortVersionString"] = args.version
    if args.bundle_id:
        info["CFBundleIdentifier"] = args.bundle_id
        if args.style == "modern":
            info["MinimumOSVersion"] = "7.0"

    args.destination.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY, sort_keys=False))


if __name__ == "__main__":
    main()
