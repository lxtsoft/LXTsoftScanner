from pathlib import Path
from PIL import Image,ImageDraw
src=Path(r"I:/GPT/analysis/reference_preview")
items=sorted(src.glob("*.png"))
thumbs=[]
for p in items:
 im=Image.open(p).convert("RGB"); im.thumbnail((240,320))
 c=Image.new("RGB",(260,355),"white");c.paste(im,((260-im.width)//2,8));ImageDraw.Draw(c).text((8,335),p.stem,fill="black");thumbs.append(c)
cols=5; rows=(len(thumbs)+cols-1)//cols
out=Image.new("RGB",(260*cols,355*rows),(228,228,228))
for i,im in enumerate(thumbs):out.paste(im,((i%cols)*260,(i//cols)*355))
out.save(r"I:/GPT/analysis/reference_pdf_contact_sheet.jpg",quality=90)
