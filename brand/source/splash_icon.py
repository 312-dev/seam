# Writes the Android splash screen's mark as vector drawables, drawn from the geometry of the mark (seam_mark.py) and
# the motion of the app's stitch loader (lib/widgets/seam_stitch_loader.dart), so the system draws it sharp at every
# density and the loader takes over from it without a jump.
#   seam_splash_icon.xml  Android 12 and later (windowSplashScreenAnimatedIcon): an animated vector drawable playing
#                         the opening of the loader's loop, from a bubble with no stitches to SPLASH_END
#   seam_splash_mark.xml  the mark still, in the loader's logo pose: the launch screen before Android 12
#                         (launch_background.xml)
# Sizes: the system splash screen draws its icon drawable at 288 dp and shows the middle 192 dp, masked by the
# launcher's icon shape; the loader draws the icon's 432-unit artboard at 192 dp (SeamStartup.loaderSize). So the
# animated icon is a 288 dp vector with the artboard in its middle 192 dp, and the still mark is the artboard alone
# at 192 dp, centred on the launch screen.
# A vector drawable cannot erase, so where the loader cuts the stitches and the gaps out of the mark, these paint
# Seam Cobalt instead. They are for a Seam Cobalt background only, which both screens have.
# The motion constants mirror SeamStitchMotion; test/widgets/seam_splash_icon_test.dart fails if the two drift.
# Usage: python3 source/splash_icon.py <out_dir>
import math,os,runpy,sys,tempfile

out=sys.argv[1]; os.makedirs(out,exist_ok=True)
argv=sys.argv; sys.argv=['seam_mark.py',tempfile.mkdtemp()]
G=runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)),'seam_mark.py'))
sys.argv=argv

# SeamStitchMotion, in seconds: stitch k draws on from T0 + k * PER over DRAW, eased by DECEL (Material's emphasized
# decelerate); the needle wiggles from WIG_AT for WIG seconds, leaning WIG_ANG radians about the point PIVOT along it
# and drawing out WIG_OUT; the loose end sways SWING radians at SWING_HZ about the first stitch.
T0,PER,DRAW=.15,.7,.55
DECEL=(.05,.7,.1,1)
WIG_AT,WIG,WIG_ANG,WIG_OUT,PIVOT=.45,.9,.044,1.5,92
SWING_HZ,SWING=.35,.035
END_R=22
# Where the splash screen's animation ends (SeamStitchMotion.splashEnd): the first stitch is sewn, the next has not
# begun, and the needle's lean and the loose end's sway are both at their turning points, so the pose can hold still
# for as long as the app takes to start.
SPLASH_END=.75
# Stroke widths from the loader's painter: stitch cuts, the gap round the loose end, and the gap round the bubble.
STITCH_W,TAIL_GAP_W=16,G['TW']+6

BG,W,PALE=G['BG'],G['W'],G['P']
CX,CY,RX,RY=G['CX'],G['CY'],G['RX'],G['RY']
SEAM=G['SEAM']; NX,NY=G['NX1'],G['NY1']; ANG=G['ANG']; ANG_R=math.radians(ANG); NL,NH,NE,ER=G['L'],G['h'],G['E'],G['ER']

def f(v,n=3):
    # a number for path data, to n decimals with no trailing zeros
    s=f'{v:.{n}f}'.rstrip('0').rstrip('.')
    return '0' if s in ('','-0') else s
def bz(p0,p1,p2,p3,t): return tuple((1-t)**3*a+3*(1-t)**2*t*b+3*(1-t)*t**2*c+t**3*d for a,b,c,d in zip(p0,p1,p2,p3))
def seam(u):
    # the point at u (0..1) along the seam's two cubic pieces, as SeamStitchMotion.seam
    u=min(max(u,0),1); k,t=(0,u*2) if u<.5 else (3,u*2-1)
    return bz(*SEAM[k:k+4],t)
def decel(x):
    # cubic-bezier DECEL: y for x, by bisection on the curve parameter, as SeamStitchMotion.decel
    if x<=0: return 0.
    if x>=1: return 1.
    lo,hi=0.,1.
    for _ in range(24):
        m=(lo+hi)/2
        if bz((0,),(DECEL[0],),(DECEL[2],),(1,),m)[0]<x: lo=m
        else: hi=m
    return bz((0,),(DECEL[1],),(DECEL[3],),(1,),(lo+hi)/2)[0]
def wiggle(t):
    # the needle's lean, -1..1, t seconds into the loop (its first wiggle; the second comes after SPLASH_END)
    x=(t-WIG_AT)/WIG
    if x<=0 or x>=1: return 0.
    h=math.sin(math.pi*x); return math.sin(2*math.pi*x)*h*h/.65
def tail_angle(t): return SWING*math.sin(2*math.pi*SWING_HZ*t)   # the loop's clock is t until the first pass ends

