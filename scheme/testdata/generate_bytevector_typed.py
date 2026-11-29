"""Independent bytevector fixtures: Python int/struct/codec oracles.
No Vile modules, generated C, or runtime outputs are read. Run from any cwd.
"""
from pathlib import Path
import random,struct,math,sys,json,hashlib
rng=random.Random(0xB17E0D3);rows=[]
def row(src,expected,kind='text'):rows.append((kind,src,str(expected)))
def err(src):row(src,'','error')
def bv(b):return '(bytevector '+' '.join(map(str,b))+')'
def view(b):return '#u8('+' '.join(map(str,b))+')'
def slist(xs):return '('+' '.join(map(str,xs))+')'
def sexp_float(x):
 if not math.isfinite(x):return '(string->number "'+ ('+nan.0' if math.isnan(x) else '+inf.0' if x>0 else '-inf.0')+'")'
 return repr(x)
widths=[1,2,3,7,8,9,15,16,17,31,32,257]
for width in widths:
 bits=8*width
 for signed in [False,True]:
  tag='sint' if signed else 'uint';lo=-(1<<(bits-1)) if signed else 0;hi=(1<<(bits-int(signed)))-1
  vals=list(dict.fromkeys([lo,lo+1,0,1,hi-1,hi]+[rng.randint(lo,hi) for _ in range(6)]))
  for order in ['big','little']:
   for n in vals:
    b=n.to_bytes(width,order,signed=signed);packed=bv(b)
    row(f'(bytevector-{tag}-ref {packed} 0 (endianness {order}) {width})',n)
    row(f'(let ((b (make-bytevector {width+2} 42))) (bytevector-{tag}-set! b 1 {n} (endianness {order}) {width}) b)',view(bytes([42])+b+bytes([42])))
   for n in [lo-1,hi+1]:err(f'(bytevector-{tag}-set! (make-bytevector {width}) 0 {n} (endianness {order}) {width})')
   sample=vals[:5]
   encoded=b''.join(n.to_bytes(width,order,signed=signed) for n in sample)
   row(f'({tag}-list->bytevector \'{slist(sample)} (endianness {order}) {width})',view(encoded))
   row(f'(bytevector->{tag}-list {bv(encoded)} (endianness {order}) {width})',slist(sample))
# Strong sign/zero extension tests choose immediate values from wide windows.
for width in [9,17,257]:
 for order in ['big','little']:
  for n in [-9223372036854775808,-129,-128,-1,0,127,128,9223372036854775807]:
   row(f'(bytevector-sint-ref {bv(n.to_bytes(width,order,signed=True))} 0 \'{order} {width})',n)
for width in [1,2,4,8]:
 bits=width*8
 for signed in [False,True]:
  tag=('s' if signed else 'u')+str(bits);lo=-(1<<(bits-1)) if signed else 0;hi=(1<<(bits-int(signed)))-1
  values=list(dict.fromkeys([lo,lo+1,0,1,hi-1,hi]+[rng.randint(lo,hi) for _ in range(12)]))
  for native in [False,True] if width>1 else [False]:
   orders=['big'] if native or width==1 else ['big','little']
   for order in orders:
    suffix='-native' if native else '';extra='' if native or width==1 else f" '{order}"
    for n in values:
     b=n.to_bytes(width,order,signed=signed);at=width if native else 1
     packed=bv(bytes([42])*at+b)
     expected=view(bytes([42])*at+b+bytes([42]))
     final='b'
     if native:
      bl=n.to_bytes(width,'little',signed=signed);bb=n.to_bytes(width,'big',signed=signed)
      packed=f"(if (eq? (native-endianness) 'little) {bv(bytes([42])*at+bl)} {bv(bytes([42])*at+bb)})"
      final=f"(bytevector=? b (if (eq? (native-endianness) 'little) {bv(bytes([42])*at+bl+bytes([42]))} {bv(bytes([42])*at+bb+bytes([42]))}))"
      expected='#t'
     row(f'(bytevector-{tag}{suffix}-ref {packed} {at}{extra})',n)
     row(f'(let ((b (make-bytevector {at+width+1} 42))) (bytevector-{tag}{suffix}-set! b {at} {n}{extra}) {final})',expected)
    for n in [lo-1,hi+1]:err(f'(bytevector-{tag}{suffix}-set! (make-bytevector {width}) 0 {n}{extra})')
    if native:
     for at in range(1,width):err(f'(bytevector-{tag}{suffix}-ref (make-bytevector {2*width}) {at})')
