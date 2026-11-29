#!/usr/bin/env python3
"""Deterministic Python Fraction/cmath oracles; never run or read Vile output.
R5RS upper-axis cuts are adapted explicitly; cmath defaults differ on cut points.
"""
import cmath, math, random
from decimal import Decimal, localcontext
from fractions import Fraction as F
from pathlib import Path
rng=random.Random(0xC041E7)
rows=[]
def ftext(x): return str(x.numerator) if x.denominator==1 else f'{x.numerator}/{x.denominator}'
def ztext(z):
 a,b=z
 return ftext(a) if not b else f'{ftext(a)}{"-" if b<0 else "+"}{ftext(abs(b))}i'
def kind(z):
 a,b=z
 if b:return 'exact_complex'
 if a.denominator==1:return 'integer' if -(1<<63)<=a.numerator<(1<<63) else 'big_integer'
 return 'rational' if -(1<<63)<=a.numerator<(1<<63) and a.denominator<(1<<63) else 'big_rational'
def op(a,b,name):
 x,y=a;u,v=b
 if name=='+':return x+u,y+v
 if name=='-':return x-u,y-v
 if name=='*':return x*u-y*v,x*v+y*u
 d=u*u+v*v
 return (x*u+y*v)/d,(y*u-x*v)/d

def exact(expr,z,category):rows.append((category,expr,'exact',ztext(z),kind(z)))
def integer():
 n=rng.randrange(-500,501)
 if rng.randrange(3)==0:n=n*(1<<rng.randrange(62,257))+rng.randrange(-31,32)
 return n
for index in range(110):
 a=(F(integer(),abs(integer())+1),F(integer(),abs(integer())+1))
 b=(F(integer(),abs(integer())+1),F(integer(),abs(integer())+1))
 for name in ['+','-','*','/']:
  if name=='/' and b==(0,0):continue
  exact(f'({name} {ztext(a)} {ztext(b)})',op(a,b,name),'fraction-pair')
 exact(f'(+ {ztext(a)} {ztext(b)} (- {ztext(a)}) (- {ztext(b)}))',(F(0),F(0)),'fold-cancellation')
for n in range(-16,17):
 a=(F(rng.randrange(-8,9),rng.randrange(1,9)),F(rng.choice([-7,-3,1,2,6]),rng.randrange(1,8)))
 z=(F(1),F(0));factor=a if n>=0 else op((F(1),F(0)),a,'/')
 for _ in range(abs(n)):z=op(z,factor,'*')
 exact(f'(expt {ztext(a)} {n})',z,'integer-power')
for n in range(50):
 a=(F(abs(integer())+1,abs(integer())+1),F(integer(),abs(integer())+1))
 square=op(a,a,'*');exact(f'(sqrt {ztext(square)})',a,'perfect-complex-root')
for bits in [64,65,127,128,255,512]:
 exact(f'(sqrt -{1<<(bits*2)})',(F(0),F(1<<bits)),'negative-big-root')

def floattext(x):
 s=repr(x)
 return s if '.' in s or 'e' in s else s+'.0'
def zexpr(z):return f'(make-rectangular {floattext(z.real)} {floattext(z.imag)})'
def inexact(expr,z,category):
 if math.isfinite(z.real) and math.isfinite(z.imag):rows.append((category,expr,'inexact',repr(z.real),repr(z.imag)))
def r5(fn,z):
 if fn=='acos':
  a=r5('asin',z);return complex(math.pi/2-a.real,-a.imag)
 a=getattr(cmath,fn)(z)
 if fn=='asin' and z.imag==0 and z.real>1:a=complex(a.real,-abs(a.imag))
 if fn=='atan' and z.real==0 and abs(z.imag)>1:a=complex(math.copysign(math.pi/2,z.imag),a.imag)
 if fn=='log' and z.imag==0 and z.real<0:a=complex(a.real,math.pi)
 return a
