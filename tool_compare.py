import glob, os
from PIL import Image, ImageDraw, ImageFont
sb='/workspace/merk-field-storyboard'
out='/workspace/merk-field/compare'
f=ImageFont.truetype('/workspace/merk-field/assets/fonts/Inter-700.ttf', 30)
for app in sorted(glob.glob('/workspace/merk-field/screenshots/*.png')):
    n=os.path.basename(app)
    sbn = n.replace('_trace','')
    if not os.path.exists(f'{sb}/{sbn}'): continue
    a=Image.open(f'{sb}/{sbn}').convert('RGB'); b=Image.open(app).convert('RGB')
    h=max(a.height,b.height)+60
    im=Image.new('RGB',(a.width+b.width+30,h),'white')
    im.paste(a,(0,60)); im.paste(b,(a.width+30,60))
    d=ImageDraw.Draw(im)
    d.text((10,12),'Storyboard '+n,fill='black',font=f); d.text((a.width+40,12),'App',fill='black',font=f)
    im.save(f'{out}/{n}')
print('done')
