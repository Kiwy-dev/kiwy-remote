"""Prepare one platform release. No GitHub writes without --draft."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
REPO = "Kiwy-dev/kiwy-remote"
PACKAGES = {
    "windows": ("Windows", "KiwyRemote-Setup-x64.exe"),
    "android": ("Android", "Kiwy-Remote-Android-arm64.apk"),
    "macos": ("macOS", "KiwyRemote-macOS-arm64.dmg"),
}


def version(platform):
    if platform == "windows":
        return ET.parse(ROOT / "windows/KiwyRemote/KiwyRemote.csproj").findtext(".//Version")
    if platform == "android":
        manifest = ET.parse(ROOT / "android/AndroidManifest.xml")
        return manifest.getroot().attrib["{http://schemas.android.com/apk/res/android}versionName"]
    with (ROOT / "macos/Packaging/Info.plist").open("rb") as stream:
        return plistlib.load(stream)["CFBundleShortVersionString"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=PACKAGES)
    parser.add_argument("package", type=Path, nargs="?")
    parser.add_argument("--draft", action="store_true", help="Create a draft on GitHub for the current pushed commit")
    parser.add_argument("--preview", type=int, help="Preview number")
    args = parser.parse_args()
    number = version(args.platform)
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", number):
        parser.error("Invalid version")
    label, name = PACKAGES[args.platform]
    tag = f"{args.platform}-v{number}"
    if args.preview is not None:
        if args.preview < 1:
            parser.error("Preview number must be positive")
        tag += f"-preview.{args.preview}"
    title = f"Kiwy Remote · {label} {number}"
    print(tag, title, name, sep="\n")
    if args.package:
        path = args.package.resolve(strict=True)
        if path.name != name or not path.is_file() or not path.stat().st_size:
            parser.error(f"Expected {name}")
        with path.open("rb") as stream:
            print(hashlib.file_digest(stream, "sha256").hexdigest())
    if not args.draft:
        return
    if not args.package:
        parser.error("A package is required for a draft")
    def git(*cmd):
        return subprocess.check_output(["git", *cmd], cwd=ROOT, text=True).strip()
    if git("status", "--porcelain"):
        parser.error("Use a clean checkout for a draft")
    commit = git("rev-parse", "HEAD")
    subprocess.run(["gh", "api", f"repos/{REPO}/commits/{commit}", "--silent"], check=True)
    cmd = ["gh", "release", "create", tag, str(path), "--repo", REPO, "--target", commit,
           "--title", title, "--generate-notes", "--draft", "--latest=false"]
    if args.preview:
        cmd.append("--prerelease")
    subprocess.run(cmd, check=True)


if __name__ == "__main__":
    main()
