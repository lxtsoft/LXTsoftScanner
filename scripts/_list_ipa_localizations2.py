from pathlib import Path
import zipfile, re
ipa=Path(r"K:/Users/Administrator/Desktop/11.ipa")
with zipfile.ZipFile(ipa) as z:
    names=z.namelist()
for label,pat in [
 ("flutter-json",r"(?i)flutter_assets/.+\.(json|arb)$"),
 ("app-json",r"(?i)^Payload/[^/]+\.app/.+\.(json|arb)$"),
 ("zh-strings",r"(?i)/zh-Hans\.lproj/(Localizable|DocumentWidget|AppShortcuts|MainInterface)\.strings$"),
 ("assets-files",r"(?i)flutter_assets/assets/[^/]+/?$")]:
 print("\n###",label)
 hits=[n for n in names if re.search(pat,n)]
 print("count",len(hits))
 for n in hits[:300]: print(n)
