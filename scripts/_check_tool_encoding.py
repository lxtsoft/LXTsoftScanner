import zipfile,json
from pathlib import Path
ipa=Path(r"K:/Users/Administrator/Desktop/11.ipa")
with zipfile.ZipFile(ipa) as z:
 raw=z.read("Payload/CamScanner_Lite.app/cs_app_tool_center_data_new_v2.json")
for enc in ["utf-8-sig","gb18030"]:
 try:
  txt=raw.decode(enc)
  obj=json.loads(txt)
  app=obj["cs_application"][0]["content"][0]
  print(enc, repr(app.get("unit_name")), repr(app.get("description")))
 except Exception as e: print(enc,e)
