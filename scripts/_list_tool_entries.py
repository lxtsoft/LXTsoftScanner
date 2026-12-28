import zipfile,json
from pathlib import Path
ipa=Path(r"K:/Users/Administrator/Desktop/11.ipa")
with zipfile.ZipFile(ipa) as z:
 obj=json.loads(z.read("Payload/CamScanner_Lite.app/cs_app_tool_center_data_new_v2.json").decode("utf-8-sig"))
for gi,group in enumerate(obj.get("cs_application",[])):
 print(f"\n## group {gi} keys={list(group.keys())}")
 for item in group.get("content",[]):
  print(" | ".join(str(item.get(k,"")) for k in ["unit_language_key","log_action","deeplink","unit_id"]))
