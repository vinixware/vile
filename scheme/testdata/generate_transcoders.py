"""Pure Python valid codec oracles plus independent malformed subsequence tables.
No Vile code, output or decoder implementation is read. Native policy is not
used in golden expected bytes; every codec/EOL/mode is explicit.
"""
from pathlib import Path
import random,re,json,hashlib
rng=random.Random(0xC0DEC);rows=[];decode_rows=[]
eols=['lf','cr','crlf','nel','crnel','ls','none'];modes=['ignore','raise','replace'];codecs=['latin1','utf8','utf16'];endings=['\n','\r','\r\n','\x85','\r\x85','\u2028','\n']
def bv(data):return '(bytevector '+' '.join(map(str,data))+')'
def printed(data):return '#u8('+' '.join(map(str,data))+')'
def text_source(text):return '(list->string (map integer->char \'('+' '.join(str(ord(ch)) for ch in text)+')))'
def normalize(text,style):return text if style=='none' else re.sub('\r(?:\n|\x85)?|[\n\x85\u2028]','\n',text)
def transcoder(codec,eol,mode):return f"(make-transcoder ({'latin-1' if codec=='latin1' else 'utf-8' if codec=='utf8' else 'utf-16'}-codec) (eol-style {eol}) (error-handling-mode {mode}))"
def row(source,wanted,error=False):rows.append(('error' if error else 'text',source,'' if error else printed(wanted)))
def decode_case(codec,data,scalars):
 for eol in eols:
  for mode in modes:
   bad=None in scalars
   failure=bad and mode=='raise'
   filtered=''.join(chr(x) if x is not None else '\ufffd' if mode=='replace' else '' for x in scalars)
   expected=normalize(filtered,eol).encode()
   source=f'(string->utf8 (bytevector->string {bv(data)} {transcoder(codec,eol,mode)}))'
   row(source,expected,failure)
   decode_rows.append((str(codecs.index(codec)),str(eols.index(eol)),str(modes.index(mode)),data.hex(),'error' if failure else expected.hex()))
# The table specifies malformed subsequence consumption, not a decoder oracle.
# None is one invalid encoding unit/subsequence. Chosen UTF8 range violations
# are one complete subsequence; invalid leads each consume one byte.
ut8={
 '80':[None], 'c0af':[None,None], 'c1bf':[None,None], 'f5808080':[None,None,None,None],
 'c2':[None], 'c241':[None,65], 'c280':[0x80], 'e2':[None], 'e282':[None],
 'e241':[None,65], 'e28241':[None,65], 'e228a1':[None,40,None],
 'e08080':[None], 'eda080':[None], 'f0808080':[None], 'f4908080':[None],
 'f48fbfbf':[0x10ffff], 'f09f98':[None], 'efbfbd':[0xfffd],
 '0dff0a':[13,None,10], '0de2820a':[13,None,10], '0de08080c285':[13,None,0x85],
 'e20dc285':[None,13,0x85], '0d0d0a':[13,13,10],
 '0dc285':[13,0x85], 'efbbbf':[0xfeff],
}
ut16={
 '00':[None], 'fe':[None], 'ff':[None], 'd800':[None], 'dc00':[None],
 'd8000041':[None,65], 'd80000':[None,None], 'dc0000':[None,None],
 'd800d800dc00':[None,0x10000], 'd800dc0000':[0x10000,None],
 'feff0041':[65], 'fffe4100':[65], 'fefffeff0041':[0xfeff,65],
 'fffefffe4100':[0xfeff,65], 'feff':[], 'fffe':[], 'fffe00':[None],
 '0000':[0], 'ffff':[0xffff], 'dbffdfff':[0x10ffff],
 '000dd800000a':[13,None,10], '000dd8000085':[13,None,0x85],
 '000d000d000a':[13,13,10], '2029':[0x2029],
}
for h,scalars in ut8.items():decode_case('utf8',bytes.fromhex(h),scalars)
for h,scalars in ut16.items():decode_case('utf16',bytes.fromhex(h),scalars)
# Valid source scalars include each Unicode width, Latin1 endpoints, all EOL
# forms, a paragraph separator that must be preserved, and later BOM content.
texts=['','A','\x00','\x7f\x80\xff\u0100','\u07ff\u0800\ud7ff\ue000\uffff\U00010000\U0010ffff',
       '\ufeffA','A\ufeffB','\r\n\x85\r\x85\u2028\u2029','A\nB\rC\r\nD\x85E\r\x85F\u2028G\u2029H']
alphabet=[0,0x41,0x7f,0x80,0xff,0x100,0x7ff,0x800,0xd7ff,0xe000,0xfeff,0xffff,0x10000,0x1f600,0x10ffff,10,13,0x85,0x2028,0x2029]
texts+=[''.join(chr(rng.choice(alphabet)) for _ in range(rng.randrange(1,12))) for _ in range(18)]
for text in texts:
 for codec in codecs:
  for eol_index,eol in enumerate(eols):
   translated=text.replace('\n',endings[eol_index])
   for mode in modes:
    encoder='latin-1' if codec=='latin1' else 'utf-8' if codec=='utf8' else 'utf-16-be'
    try:expected=translated.encode(encoder,errors=mode if mode!='raise' else 'strict');bad=False
    except UnicodeEncodeError:expected=b'';bad=True
    row(f'(string->bytevector {text_source(text)} {transcoder(codec,eol,mode)})',expected,bad)
  if codec=='latin1':
   if all(ord(ch)<=255 for ch in text):decode_case(codec,text.encode('latin-1'),list(map(ord,text)))
  elif codec=='utf8':decode_case(codec,text.encode(),list(map(ord,text)))
  else:
   # A BOM-free BE payload beginning with U+FEFF is interpreted as a BOM.
   decode_case(codec,text.encode('utf-16-be'),list(map(ord,text[1:] if text.startswith('\ufeff') else text)))
   decode_case(codec,b'\xff\xfe'+text.encode('utf-16-le'),list(map(ord,text)))
# Every Latin1 byte is valid input; include all conversion-sensitive byte EOLs.
decode_case('latin1',bytes(range(256)),list(range(256)))
root=Path(__file__).parent
(root/'transcoders.tsv').write_text('; Independent Python codec bytes and explicit malformed/EOL policies.\n'+''.join('\t'.join(r)+'\n' for r in rows))
(root/'transcoder_decode.tsv').write_text('; codec0Latin1/1UTF8/2UTF16, EOL0LF/1CR/2CRLF/3NEL/4CRNEL/5LS/6none, mode0ignore/1raise/2replace, inputhex, expectedUTF8hex/error\n'+''.join('\t'.join(r)+'\n' for r in decode_rows))
print(json.dumps({'cases':len(rows),'expected_errors':sum(r[0]=='error' for r in rows),'decode_split_cases':len(decode_rows),'fixture_sha256':hashlib.sha256((root/'transcoders.tsv').read_bytes()).hexdigest()}))