UA=[0,4/14,8/14,12/14]; UB=[2/14,6/14,10/14,1]
def stitch_pts(k): return [seam(UA[k]+(UB[k]-UA[k])*j/10) for j in range(11)]
def polyline(pts): return 'M'+' L'.join(f'{f(x)},{f(y)}' for x,y in pts)

ROOT=seam(0); LAST=seam(1)
ELLIPSE=f'M{f(CX-RX)},{f(CY)} A{f(RX)},{f(RY)} 0 1,0 {f(CX+RX)},{f(CY)} A{f(RX)},{f(RY)} 0 1,0 {f(CX-RX)},{f(CY)} Z'
TAIL_SHAPE=G['TAIL'].split('d="')[1].split('"')[0]
# the bubble: the ellipse and its tail in one path, both turning the same way, so the non-zero fill is their union
SHAPE=ELLIPSE+' '+TAIL_SHAPE
BELOW=G['BELOW']   # the region below the seam
fx,fy=ROOT
LOOSE_END=f'M{f(fx)},{f(fy)} C{f(fx-34)},{f(fy+2)} {f(fx-46)},{f(fy+34)} {f(fx-30)},{f(fy+62)}'
assert LOOSE_END.replace('.0','')==G['TAILTHREAD'].replace('.0',''), 'the loose end differs from seam_mark.py'
def circle(c,r,ccw=False):
    s=0 if ccw else 1
    return f'M{f(c[0]-r)},{f(c[1])} A{f(r)},{f(r)} 0 1,{s} {f(c[0]+r)},{f(c[1])} A{f(r)},{f(r)} 0 1,{s} {f(c[0]-r)},{f(c[1])} Z'
# everything but a circle round the first stitch: the rectangle and the circle wind opposite ways, so the non-zero
# rule leaves the circle out
OUTSIDE_ROOT='M-200,-200 L700,-200 L700,700 L-200,700 Z '+circle(ROOT,END_R,ccw=True)
NEEDLE=(f'M-6,0 C-6,{f(-NH)} 10,{f(-NH)} 26,{f(-NH*.86)} L{f(NL*.7)},{f(-NH*.5)} L{f(NL)},0 L{f(NL*.7)},{f(NH*.5)} '
        f'L26,{f(NH*.86)} C10,{f(NH)} -6,{f(NH)} -6,0 Z M5,{f(-ER)} L{f(NE)},{f(-ER)} A{f(ER)},{f(ER)} 0 0,1 {f(NE)},{f(ER)} '
        f'L5,{f(ER)} A{f(ER)},{f(ER)} 0 0,1 5,{f(-ER)} Z')
EYE_X=(5+NE)/2
def thread(t):
    # the working thread, from the eye (which moves with the needle's wiggle) to the end of the seam
    w=wiggle(t); a=ANG_R+w*WIG_ANG; r=EYE_X-PIVOT-abs(w)*WIG_OUT
    px=NX+math.cos(ANG_R)*PIVOT+math.cos(a)*r; py=NY+math.sin(ANG_R)*PIVOT+math.sin(a)*r
    ex,ey=LAST
    return f'M{f(px)},{f(py)} C{f(px+30)},{f(py+26)} {f(ex+34)},{f(ey-40)} {f(ex)},{f(ey)}'
assert thread(0)==f"M{f(G['EX'])},{f(G['EY'])} C{f(G['EX']+30)},{f(G['EY']+26)} {f(LAST[0]+34)},{f(LAST[1]-40)} {f(LAST[0])},{f(LAST[1])}"

def path(name=None,d='',fill=None,stroke=None,width=None,even_odd=False,trim_end=None,ind=''):
    a=[f'android:name="{name}"'] if name else []
    if fill: a.append(f'android:fillColor="{fill}"')
    if even_odd: a.append('android:fillType="evenOdd"')
    if stroke: a+= [f'android:strokeColor="{stroke}"',f'android:strokeWidth="{f(width)}"',
                    'android:strokeLineCap="round"','android:strokeLineJoin="round"']
    if trim_end is not None: a.append(f'android:trimPathEnd="{f(trim_end)}"')
    a.append(f'android:pathData="{d}"')
    return f'{ind}<path\n'+''.join(f'{ind}    {x}\n' for x in a[:-1])+f'{ind}    {a[-1]} />\n'

