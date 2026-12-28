import zipfile,json
from pathlib import Path
ipa=Path(r"K:/Users/Administrator/Desktop/11.ipa")
with zipfile.ZipFile(ipa) as z:
 obj=json.loads(z.read("Payload/CamScanner_Lite.app/cs_app_tool_center_data_new_v2.json").decode("utf-8-sig"))
apps=obj.get("cs_application",[])
print("items",len(apps))
for app in apps:
 fields={k:v for k,v in app.items() if k in ("id","mode","type","title","name","content","sub_title","subtitle","desc","description","icon","jump_url","url","category")}
 print(fields)
