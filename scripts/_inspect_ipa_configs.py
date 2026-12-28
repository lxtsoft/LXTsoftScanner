import zipfile,json,re
from pathlib import Path
ipa=Path(r"K:/Users/Administrator/Desktop/11.ipa")
targets=[
"Payload/CamScanner_Lite.app/main_tool_local_config.json",
"Payload/CamScanner_Lite.app/cs_app_tool_center_data_new_v2.json",
"Payload/CamScanner_Lite.app/CaptureResourceData.json",
"Payload/CamScanner_Lite.app/chinaDemo.json"]
with zipfile.ZipFile(ipa) as z:
 for n in targets:
  print("\n###",n)
  raw=z.read(n)
  print("bytes",len(raw),raw[:80])
  try:
   obj=json.loads(raw.decode("utf-8-sig"))
   print("type",type(obj).__name__)
   if isinstance(obj,dict):
    print("keys",list(obj.keys())[:80])
   elif isinstance(obj,list):
    print("len",len(obj),"first_type",type(obj[0]).__name__ if obj else None)
  except Exception as e: print("parse",e)
