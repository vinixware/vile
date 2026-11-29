"""Generate independent arithmetic fixtures using Python int/Fraction/binary64.
Run: python3 scheme/testdata/generate_arithmetic.py [output.tsv]
Fixtures are V regression inputs, not results produced by the Vile runtime.
"""
import math,random,struct,sys
from pathlib import Path
from fractions import Fraction
rng=random.Random(61126); rows=[]
MIN=-(1<<63);MAX=(1<<63)-1

def add(src,expected,kind='text'): rows.append((kind,src,str(expected)))
def call(name,*args):return '('+name+(' ' if args else '')+' '.join(map(str,args))+')'
def checkfx(src,n):add(src,n if MIN<=n<=MAX else 'range','text' if MIN<=n<=MAX else 'error')
def pair(src,a,b):add('(call-with-values (lambda () '+src+') list)',f'({a} {b})')
def signed(n):return (n+(1<<63))%(1<<64)-(1<<63)
def parts(x,y,center=False):
 r=x%abs(y);q=(x-r)//y
 if center and 2*r>=abs(y):r-=abs(y);q+=1 if y>0 else -1
 return q,r

def floatarg(x):
 if math.isnan(x):return '(string->number "+nan.0")'
 if math.isinf(x):return '(string->number "'+('+' if x>0 else '-')+'inf.0")'
 return repr(x)
def bits(x):return struct.unpack('>Q',struct.pack('>d',x))[0]
def fl(src,n,tolerance=0):
 if math.isnan(n):add(src,'nan','float')
 elif math.isinf(n):add(src,'+inf' if n>0 else '-inf','float')
 else:add(src,str(bits(n)), 'float' if not tolerance else 'ulp')

for n in [MIN,MIN+1,-(1<<62),-256,-3,-2,-1,0,1,2,3,255,1<<32,1<<62,MAX]:
 add(call('fixnum?',n),'#t');add(call('fxbit-count',n),n.bit_count() if n>=0 else -1-(~n).bit_count())
 add(call('fxlength',n),(n if n>=0 else ~n).bit_length());add(call('fxfirst-bit-set',n),-1 if n==0 else (n&-n).bit_length()-1)
 add(call('fxnot',n),~n);checkfx(call('fx-',n),-n)
 for name,pred in [('fxzero?',n==0),('fxpositive?',n>0),('fxnegative?',n<0),('fxodd?',n%2!=0),('fxeven?',n%2==0)]:add(call(name,n),'#t' if pred else '#f')
 for k in [0,1,31,32,62,63,64,MAX]:add(call('fxbit-set?',n,k),'#t' if (n>>k)&1 else '#f')
 for k in [0,1,31,32,62,63]:
  checkfx(call('fxarithmetic-shift-left',n,k),n<<k);add(call('fxarithmetic-shift-right',n,k),n>>k)
for _ in range(220):
 a,b,c=[rng.randrange(MIN,MAX+1) for _ in range(3)]
 for name,n in [('fx+',a+b),('fx-',a-b),('fx*',a*b)]:checkfx(call(name,a,b),n)
 for name,n in [('fx+/carry',a+b+c),('fx-/carry',a-b-c),('fx*/carry',a*b+c)]:
  lo=signed(n);hi=(n-lo)//(1<<64);pair(call(name,a,b,c),lo,hi)
 for name,fun in [('fxand',lambda:a&b),('fxior',lambda:a|b),('fxxor',lambda:a^b),('fxif',lambda:(a&b)|(~a&c))]:add(call(name,a,b,c) if name=='fxif' else call(name,a,b),fun())
 for center in [False,True]:
  q,r=parts(a,b,center);suffix='0' if center else ''
  checkfx(call('fxdiv'+suffix,a,b),q);add(call('fxmod'+suffix,a,b),r)
  if MIN<=q<=MAX:pair(call('fxdiv'+suffix+'-and-mod'+suffix,a,b),q,r)
 for name,pred in [('fx=?',a==b),('fx<?',a<b),('fx>?',a>b),('fx<=?',a<=b),('fx>=?',a>=b)]:add(call(name,a,b),'#t' if pred else '#f')
 start=rng.randrange(64);end=rng.randrange(start,64);width=end-start;mask=(1<<width)-1;field=(a>>start)&mask
 add(call('fxbit-field',a,start,end),field);add(call('fxcopy-bit-field',a,start,end,c),(a&~(mask<<start))|((c&mask)<<start))
 count=rng.randrange(width+1)
 rotated=field if count==0 or count==width else ((field<<count)|(field>>(width-count)))&mask
 add(call('fxrotate-bit-field',a,start,end,count),(a&~(mask<<start))|(rotated<<start))
 rev=int(f'{field:0{width}b}'[::-1],2) if width else 0
 add(call('fxreverse-bit-field',a,start,end),(a&~(mask<<start))|(rev<<start))
