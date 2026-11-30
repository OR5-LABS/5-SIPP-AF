# Exact-arithmetic reference vectors for the binary64 datapaths
# (five_sipp_af_fpu_dp add/sub/mul, five_sipp_af_fpu_fma, five_sipp_af_fpu_f2f narrowing)
# in all five rounding modes: random, subnormal and boundary operands.
# Line format: <kind> <rm> <a> <b> <c> <exp_y> <exp_flags>
#   kind: A=add S=sub M=mul F/G/H/I=fmadd/fmsub/fnmadd/fnmsub N=fcvt.s.d (result is the 32-bit single)
import random, os, sys
from fractions import Fraction as Fr
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','..','build','fpu','dp_vec.txt')
random.seed(int(sys.argv[1]) if len(sys.argv)>1 else 11)
NX,UF,OF,DZ,NV=1,2,4,8,16
FMT={64:(11,52),32:(8,23)}
def decode(u,w):
    eb,mb=FMT[w]; s=u>>(w-1); e=(u>>mb)&((1<<eb)-1); m=u&((1<<mb)-1); bias=(1<<(eb-1))-1
    if e==(1<<eb)-1: return ('nan' if m else 'inf'),s,m
    if e==0: return Fr(m,1)*Fr(2)**(1-bias-mb)*(-1)**s, s, None
    return Fr((1<<mb)+m)*Fr(2)**(e-bias-mb)*(-1)**s, s, None
def rnd_int(x,rm,neg):   # x>=0 Fraction -> integer, plus inexact
    q=x.numerator//x.denominator; r=x-q
    if r==0: return q,False
    if rm==0: up = r>Fr(1,2) or (r==Fr(1,2) and q&1)
    elif rm==1: up=False
    elif rm==2: up=neg
    elif rm==3: up=not neg
    else: up = r>=Fr(1,2)
    return q+up,True
def pack(val,neg,rm,w):
    """round exact nonzero |val| (Fraction>0) to format w; tininess after rounding"""
    eb,mb=FMT[w]; bias=(1<<(eb-1))-1; emax=(1<<eb)-2
    # exponent of val
    e=0
    t=val
    # find e with 2^e <= val < 2^(e+1)
    n,d=val.numerator,val.denominator
    e=n.bit_length()-d.bit_length()
    if Fr(2)**e>val: e-=1
    e=max(e,1-bias)             # subnormal quantum
    q,inex=rnd_int(val/Fr(2)**(e-mb),rm,neg)
    # tininess after rounding: round with unbounded exponent (mb+1 bits)
    e2=n.bit_length()-d.bit_length()
    if Fr(2)**e2>val: e2-=1
    q2,_=rnd_int(val/Fr(2)**(e2-mb),rm,neg)
    tiny = (e2 < 1-bias) and not (q2 >= (1<<(mb+1)) and e2==-bias) if e2<1-bias else False
    # careful: q2 reaching 2^(mb+1) at e2==-bias means rounded value == 2^(1-bias): not tiny
    if q>=(1<<(mb+1)): q>>=1; e+=1   # carry
    if q<(1<<mb): ebits=0
    else: ebits=e+bias
    fl=NX if inex else 0
    if ebits>emax:
        fl=OF|NX
        if rm==1 or (rm==2 and not neg) or (rm==3 and neg): bits=((emax<<mb)|((1<<mb)-1))
        else: bits=((emax+1)<<mb)
    else:
        bits=(ebits<<mb)|(q&((1<<mb)-1)) if ebits else q
        if inex and tiny: fl|=UF
    return bits|(neg<<(w-1)), fl
def qnan(w): return (0x7FF8000000000000 if w==64 else 0x7FC00000)
def issnan(u,w): eb,mb=FMT[w]; return ((u>>mb)&((1<<eb)-1))==(1<<eb)-1 and (u&((1<<mb)-1))!=0 and not (u>>(mb-1))&1
def fma_ref(a,b,c,rm):
    va,sa,_=decode(a,64); vb,sb,_=decode(b,64); vc,sc,_=decode(c,64)
    na=va=='nan'; nb=vb=='nan'; nc=vc=='nan'
    sn=issnan(a,64) or issnan(b,64) or issnan(c,64)
    ia=va=='inf'; ib=vb=='inf'; ic=vc=='inf'
    za=(not isinstance(va,str)) and va==0; zb=(not isinstance(vb,str)) and vb==0
    if na or nb or nc: return qnan(64), NV if sn else 0
    if (ia and zb) or (ib and za): return qnan(64), NV
    ps=sa^sb
    if ia or ib:
        if ic and sc!=ps: return qnan(64),NV
        return (ps<<63)|(0x7FF<<52),0
    if ic: return (sc<<63)|(0x7FF<<52),0
    exact=va*vb+vc
    if exact==0:
        pz=(va*vb==0); cz=(vc==0)
        if pz and cz: sg = ps if ps==sc else (1 if rm==2 else 0)
        else: sg = 1 if rm==2 else 0
        return sg<<63,0
    neg=exact<0
    return pack(abs(exact),neg,rm,64)
