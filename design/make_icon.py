"""Builds the Ahly app icon and the on-screen cup from cup-source.webp.

Cuts the teal middle panel's cup out of the source, removes the background,
adds an organic latte-art heart on the coffee, and writes:
  cup-only.png       transparent cup for the main screen
  AppIcon-1024.png   square, opaque App Store icon (iOS applies the corner mask)
  ahly-icon.png      rounded preview used by the mockups
Needs Pillow. When the licensed full-resolution file arrives, replace
cup-source.webp and adjust the crop boxes below.
"""
import math
from PIL import Image, ImageDraw, ImageFilter
im=Image.open('cup-source.webp').convert('RGB').crop((240,0,462,262))
bg=(10,161,154); W,H=im.size; px=im.load()
rgba=Image.new('RGBA',im.size); out=rgba.load()
for y in range(H):
    for x in range(W):
        r,g,b=px[x,y]
        d=((r-bg[0])**2+(g-bg[1])**2+(b-bg[2])**2)**.5
        a=0 if d<40 else 255 if d>120 else int((d-40)/80*255)
        out[x,y]=(r,g,b,a) if a==255 else (255,255,255,a)
        r,g,b,a=out[x,y]
        if a and g>r+25 and b>r+25: out[x,y]=(255,255,255,a)
c=rgba.crop(rgba.getbbox()).crop((17,0,206,141))
s=470/c.width
c=c.resize((470,int(c.height*s)),Image.LANCZOS)

# Organic latte-art heart: uneven lobes, wobbly edge, tip drifting right, soft edge.
S=4; size=(int(44*s*S),int(17*s*S))
heart=Image.new('RGBA',size); d=ImageDraw.Draw(heart)
pts=[]
for i in range(240):
    t=2*math.pi*i/240
    x=16*math.sin(t)**3
    y=-(13*math.cos(t)-5*math.cos(2*t)-2*math.cos(3*t)-math.cos(4*t))
    if x<0: x*=1.1; y-=1.0          # left lobe a bit fuller
    w=1+0.05*math.sin(5*t+0.7)       # gentle wobble
    x*=w; y*=w
    x+=0.012*max(y,0)**2              # tip drifts with the pour
    pts.append((size[0]/2+x*size[0]/44, size[1]/2+3+y*size[1]/40))
d.polygon(pts,fill=(205,146,98,255))
heart=heart.resize((size[0]//S,size[1]//S),Image.LANCZOS).filter(ImageFilter.GaussianBlur(1.3))
hx,hy=94*s,17*s
c.alpha_composite(heart,(int(hx-heart.width/2),int(hy-heart.height/2)))
c.save('cup-only.png')

MELON=(255,212,184,255)
app=Image.new('RGBA',(1024,1024),MELON)
big=c.resize((800,int(c.height*800/c.width)),Image.LANCZOS)
app.alpha_composite(big,((1024-big.width)//2,(1024-big.height)//2+16))
app.convert('RGB').save('AppIcon-1024.png')

icon=Image.new('RGBA',(600,600))
mask=Image.new('L',(600,600)); ImageDraw.Draw(mask).rounded_rectangle((0,0,599,599),132,fill=255)
icon.paste(MELON,mask=mask)
icon.alpha_composite(c,((600-c.width)//2,(600-c.height)//2+10))
icon.save('ahly-icon.png')
