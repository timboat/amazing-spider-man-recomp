# tools/save_dialog_rows.py <frame.ppm>...: brightness of the save dialog rows (Delete File / Continue without saving)
# and of the box, for tools/gameplay_route.sh: the lit row is ~85, the other ~15, the box ~0 while the dialog is up.
# top (the black band above the menu, 0) and prompt (the button-prompt bar, ~34.5) mark the main menu.
import sys
def rd(p):
    b=open(p,'rb').read(); f=[];pos=0
    while len(f)<4:
        while b[pos:pos+1].isspace(): pos+=1
        e=pos
        while not b[e:e+1].isspace(): e+=1
        f.append(b[pos:e]); pos=e
    w,h=int(f[1]),int(f[2]); return w,h,b[pos+1:]
def mean(w,d,x0,y0,x1,y1):
    s=n=0
    for y in range(y0,y1):
        r=d[(y*w+x0)*3:(y*w+x1)*3]; s+=sum(r); n+=len(r)
    return s/n
for p in sys.argv[1:]:
    w,h,d=rd(p)
    if len(d)<w*h*3: print(p,'short'); continue
    print(p,'del',round(mean(w,d,560,455,720,480),1),'cont',round(mean(w,d,480,532,800,556),1),'box',round(mean(w,d,400,300,880,420),1),
          'top',round(mean(w,d,0,10,1280,30),1),'prompt',round(mean(w,d,470,640,800,670),1))
