"""Export named XCUITest screenshots even when the runner cannot write SHOTS_DIR."""
import json
import pathlib
import re
import shutil
import subprocess
import sys

LANGUAGES = ("zh-Hans", "en", "zh-Hant", "ja", "de", "it", "fr", "es")
PAGES = ("1-sound-review", "2-room-check", "3-tonight", "4-recording",
         "5-result", "6-factors", "7-share", "8-premium")
expected = {f"store-{language}-{page}" for language in LANGUAGES for page in PAGES}
OPTIONAL = {"flow-result-excluded"}
NAME = re.compile(r"(?<![A-Za-z0-9])(" + "|".join(sorted(expected | OPTIONAL)) + r")(?![A-Za-z0-9])")


def save_named_screenshots(folder):
    manifest = folder / "manifest.json"
    if manifest.is_file():
        for test in json.loads(manifest.read_text(encoding="utf-8")):
            for attachment in test.get("attachments", []):
                if attachment.get("isAssociatedWithFailure"):
                    continue
                match = NAME.search(attachment.get("suggestedHumanReadableName") or "")
                path = folder / pathlib.Path(attachment.get("exportedFileName") or "").name
                if match and path.is_file() and path.suffix.lower() == ".png":
                    target = folder / (match.group(1) + ".png")
                    if path != target:
                        shutil.copy2(path, target)
    return sorted(name for name in expected if not (folder / (name + ".png")).is_file())


def main(result, output):
    folder = pathlib.Path(output)
    folder.mkdir(parents=True, exist_ok=True)
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                    "--output-path", str(folder)], check=True)
    missing = save_named_screenshots(folder)
    if missing:
        sys.exit("缺少商店截图 " + ", ".join(missing))
    print(f"已核对 {len(expected)} 张命名商店截图，输出到 {folder}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
