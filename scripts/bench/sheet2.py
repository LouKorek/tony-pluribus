import sys,glob,os
from PIL import Image, ImageDraw
src,size,per=sys.argv[1],sys.argv[2],int(sys.argv[3])
files=sorted(glob.glob(f'{src}/*.{size}.png')); os.makedirs(f'{src}/sheets',exist_ok=True)
for i in range(0,len(files),per):
    ims=[(os.path.basename(f).replace(f'.{size}.png',''),Image.open(f)) for f in files[i:i+per]]
    w=sum(im.width for _,im in ims)+12*(len(ims)+1); h=max(im.height for _,im in ims)+40
    sheet=Image.new('RGB',(w,h),(90,90,90)); d=ImageDraw.Draw(sheet); x=12
    for name,im in ims:
        d.text((x,6),name,fill=(255,255,255)); sheet.paste(im,(x,28)); x+=im.width+12
    out=f'{src}/sheets/{size}-{i//per+1:02d}.png'; sheet.save(out); print(out,sheet.size)