inputs=[complex(rng.uniform(-6,6),rng.uniform(-6,6)) for _ in range(42)]
inputs += [complex(x,y) for x in [-2.,-1.,math.nextafter(-1.,-math.inf),math.nextafter(1.,math.inf),1.,2.] for y in [0.,math.ulp(0.),-math.ulp(0.),1e-150,-1e-150]]
inputs += [complex(x,y) for x in [0.,math.ulp(0.),-math.ulp(0.)] for y in [-2.,2.,math.nextafter(-1.,-math.inf),math.nextafter(1.,math.inf)]]
inputs += [complex(1e308,1e308),complex(1e-300,1e-300),complex(math.ulp(0.),math.ulp(0.)),complex(1.7e308,1e-300)]
for z in inputs:
 for fn in ['exp','log','sin','cos','tan','asin','acos','atan','sqrt']:
  try:answer=r5(fn,z)
  except (ValueError,OverflowError,ZeroDivisionError):continue
  inexact(f'({fn} {zexpr(z)})',answer,'libm-and-r5-cuts')
# Direct R5RS formula oracle, separately composed from primitive log/sqrt.
# Canonicalize *exactly zero* imaginary intermediates onto the upper cut.
# Nonzero inputs that round an angle to -pi retain their lower-side limit.
def canon(z):return complex(z.real,0.0) if z.imag==0 else z
def plog(z):
 z=canon(z);a=cmath.log(z)
 return complex(a.real,math.pi) if z.imag==0 and z.real<0 else a
def proot(z):return cmath.sqrt(canon(z))
def formula(fn,z):
 if fn=='asin':
  if z.imag==0 and abs(z.real)>1:
   # Evaluate the same R5RS logarithm/square-root formula at high precision.
   # Binary log(1+tiny) loses relative accuracy near the real branch endpoints.
   with localcontext() as ctx:
    ctx.prec=100
    x=Decimal.from_float(abs(z.real))
    h=float((x+(x*x-1).sqrt()).ln())
   return complex(math.copysign(math.pi/2,z.real),-math.copysign(h,z.real))
  return -1j*plog(canon(1j*z+proot(canon(1-z*z))))
 if fn=='acos':return math.pi/2-formula('asin',z)
 return canon((plog(canon(1+1j*z))-plog(canon(1-1j*z)))/(2j))
formula_inputs=[complex(x,y) for x in [-2.,-1.,math.nextafter(-1.,-math.inf),math.nextafter(1.,math.inf),1.,2.] for y in [0.,0.125,-0.125]]
formula_inputs += [complex(x,y) for x in [0.,math.nextafter(0.,1.),math.nextafter(0.,-1.)] for y in [-2.,2.]]
for z in formula_inputs:
 for fn in ['asin','acos','atan']:
  try:inexact(f'({fn} {zexpr(z)})',formula(fn,z),'r5rs-independent-formula')
  except (ValueError,ZeroDivisionError):pass
for z in [complex(1e308,1e308),complex(1.7e308,1.7e308),complex(1e-300,1e-300),complex(math.ulp(0.),math.ulp(0.)),complex(1e308,1e-300),complex(1e-300,1e308)]:
 for w in [z,z.conjugate(),complex(1,1),complex(1e-300,1e-300),complex(1e308,1e308)]:
  a=(F.from_float(z.real),F.from_float(z.imag));b=(F.from_float(w.real),F.from_float(w.imag))
  exact_answer=op(a,b,'/')
  try:answer=complex(float(exact_answer[0]),float(exact_answer[1]))
  except OverflowError:continue
  inexact(f'(/ {zexpr(z)} {zexpr(w)})',answer,'binary-fraction-division')
# Subnormal products: rounding each product first can discard a final nonzero sum.
for v in [1.2e-162,1.5e-162,2e-162,1e-160,1e-150]:
 z=complex(v,v);w=z.conjugate()
 pair=op((F.from_float(z.real),F.from_float(z.imag)),(F.from_float(w.real),F.from_float(w.imag)),'*')
 inexact(f'(* {zexpr(z)} {zexpr(w)})',complex(float(pair[0]),float(pair[1])),'binary-fraction-subnormal-product')
for _ in range(35):
 z=complex(rng.uniform(-3,3),rng.uniform(-3,3)); w=complex(rng.uniform(-2,2),rng.uniform(-2,2))
 inexact(f'(expt {zexpr(z)} {zexpr(w)})',z**w,'complex-power')
inexact('(expt -2 1/2)',complex(-2,0)**0.5,'former-real-domain-error')
text='# id\tcategory\texpression\tmode\texact_text_or_re\tkind_or_im\n'
text+=''.join(f'complex-{i:04d}\t'+'\t'.join(row)+'\n' for i,row in enumerate(rows))
Path(__file__).with_name('complex_cases.tsv').write_text(text)
print(len(rows))
