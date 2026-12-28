from pathlib import Path
from PIL import Image,ImageOps,ImageDraw
src=Path(r"I:/GPT/reference")
imgs=[]
for p in sorted(src.glob("*.jpg")):
 im=Image.open(p).convert("RGB")
 im.thumbnail((320,430))
 canvas=Image.new("RGB",(340,480),"white")
 canvas.paste(im,((340-im.width)//2,10))
 ImageDraw.Draw(canvas).text((10,450),p.name,fill="black")
 imgs.append(canvas)
out=Image.new("RGB",(340*3,480*2),(230,230,230))
for i,im in enumerate(imgs):out.paste(im,((i%3)*340,(i//3)*480))
out.save(r"I:/GPT/analysis/input_contact_sheet.jpg",quality=90)