def rbits(kind):
    r=random.random()
    if kind=='sub' or r<0.25: return random.getrandbits(52)|(random.choice([0,0,1])<<63)  # subnormal
    if r<0.45: return (random.choice([0,1,2,3,1022,1023,1024,2045,2046,2047])<<52)|random.getrandbits(52)|(random.getrandbits(1)<<63)
    if r<0.6: return (random.choice([1,2,3,1022,1023,1024,2046])<<52)|random.choice([0,1,(1<<52)-1,(1<<51)])|(random.getrandbits(1)<<63)
    return random.getrandbits(64)
out=[]
def add_sub(a,b,sub,rm):
    b2=b^((1<<63) if sub else 0)
    return fma_ref(0x3FF0000000000000,a,b2,rm)   # 1*a + b2 (same rounding)
for _ in range(6000):
    rm=random.choice([0,1,2,3,4]); a=rbits('x'); b=rbits('x'); c=rbits('x')
    if random.random()<0.3:   # near-cancellation / close exponents
        b=(a&~(0xFFF))|random.getrandbits(12); 
        if random.random()<0.5: b^=1<<63
    k=random.choice('ASMFGHI')
    if k=='A': y,f=add_sub(a,b,0,rm)
    elif k=='S': y,f=add_sub(a,b,1,rm)
    elif k=='M':
        va,_,_=decode(a,64); vb,_,_=decode(b,64)
        if (not isinstance(va,str)) and (not isinstance(vb,str)) and (va==0 or vb==0):
            y,f=((a^b)>>63)<<63,0
        else: y,f=fma_ref(a,b,1<<63,rm)
    elif k in 'FGHI':
        o='FGHI'.index(k)
        aa=a^((1<<63) if o>=2 else 0); cc=c^((1<<63) if o in (1,2) else 0)
        y,f=fma_ref(aa,b,cc,rm)
    out.append('%s %d %016x %016x %016x %016x %d'%(k,rm,a,b,c,y,f))
# narrowing double->single
def narrow(a,rm):
    v,s,_=decode(a,64)
    if v=='nan': return qnan(32), NV if issnan(a,64) else 0
    if v=='inf': return (s<<31)|(0xFF<<23),0
    if v==0: return s<<31,0
    return pack(abs(v),s==1,rm,32)
for _ in range(4000):
    rm=random.choice([0,1,2,3,4])
    r=random.random()
    if r<0.5:
        e=random.choice(range(896-30,897+5)) if random.random()<0.5 else random.choice(range(1150,1160))
        a=(random.getrandbits(1)<<63)|(e<<52)|random.getrandbits(52)
        if random.random()<0.3: a=(a&~((1<<29)-1))|random.choice([0,1<<28,(1<<28)-1,(1<<29)-1,(1<<28)+1])
    else: a=rbits('x')
    y,f=narrow(a,rm)
    out.append('N %d %016x %016x %016x %016x %d'%(rm,a,0,0,y,f))
def _write_atomic(path,text):
    tmp=path+'.tmp%d'%os.getpid(); open(tmp,'w').write(text); os.replace(tmp,path)
_write_atomic(OUT,'\n'.join(out)+'\n'); print(len(out))

# ---- FDIV.D / FSQRT.D vectors (all modes, subnormal operands and results) ----
# line: <is_sqrt> <rm> <a> <b> <exp_y> <exp_flags>   -> build/fpu/divsqrt_ext_vec.txt
from math import isqrt
def div_ref(a,b,rm):
    va,sa,_=decode(a,64); vb,sb,_=decode(b,64)
    sg=sa^sb
    if va=='nan' or vb=='nan': return qnan(64), NV if (issnan(a,64) or issnan(b,64)) else 0
    ia=va=='inf'; ib=vb=='inf'
    za=(not ia) and va==0; zb=(not ib) and vb==0
    if (ia and ib) or (za and zb): return qnan(64),NV
    if ia: return (sg<<63)|(0x7FF<<52),0
    if ib: return sg<<63,0
    if zb: return (sg<<63)|(0x7FF<<52),DZ
    if za: return sg<<63,0
    return pack(abs(va/vb),sg==1,rm,64)
def sqrt_ref(a,rm):
    va,sa,_=decode(a,64)
    if va=='nan': return qnan(64), NV if issnan(a,64) else 0
    if va=='inf': return (qnan(64),NV) if sa else (a,0)
    if va==0: return a,0
    if sa: return qnan(64),NV
    K=800; n=va.numerator*(1<<(2*K))//va.denominator
    s=isqrt(n)
    ex = (Fr(s)**2 == va*Fr(4)**K)
    val = Fr(s,1<<K) if ex else Fr(2*s+1,1<<(K+1))
    return pack(val,False,rm,64)
lines=[]
for _ in range(2500):
    rm=random.choice([0,1,2,3,4])
    if random.random()<0.5:
        a=rbits('x'); b=rbits('x')
        if random.random()<0.3: b=(random.choice([1,2,3,1022,1023,1024])<<52)|random.getrandbits(52)
        y,f=div_ref(a,b,rm); lines.append('0 %d %016x %016x %016x %02x'%(rm,a,b,y,f))
    else:
        a=rbits('x')&~(1<<63) if random.random()<0.9 else rbits('x')
        y,f=sqrt_ref(a,rm); lines.append('1 %d %016x %016x %016x %02x'%(rm,a,0,y,f))
_write_atomic(os.path.join(os.path.dirname(OUT),'divsqrt_ext_vec.txt'),'\n'.join(lines)+'\n'); print(len(lines))