# IEEE bytes from Python struct, plus exact f64 bits of decoded binary32/64.
values=[0.0,-0.0,1.0,-1.0,1.5,-13.25,2**-149,2**-150,2**-126,math.nextafter(2**-126,0),2**-1074,2**-1022,1.0000000596046448,1.0000001788139343,3.4028234663852886e38,1e39,sys.float_info.max,math.inf,-math.inf,math.nan]
for width,kind,fmt in [(4,'single','f'),(8,'double','d')]:
 for order in ['big','little']:
  prefix='>' if order=='big' else '<'
  for x in values:
   y=x
   try:b=struct.pack(prefix+fmt,x)
   except OverflowError:b=struct.pack(prefix+fmt,math.copysign(math.inf,x))
   decoded=struct.unpack(prefix+fmt,b)[0]
   src=f'(bytevector-ieee-{kind}-ref {bv(b)} 0 \'{order})'
   row(src,'nan' if math.isnan(decoded) else struct.unpack('>Q',struct.pack('>d',decoded))[0],'float')
   if not math.isnan(x):row(f'(let ((b (make-bytevector {width+2} 42))) (bytevector-ieee-{kind}-set! b 1 {sexp_float(x)} \'{order}) b)',view(bytes([42])+b+bytes([42])))
   if order=='big':
    bl=b[::-1];bb=b
    packed=f"(if (eq? (native-endianness) 'little) {bv(bl)} {bv(bb)})"
    row(f'(bytevector-ieee-{kind}-native-ref {packed} 0)','nan' if math.isnan(decoded) else struct.unpack('>Q',struct.pack('>d',decoded))[0],'float')
    if not math.isnan(x):row(f"(let ((b (make-bytevector {width}))) (bytevector-ieee-{kind}-native-set! b 0 {sexp_float(x)}) (bytevector=? b (if (eq? (native-endianness) 'little) {bv(bl)} {bv(bb)})))",'#t')
# Signed/unsigned octets and range exclusions.
for n in range(256):
 row(f'(bytevector-s8-ref (bytevector {n}) 0)',int.from_bytes(bytes([n]),'big',signed=True))
for n in [-128,-1,0,127,128,255]:row(f'(let ((b (make-bytevector 3))) (bytevector-fill! b {n}) b)',view(bytes([n%256])*3))
for n in [-129,256]:err(f'(bytevector-fill! (make-bytevector 2) {n})')
row("(u8-list->bytevector '(0 127 128 255))",view(bytes([0,127,128,255])))
row('(bytevector->u8-list (bytevector 0 127 128 255))','(0 127 128 255)')
for width in [0,-1,268435456,2**64]:err(f'(bytevector-uint-ref (bytevector) 0 \'big {width})')
# Unicode scalar lists construct strings without relying on source escapes.
texts=['','A','\x00','A😀','\ufeffA','\ufffe\uffff\ufdd0','aλ😀\x00\U0010ffff']
texts += [''.join(chr(rng.choice([0,0x7f,0x80,0x7ff,0x800,0xd7ff,0xe000,0xffff,0x10000,0x10ffff,rng.randrange(0xd800)])) for _ in range(10)) for i in range(30)]
for bits in [16,32]:
 for order in ['big','little']:
  codec=f'utf-{bits}-'+('be' if order=='big' else 'le')
  for text in texts:
   source='(list->string \'('+ ' '.join(str(ord(c)) for c in text)+'))'
   source='(list->string (map integer->char \'('+ ' '.join(str(ord(c)) for c in text)+')))'
   encoded=text.encode(codec)
   row(f'(string->utf{bits} {source} \'{order})',view(encoded))
   row(f'(string->utf8 (utf{bits}->string {bv(encoded)} \'{order} #t))',view(text.encode()))
   bom=(b'\xfe\xff' if order=='big' else b'\xff\xfe') if bits==16 else (b'\0\0\xfe\xff' if order=='big' else b'\xff\xfe\0\0')
   row(f'(string->utf8 (utf{bits}->string {bv(bom+encoded)} \'{"little" if order=="big" else "big"}))',view(text.encode()))
  # malformed and incomplete unit sequences; Python replacement consumption.
  units=([0xd800,0xdc00,0xdbff,0xdfff,0x41,0xfeff,0xffff] if bits==16 else [0xd800,0xdfff,0x110000,0xffffffff,0x41,0xfeff])
  bad=[]
  for u in units:
   bad.append(u.to_bytes(bits//8,order));bad.append(u.to_bytes(bits//8,order)+b'\x41')
  if bits==16:
   for a in units:
    for b in units:bad.append(a.to_bytes(2,order)+b.to_bytes(2,order))
  for size in range(1,bits//8):bad.append(bytes(range(size)))
  for _ in range(100):bad.append(bytes(rng.randrange(256) for _ in range(rng.randrange(1,16))))
  for b in bad:row(f'(string->utf8 (utf{bits}->string {bv(b)} \'{order} #t))',view(b.decode(codec,errors='replace').encode()))
path=Path(__file__).with_name('bytevector_typed.tsv');path.write_text('; Python int.to_bytes/from_bytes, struct and UTF codec independent fixtures.\n'+''.join('\t'.join(r)+'\n' for r in rows))
print(json.dumps({'cases':len(rows),'errors':sum(r[0]=='error' for r in rows),'sha256':hashlib.sha256(path.read_bytes()).hexdigest()}))