for a,b in [(MIN,-1),(MIN,MIN),(MAX,MIN),(-1,MIN),(1,MIN),(3,-2),(-3,-2),(3,2),(-3,2)]:
 for center in [False,True]:
  q,r=parts(a,b,center);suffix='0' if center else '';checkfx(call('fxdiv'+suffix,a,b),q);add(call('fxmod'+suffix,a,b),r)
add('(fixnum-width)',64);add('(least-fixnum)',MIN);add('(greatest-fixnum)',MAX)
for name,result in [('fxand',-1),('fxior',0),('fxxor',0)]:add(call(name),result)
for n in [MIN-1,MAX+1,'1.0','1/2','#t']:add(call('fixnum?',n),'#f')
for _ in range(170):
 width=rng.choice([60,64,120,256,1024,4096]);a=rng.randrange(-(1<<width),1<<width);b=rng.randrange(-(1<<width),1<<width);c=rng.randrange(-(1<<width),1<<width)
 for name,val in [('not',~a),('and',a&b),('ior',a|b),('xor',a^b),('if',(a&b)|(~a&c))]:add(call('bitwise-'+name,a) if name=='not' else call('bitwise-'+name,a,b,c) if name=='if' else call('bitwise-'+name,a,b),val)
 for name,n in [('bit-count',a.bit_count() if a>=0 else -1-(~a).bit_count()),('length',(a if a>=0 else ~a).bit_length()),('first-bit-set',-1 if a==0 else (a&-a).bit_length()-1)]:add(call('bitwise-'+name,a),n)
 count=rng.randrange(300);add(call('bitwise-arithmetic-shift',a,count),a<<count);add(call('bitwise-arithmetic-shift',a,-count),a>>count)
 index=rng.randrange(width+100);bit=rng.randrange(2);add(call('bitwise-copy-bit',a,index,bit),(a&~(1<<index))|(bit<<index));add(call('bitwise-bit-set?',a,index),'#t' if a&(1<<index) else '#f')
 start=rng.randrange(80);end=start+rng.randrange(180);width=end-start;mask=(1<<width)-1;field=(a>>start)&mask
 add(call('bitwise-bit-field',a,start,end),field);add(call('bitwise-copy-bit-field',a,start,end,c),(a&~(mask<<start))|((c&mask)<<start))
 count=rng.randrange(10000);rotated=field if width==0 else ((field<<(count%width))|(field>>(width-count%width)))&mask
 add(call('bitwise-rotate-bit-field',a,start,end,count),(a&~(mask<<start))|(rotated<<start))
 rev=int(f'{field:0{width}b}'[::-1],2) if width else 0;add(call('bitwise-reverse-bit-field',a,start,end),(a&~(mask<<start))|(rev<<start))
for n in [-1,0,1,MIN,MAX]:
 for count in [2147483648,4294967296,1<<130]:add(call('bitwise-arithmetic-shift-right',n,count),-1 if n<0 else 0);add(call('bitwise-bit-set?',n,count),'#t' if n<0 else '#f')
for name,result in [('bitwise-and',-1),('bitwise-ior',0),('bitwise-xor',0)]:add(call(name),result)
for src in ['(fx+ 1.0 1)','(fx< 1 2)','(fx=? 1 2 3.0)','(fxbit-set? 1 -1)','(fxcopy-bit 0 63 1)','(fxcopy-bit 0 1 2)','(fxarithmetic-shift 1 64)','(fxarithmetic-shift-left 0 -1)','(fxbit-field 0 0 64)','(fxrotate-bit-field 0 2 1 0)','(fxrotate-bit-field 0 1 2 2)','(fxdiv 1 0)','(bitwise-and 0 1.0)','(bitwise-bit-field 1 3 2)','(bitwise-copy-bit 1 2 -1)','(bitwise-bit-set? 0 -1)','(bitwise-arithmetic-shift-left 1 4294967296)']:
 add(src,'', 'error')
