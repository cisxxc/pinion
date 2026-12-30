# Draws the app icons as SVG and PNG in the current folder. Needs rsvg-convert and Pillow.
import subprocess
from PIL import Image, ImageDraw
P={'light':dict(bg=('#C9B0EC','#8E68CB'),c=['#FFFFFF','#FFFFFF','#FFFFFF'],o=[.62,.8,1]),
   'dark':dict(bg=('#2B2338','#14101C'),c=['#B496DC']*3,o=[.5,.74,1]),
   'tinted':dict(bg=('#000000','#000000'),c=['#FFFFFF']*3,o=[.5,.74,1])}
def svg(kind,mode):
    p=P[mode]; g=f'<defs><linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{p["bg"][0]}"/><stop offset="1" stop-color="{p["bg"][1]}"/></linearGradient></defs><rect width="1024" height="1024" fill="url(#b)"/>'
    def grp(body,o): return f'<g opacity="{o}">{body}</g>'
    c=p['c'][2]; o=p['o']
    if kind=='wing':
        b=''
        feather="M0,0 C46,-196 250,-262 600,-330 C584,-150 430,-18 214,4 C126,12 56,20 0,0 Z"
        # The longest feather leads, and each one below is shorter, with a gap between them.
        places=((206,530,1.02,o[2]),(248,664,.86,o[1]),(300,782,.68,o[0]))
        shape=[f'<path d="{feather}" transform="translate({x},{y}) scale({k})"' for x,y,k,_ in places]
        for i in range(3):
            cut=''.join(f'{q} fill="#000" stroke="#000" stroke-width="{44/places[j][2]:.0f}" stroke-linejoin="round"/>' for j,q in enumerate(shape[:i]))
            b+=f'<mask id="m{i}" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="#fff"/>{cut}</mask>'
            b+=f'<g mask="url(#m{i})" opacity="{places[i][3]}">{shape[i]} fill="{c}"/></g>'
    elif kind=='gear':
        n=8; b=''
        tooth="M0,-150 C-6,-236 -52,-300 -128,-352 C-30,-398 92,-388 158,-338 C150,-252 112,-186 62,-138 Z"
        for i in range(n):
            b+=grp(f'<path d="{tooth}" transform="translate(512,512) rotate({i*360/n})" fill="{c}"/>',o[2] if i%2==0 else o[1])
        b+=f'<circle cx="512" cy="512" r="92" fill="{c}"/>'
    else:
        b=f'<path d="M300,822 C268,640 268,400 330,204 C420,330 436,650 300,822 Z" fill="{c}"/>'
        b+=grp(f'<path d="M388,212 C640,150 806,256 784,420 C706,352 566,330 432,352 C428,300 412,250 388,212 Z" fill="{c}"/>',o[1])
        b+=grp(f'<path d="M782,446 C752,622 612,704 410,664 C428,616 438,566 440,520 C580,532 704,512 782,446 Z" fill="{c}"/>',o[0]+.06)
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">{g}{b}</svg>'
KINDS=['wing','gear','letter']
if __name__=='__main__':
    sheet=Image.new('RGB',(3*300+40,3*300+40),'#d8d8dc')
    for r,k in enumerate(KINDS):
        for c,m in enumerate(P):
            open(f'{k}-{m}.svg','w').write(svg(k,m)); subprocess.run(['rsvg-convert',f'{k}-{m}.svg','-o',f'{k}-{m}.png'],check=True)
            im=Image.open(f'{k}-{m}.png').convert('RGB').resize((260,260),Image.LANCZOS)
            mask=Image.new('L',(1040,1040),0); ImageDraw.Draw(mask).rounded_rectangle((0,0,1039,1039),radius=236,fill=255); mask=mask.resize((260,260),Image.LANCZOS)
            sheet.paste(im,(40+c*300,40+r*300),mask)
            if c<2: sheet.paste(im.resize((30,30),Image.LANCZOS),(40+c*300+265,40+r*300+230))
    sheet.save('sheet.png')
