from pathlib import Path
from PIL import Image, ImageStat
for d in [Path(r"I:/GPT/reference"),Path(r"I:/GPT/analysis/reference_images")]:
 print("\n",d)
 for p in sorted(d.iterdir()):
  if p.suffix.lower() in (".jpg",".jpeg",".png"):
   im=Image.open(p).convert("RGB")
   g=im.convert("L")
   st=ImageStat.Stat(g)
   hist=g.histogram(); n=im.width*im.height
   near=sum(hist[235:])/n
   print(p.name, im.size, "mean",round(st.mean[0],2),"near_white",round(near,4))