# Binary64 oracle: exact mathematical residuals and quotient representability.
floatpairs=[(a,b) for a in [-13.,-3.,-1.5,-0.,0.,1.5,3.,13.] for b in [-3.,-2.,-.5,.5,2.,3.]]
for _ in range(120):
 a=math.ldexp(rng.uniform(-2.,2.),rng.randrange(-1020,1000));b=math.ldexp(rng.uniform(-2.,2.),rng.randrange(-1020,1000))
 if b:floatpairs.append((a,b))
for y in [.1,.5,3.,math.ldexp(1.,-1000),math.ldexp(1.,900)]:
 for m in [-17.,-1.,0.,1.,17.]:
  a=y*m
  if math.isfinite(a):
   for near in [math.nextafter(a,-math.inf),a,math.nextafter(a,math.inf)]:floatpairs.extend([(near,y),(near,-y)])
for x,y in floatpairs:
 for center in [False,True]:
  A,B=Fraction(x),Fraction(y);r=A%abs(B);q=(A-r)/B
  if center and 2*r>=abs(B):r-=abs(B);q+=1 if B>0 else -1
  try:qf=float(q);rf=float(r)
  except OverflowError:qf=rf=math.nan
  represent=math.isfinite(qf) and math.isfinite(rf) and Fraction(qf)==q and Fraction(rf)==r
  suffix='0' if center else ''
  fl(call('fldiv'+suffix,floatarg(x),floatarg(y)),qf if represent else math.nan)
  fl(call('flmod'+suffix,floatarg(x),floatarg(y)),rf if represent else math.nan)
for x in [-math.inf,-1e300,-17.,-2.5,-1.5,-.5,-0.,0.,.5,1.5,2.5,17.,1e300,math.inf,math.nan,5e-324]:
 for name,fun in [('flfloor',lambda x:float(math.floor(x))),('flceiling',lambda x:float(math.ceil(x))),('fltruncate',lambda x:float(math.trunc(x))),('flround',lambda x:float(round(x)))]:
  if not math.isfinite(x):n=x
  else:
   n=fun(x)
   if n==0:n=math.copysign(0.,x)
  fl(call(name,floatarg(x)),n)
 for name,pred in [('flinteger?',math.isfinite(x) and x==math.trunc(x)),('flzero?',x==0),('flpositive?',x>0),('flnegative?',x<0),('flfinite?',math.isfinite(x)),('flinfinite?',math.isinf(x)),('flnan?',math.isnan(x))]:add(call(name,floatarg(x)),'#t' if pred else '#f')
 if math.isfinite(x):
  n,d=x.as_integer_ratio();fl(call('flnumerator',floatarg(x)),math.copysign(float(abs(n)),x));
  try:df=float(d)
  except OverflowError:df=math.inf
  fl(call('fldenominator',floatarg(x)),df)
for name in ['fl+','fl*','fl-','fl/','fl=?','fl<?','flmax','flfloor','fldiv','flsqrt']:
 add(call(name,1,2) if name in ['fl+','fl*','fl-','fl/','fl=?','fl<?','flmax','fldiv'] else call(name,1),'','error')
for src in ['(flodd? 1.5)','(fleven? (string->number "+inf.0"))','(fixnum->flonum 9223372036854775808)','(real->flonum #t)','(fx+ 1)','(bitwise-if 1 2)','(fl=? 1.0)'] : add(src,'','error')
for name,val in [('fl+',0.),('fl*',1.)]:fl(call(name),val)
fl('(flexpt 0.0 0.0)',1.);fl('(flsqrt -0.0)',-0.);fl('(flround -0.5)',-0.)
# Every computational family and IEEE special-value branch, independently modeled.
for n in [-1,0,1,2,2**53,2**53+2]:
 for name,result in [('flodd?',n%2!=0),('fleven?',n%2==0)]:add(call(name,floatarg(float(n))),'#t' if result else '#f')