def mark(t,stitches,ind):
    # the loader's pose t seconds into its loop, in its painting order (SeamStitchPainter.paint); stitches: for each
    # of the four, how far it is drawn (0..1 of its length), or None to leave it out
    i2=ind+'    '; i3=i2+'    '; i4=i3+'    '
    w=wiggle(t); deg=math.degrees
    s=ind+'<!-- the needle and the working thread, behind the bubble -->\n'
    s+=path('thread',thread(t),stroke=W,width=G['TW'],ind=ind)
    s+=(f'{ind}<group android:translateX="{f(NX)}" android:translateY="{f(NY)}" android:rotation="{f(ANG)}">\n'
        f'{i2}<group android:name="needle_lean" android:pivotX="{f(PIVOT)}" android:rotation="{f(deg(w*WIG_ANG))}">\n'
        f'{i3}<group android:name="needle_out" android:translateX="{f(-abs(w)*WIG_OUT)}">\n'
        +path(d=NEEDLE,fill=W,even_odd=True,ind=i4)+f'{i3}</group>\n{i2}</group>\n{ind}</group>\n')
    s+=ind+'<!-- the gap between the bubble and what lies behind it, in the background colour -->\n'
    s+=path(d=SHAPE,fill=BG,ind=ind)+path(d=ELLIPSE,stroke=BG,width=G['GAP'],ind=ind)+path(d=TAIL_SHAPE,stroke=BG,width=G['GAP'],ind=ind)
    s+=ind+'<!-- the bubble: pale, with the piece below the seam over it in white -->\n'
    s+=path(d=SHAPE,fill=PALE,ind=ind)
    s+=f'{ind}<group>\n{i2}<clip-path android:pathData="{BELOW}" />\n'+path(d=SHAPE,fill=W,ind=i2)+f'{ind}</group>\n'
    s+=ind+'<!-- the stitches, cut out in the background colour as far as each is sewn -->\n'
    for k,e in enumerate(stitches):
        if e is None: continue
        s+=path(f'stitch_{k}',polyline(stitch_pts(k)),stroke=BG,width=STITCH_W,trim_end=None if e>=1 else e,ind=ind)
    s+=ind+'<!-- the loose end, swaying about the first stitch, with a gap round it beyond that stitch -->\n'
    rot=f(deg(tail_angle(t)))
    s+=(f'{ind}<group>\n{i2}<clip-path android:pathData="{OUTSIDE_ROOT}" />\n'
        f'{i2}<group android:name="loose_end_gap" android:pivotX="{f(fx)}" android:pivotY="{f(fy)}" android:rotation="{rot}">\n'
        +path(d=LOOSE_END,stroke=BG,width=TAIL_GAP_W,ind=i3)+f'{i2}</group>\n{ind}</group>\n')
    s+=(f'{ind}<group android:name="loose_end" android:pivotX="{f(fx)}" android:pivotY="{f(fy)}" android:rotation="{rot}">\n'
        +path(d=LOOSE_END,stroke=W,width=G['TW'],ind=i2)+f'{ind}</group>\n')
    s+=ind+'<!-- the working thread comes onto the bubble at the end of the seam -->\n'
    s+=(f'{ind}<group>\n{i2}<clip-path android:pathData="{circle(LAST,END_R)}" />\n'
        +path('thread_end',thread(t),stroke=W,width=G['TW'],ind=i2)+f'{ind}</group>\n')
    return s

def frame(body,ind):
    # the mark at its scale in the icon artboard (seam_mark.py SCALE), as SeamStitchPainter's frame()
    k=G['SCALE']
    return (f'{ind}<group android:pivotX="216" android:pivotY="206" android:scaleX="{f(k)}" android:scaleY="{f(k)}" '
            f'android:translateY="10">\n{body}{ind}</group>\n')

HEAD='<?xml version="1.0" encoding="utf-8"?>\n<!-- Generated by brand/source/splash_icon.py from the Seam mark and the stitch loader; edit those, not this. -->\n'

# the still mark: the artboard at 192 dp
still=(HEAD+'<vector xmlns:android="http://schemas.android.com/apk/res/android"\n    android:width="192dp"\n'
       '    android:height="192dp"\n    android:viewportWidth="432"\n    android:viewportHeight="432">\n'
       +frame(mark(0,[1,1,1,1],'        '),'    ')+'</vector>\n')
open(os.path.join(out,'seam_splash_mark.xml'),'w',newline='\n').write(still)

# the animated icon: 288 dp, the artboard in its middle 192 dp
def ms(t): return round(t*1000)
def interp(xs,ys,ind):
    # a path interpolator through the points (x, y), x from 0 to 1 in time and y from 0 to 1 in value
    assert abs(xs[0])<1e-12 and abs(ys[0])<1e-12 and abs(xs[-1]-1)<1e-12 and abs(ys[-1]-1)<1e-9
    d='M0,0 '+''.join(f'L{f(x,5)},{f(y,5)} ' for x,y in zip(xs[1:-1],ys[1:-1]))+'L1,1'
    return (f'{ind}<aapt:attr name="android:interpolator">\n{ind}    <pathInterpolator android:pathData="{d}" />\n'
            f'{ind}</aapt:attr>\n')
