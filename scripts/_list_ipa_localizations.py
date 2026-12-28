from pathlib import Path
import zipfile, re, json, sys
ipa = Path(r"K:/Users/Administrator/Desktop/11.ipa")
with zipfile.ZipFile(ipa) as z:
    names = z.namelist()
patterns = re.compile(r"(?i)(localiz|\.strings$|lang|locale|i18n|zh[-_]?cn|zh[-_]?hans|\.arb$|translation)")
matched = [n for n in names if patterns.search(n)]
print("entries", len(names), "matched", len(matched))
for n in matched[:800]:
    print(n)