for name,fun in [('flexp',math.exp),('flsin',math.sin),('flcos',math.cos),('fltan',math.tan),('flatan',math.atan),('flabs',abs),('flsqrt',math.sqrt),('fllog',math.log),('flasin',math.asin),('flacos',math.acos)]:
 for x in [-3.,-1.,-.5,-0.,0.,.5,1.,3.,10.]:
  try:n=fun(x)
  except ValueError:n=-math.inf if name=='fllog' and x==0 else math.nan
  fl(call(name,floatarg(x)),n,4 if n!=0 and math.isfinite(n) else 0)
for _ in range(50):
 a,b,c=[rng.uniform(-10,10) for _ in range(3)]
 for name,n in [('fl+',a+b+c),('fl*',a*b*c),('fl-',a-b-c),('fl/',a/b/c),('flmax',max(a,b,c)),('flmin',min(a,b,c))]:fl(call(name,*map(floatarg,[a,b,c])),n)
 for name,pred in [('fl=?',a==b),('fl<?',a<b),('fl<=?',a<=b),('fl>?',a>b),('fl>=?',a>=b)]:add(call(name,floatarg(a),floatarg(b)),'#t' if pred else '#f')
 fl(call('flatan',floatarg(a),floatarg(b)),math.atan2(a,b),4)
for x,y in [(2.,3.),(-2.,3.),(-2.,4.),(0.,0.),(-0.,3.),(4.,.5)]:fl(call('flexpt',floatarg(x),floatarg(y)),math.pow(x,y),4 if x!=0 else 0)
for x,y in [(2.,2.),(3.,10.),(.5,2.)]:fl(call('fllog',floatarg(x),floatarg(y)),math.log(x)/math.log(y),4)
for name,n in [('flmax',0.),('flmin',-0.)]:
 fl(call(name,'-0.0','0.0'),n);fl(call(name,'0.0','-0.0'),n)
 for args in [('1.0','(string->number "+nan.0")'),('(string->number "+nan.0")','1.0')]:fl(call(name,*args),math.nan)
for x in [-0.,0.,1.,-1.]:
 for y in [-0.,0.]:
  n=math.nan if x==0 else math.copysign(math.inf,math.copysign(1,x)*math.copysign(1,y))
  fl(call('fl/',floatarg(x),floatarg(y)),n)
for x in [MIN,-1,0,1,MAX]:fl(call('fixnum->flonum',x),float(x));fl(call('real->flonum',x),float(x))
for x in [Fraction(1,3),Fraction(2**200+17,2**91+3)]:fl(call('real->flonum',str(x)),float(x))
add('(real->flonum (expt 10 400))','range','error')
add('(flonum? 1.0)','#t');add('(flonum? 1)','#f')
for name,vals,res in [('fxmax',[MIN,MAX,0],MAX),('fxmin',[MIN,MAX,0],MIN)]:add(call(name,*vals),res)
for n,index,bit in [(-1,62,0),(0,62,1),(MAX,0,0)]:add(call('fxcopy-bit',n,index,bit),(n&~(1<<index))|(bit<<index))
checkfx('(fx* 6 7)',42)
add('(fxarithmetic-shift -3 -1)',-2)
add('(fxarithmetic-shift 3 1)',6)
add('(bitwise-arithmetic-shift-left 17 70)',17<<70)
pair('(fldiv-and-mod -3.0 -2.0)','2.0','1.0')
pair('(fldiv0-and-mod0 -3.0 -2.0)','1.0','-1.0')
# Carry extremes exercise sign extension and centered low-word ties.
for a in [MIN,MIN+1,-2,-1,0,1,2,MAX-1,MAX]:
 for b in [MIN,MIN+1,-2,-1,0,1,2,MAX-1,MAX]:
  for c in [MIN,-1,0,1,MAX]:
   for name,n in [('fx+/carry',a+b+c),('fx-/carry',a-b-c),('fx*/carry',a*b+c)]:
    lo=signed(n);hi=(n-lo)//(1<<64);pair(call(name,a,b,c),lo,hi)
for x in [-3.,-1.,-0.,0.,1.,3.]:
 fl(call('fl-',floatarg(x)),-x)
 fl(call('fl/',floatarg(x)),math.copysign(math.inf,x) if x==0 else 1./x)
out=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).with_name('arithmetic.tsv')
out.write_text('; Python int/Fraction/binary64 independent arithmetic fixtures.\n'+'\n'.join('\t'.join(r) for r in rows)+'\n');print(f'{len(rows)} cases -> {out}')