def animator(prop,start,end,v_to,fn,ind,n=48,v_type='floatType'):
    # an animator of prop from its value at start to v_to at end (seconds into the loop), following fn(t)
    # normalised to 0..1; samples crowd towards the start, where the stitch's ease is steepest
    xs=[(i/n)**1.6 for i in range(n+1)]
    v0,v1=fn(start),fn(end)
    ys=[(fn(start+x*(end-start))-v0)/(v1-v0) for x in xs]
    return (f'{ind}<objectAnimator\n{ind}    android:propertyName="{prop}"\n{ind}    android:startOffset="{ms(start)}"\n'
            f'{ind}    android:duration="{ms(end)-ms(start)}"\n{ind}    android:valueFrom="{f(v0)}"\n'
            f'{ind}    android:valueTo="{f(v_to)}"\n{ind}    android:valueType="{v_type}">\n'
            +interp(xs,ys,ind+'    ')+f'{ind}</objectAnimator>\n')
def target(name,animators):
    return (f'    <target android:name="{name}">\n        <aapt:attr name="android:animation">\n'
            f'            <set>\n{animators}            </set>\n        </aapt:attr>\n    </target>\n')

# stitch 0: the loader draws the seam from its start to the parameter the ease has reached; the trim follows the
# same point, measured along the stitch's length
pts=stitch_pts(0); seg=[math.dist(pts[i],pts[i+1]) for i in range(10)]; total=sum(seg)
def sewn(t):
    u=decel((t-T0)/DRAW)*10
    if u>=10: return 1.
    j=int(u); return (sum(seg[:j])+(u-j)*seg[j])/total
assert sewn(SPLASH_END)==1 and T0+PER>SPLASH_END, 'by the end the first stitch must be sewn and the second not begun'
I='                '
anims=target('stitch_0',animator('trimPathEnd',T0,T0+DRAW,1,sewn,I))
sway=lambda t: math.degrees(tail_angle(t))
for n in ('loose_end','loose_end_gap'): anims+=target(n,animator('rotation',0,SPLASH_END,sway(SPLASH_END),sway,I))
lean=lambda t: math.degrees(wiggle(t)*WIG_ANG); draw_out=lambda t: -abs(wiggle(t))*WIG_OUT
assert all(wiggle(WIG_AT+i/100*(SPLASH_END-WIG_AT))>=0 for i in range(101)), 'the first lean is one way only'
anims+=target('needle_lean',animator('rotation',WIG_AT,SPLASH_END,lean(SPLASH_END),lean,I))
anims+=target('needle_out',animator('translateX',WIG_AT,SPLASH_END,draw_out(SPLASH_END),draw_out,I))
# the working thread's upper end follows the eye: a morph between its shapes every STEP seconds
STEP=.025; n=round((SPLASH_END-WIG_AT)/STEP)
morph=''.join(f'{I}<objectAnimator\n{I}    android:propertyName="pathData"\n{I}    android:startOffset="{ms(WIG_AT+i*STEP)}"\n'
              f'{I}    android:duration="{ms(WIG_AT+(i+1)*STEP)-ms(WIG_AT+i*STEP)}"\n'
              f'{I}    android:valueFrom="{thread(WIG_AT+i*STEP)}"\n{I}    android:valueTo="{thread(WIG_AT+(i+1)*STEP)}"\n'
              f'{I}    android:valueType="pathType"\n{I}    android:interpolator="@android:interpolator/linear" />\n'
              for i in range(n))
for nm in ('thread','thread_end'): anims+=target(nm,morph)
motion=(f'<!-- motion t0={T0} per={PER} draw={DRAW} decel={",".join(map(str,DECEL))} wigAt={WIG_AT} wig={WIG} '
        f'wigAng={WIG_ANG} wigOut={WIG_OUT} pivot={PIVOT} swingHz={SWING_HZ} swing={SWING} endR={END_R} '
        f'splashEnd={SPLASH_END} -->\n')
icon=(HEAD+motion+'<animated-vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
      '    xmlns:aapt="http://schemas.android.com/aapt">\n    <aapt:attr name="android:drawable">\n'
      '        <vector\n            android:width="288dp"\n            android:height="288dp"\n'
      '            android:viewportWidth="648"\n            android:viewportHeight="648">\n'
      '            <group android:translateX="108" android:translateY="108">\n'
      +frame(mark(0,[0,None,None,None],'                    '),'                ')
      +'            </group>\n        </vector>\n    </aapt:attr>\n'+anims+'</animated-vector>\n')
open(os.path.join(out,'seam_splash_icon.xml'),'w',newline='\n').write(icon)
print(f'{out}: seam_splash_mark.xml, seam_splash_icon.xml ({ms(SPLASH_END)} ms)')
