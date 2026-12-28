from pathlib import Path
import json
import plistlib
import re
import sys

root = Path(__file__).resolve().parents[1]
source = root / "LXTsoftScanner"
errors = []

info = plistlib.loads((source / "Info.plist").read_bytes())
privacy = plistlib.loads((source / "PrivacyInfo.xcprivacy").read_bytes())
assets = json.loads((source / "Assets.xcassets" / "AppIcon.appiconset" / "Contents.json").read_text())
for image in assets["images"]:
    path = source / "Assets.xcassets" / "AppIcon.appiconset" / image["filename"]
    if not path.exists():
        errors.append(f"Missing app icon: {path.name}")

for key in ["NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSFaceIDUsageDescription"]:
    if key not in info:
        errors.append(f"Missing Info.plist privacy key: {key}")

if privacy.get("NSPrivacyTracking") is not False:
    errors.append("Privacy manifest must declare NSPrivacyTracking=false")

swift_files = list(source.rglob("*.swift"))
project_text = (root / "LXTsoftScanner.xcodeproj" / "project.pbxproj").read_text()
for path in swift_files:
    rel = path.relative_to(source).as_posix()
    if rel not in project_text:
        errors.append(f"Swift file not in Xcode project: {rel}")

for forbidden in ["http://", "https://", "URLSession", "WKWebView"]:
    for path in swift_files:
        if forbidden in path.read_text(errors="ignore"):
            errors.append(f"Unexpected network reference {forbidden!r} in {path.relative_to(root)}")

if errors:
    print("PROJECT CHECK FAILED")
    for error in errors:
        print(" -", error)
    sys.exit(1)
print(f"PROJECT CHECK PASSED: {len(swift_files)} Swift files, {len(assets['images'])} icon entries")
