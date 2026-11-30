# Reference vectors for binary64 sqrt/div using exact rational arithmetic.
import struct, random, math, sys, os
FINAL=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','..','build','fpu','divsqrt_vec.txt')
OUT=FINAL+'.tmp%d'%os.getpid()   # built privately, then renamed atomically so a reader never sees a partial file
from fractions import Fraction as F
def d2b(x): return struct.unpack('<Q', struct.pack('<d', x))[0]
def b2d(b): return struct.unpack('<d', struct.pack('<Q', b))[0]
def rne(q):  # round a positive Fraction to nearest binary64 (normal range), return (bits, inexact)
    import decimal
    x=float(q)             # Python float() of Fraction rounds correctly (RNE)
    return d2b(x), F(x)!=q
def isqrt_frac(a):  # correctly rounded sqrt of a positive double
    import math
    x=math.sqrt(a)       # IEEE sqrt in CPython is correctly rounded
    return d2b(x), (F(x)*F(x)!=F(a))
random.seed(1)
out=[]
vals=[3.14159265,10000.0,171.0,1.60795e-7,2.0,0.5,1e300,1e-300,7.0,123456.789]+[random.uniform(1e-3,1e3) for _ in range(300)]+[math.ldexp(random.random()+1, random.randint(-1000,1000)) for _ in range(300)]
for v in vals:
    y,nx=isqrt_frac(v); out.append('1 0 %016x %016x %016x %02x'%(d2b(v),0,y,1 if nx else 0))
for _ in range(300):
    a=math.ldexp(random.random()+1, random.randint(-300,300)); b=math.ldexp(random.random()+1, random.randint(-300,300))
    q=F(a)/F(b); y=d2b(a/b); out.append('0 0 %016x %016x %016x %02x'%(d2b(a),d2b(b),y,1 if F(b2d(y))!=q else 0))
open(OUT,'w').write('\n'.join(out)+'\n'); print(len(out),'vectors')

# extra: sqrt in the directed rounding modes
def sqrt_rm(a, rm):
    x=math.sqrt(a); fx=F(x)
    if fx*fx==F(a): return d2b(x),0
    lo = x if fx*fx < F(a) else math.nextafter(x,0); hi = math.nextafter(lo, math.inf)
    return d2b(hi if rm==3 else (lo if rm in (1,2) else x)),1
random.seed(2)
with open(OUT,'a') as f:
    for _ in range(200):
        v=math.ldexp(random.random()+1, random.randint(-1000,1000)); rm=random.choice([1,2,3,4])
        y,nx=sqrt_rm(v,rm); f.write('1 %d %016x %016x %016x %02x\n'%(rm,d2b(v),0,y,nx))
os.replace(OUT,FINAL)
