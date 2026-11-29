#!/usr/bin/env python3
"""Verify or regenerate pinned Unicode17 data offline; normal builds do neither."""
from pathlib import Path
import argparse,hashlib,json,os,shutil,subprocess,tempfile
HERE=Path(__file__).resolve().parent
ROOT=HERE.parent.parent
parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--write',action='store_true');args=parser.parse_args()
for name,metadata in json.loads((HERE/'data-manifest.json').read_text())['files'].items():
 assert hashlib.sha256((HERE/'data'/name).read_bytes()).hexdigest()==metadata['sha256'],name
def props(name):
 rows=[]
 for line in (HERE/'data'/name).read_text().splitlines():
  line=line.split('#')[0].strip()
  if not line:continue
  span,prop,*_=map(str.strip,line.split(';'))
  lo,hi=(span.split('..') if '..' in span else [span,span]);rows.append((int(lo,16),int(hi,16),prop))
 return rows
fold=[];full=[]
for line in (HERE/'data/CaseFolding.txt').read_text().splitlines():
 line=line.split('#')[0].strip()
 if not line:continue
 cp,status,mapping,*_=map(str.strip,line.split(';'));mapping=[int(x,16) for x in mapping.split()]
 if status in ['C','S']:assert len(mapping)==1;fold.extend([int(cp,16),mapping[0]])
 if status in ['C','F']:full.append(mapping)
assert max(map(len,full))==3
alpha=[x for row in props('DerivedCoreProperties.txt') if row[2]=='Alphabetic' for x in row[:2]]
# Merge adjacent spans so counts/storage do not depend on source comments.
def merged(values):
 result=[]
 for a,b in zip(values[::2],values[1::2]):
  if result and a==result[-1]+1:result[-1]=b
  else:result.extend([a,b])
 return result
alpha=merged(alpha)
space=merged([x for row in props('PropList.txt') if row[2]=='White_Space' for x in row[:2]])
ucd=[row.split(';') for row in (HERE/'data/UnicodeData.txt').read_text().splitlines()]
zeros=[int(row[0],16) for row in ucd if row[2]=='Nd' and row[6]=='0']
assert len(fold)==3024 and len(alpha)==1522 and len(space)==20 and len(zeros)==77
text='module scheme\n\n// Generated from the pinned Unicode17 UCD in tools/unicode/data.\n// Regenerate/verify with tools/unicode/generate.py; arrays are immutable.\n// vfmt off\nconst unicode_fold_max = 3\n'
for name,values in [('unicode_simple_folds',fold),('unicode_alphabetic_ranges',alpha),('unicode_white_space_ranges',space),('unicode_decimal_starts',zeros)]:
 text+=f'const {name} = [u32(0x{values[0]:x}),\n'+''.join('    '+', '.join(f'0x{x:x}' for x in values[i:i+8])+',\n' for i in range(1,len(values),8))+']!\n'
outputs={ROOT/'scheme/unicode_data.v':text.encode()}
with tempfile.TemporaryDirectory(prefix='vile-unicode-gen-') as tmp:
 p=Path(tmp);shutil.copytree(HERE/'libgrapheme',p,dirs_exist_ok=True);shutil.copytree(HERE/'data',p/'data')
 subprocess.run(['make','gen/case.h','gen/word.h'],cwd=p,check=True,stdout=subprocess.DEVNULL)
 for name in ['case','word']:outputs[ROOT/f'thirdparty/libgrapheme/gen/{name}.h']=(p/f'gen/{name}.h').read_bytes()
for path,data in outputs.items():
 if args.write:path.write_bytes(data)
 else:assert path.read_bytes()==data,f'{path} differs; regenerate with --write'
print(f'Unicode17: {len(fold)//2} simple folds, {len(alpha)//2} Alphabetic ranges, {len(space)//2} White_Space ranges, {len(zeros)} digit blocks; full fold max3. Generated files match.')
# Small independent golden checksums cover the entire Unicode scalar space.
# Expected values are computed from official input records, not runtime output.
from array import array
category_names=['Cn','Lu','Ll','Lt','Lm','Lo','Mn','Mc','Me','Nd','Nl','No','Pc','Pd','Ps','Pe','Pi','Pf','Po','Sm','Sc','Sk','So','Zs','Zl','Zp','Cc','Cf','Cs','Co']
category=array('B',[0])*0x110000;digit=array('B',[0])*0x110000
maps=[{}, {}, {}];first=None
for row in ucd:
 cp=int(row[0],16);cat=category_names.index(row[2])
 if row[1].endswith(', First>'):first=cp
 elif row[1].endswith(', Last>'):
  category[first:cp+1]=array('B',[cat])*(cp-first+1);first=None
 else:category[cp]=cat
 if row[2]=='Nd':digit[cp]=int(row[6])+1
 for i,col in enumerate([12,13,14]):
  if row[col]:maps[i][cp]=int(row[col],16)
flags=array('B',[0])*0x110000
for name,bit in [('Alphabetic',1),('Uppercase',2),('Lowercase',4)]:
 for a,b,prop in props('DerivedCoreProperties.txt'):
  if prop==name:
   for cp in range(a,b+1):flags[cp]|=bit
for a,b,prop in props('PropList.txt'):
 if prop=='White_Space':
  for cp in range(a,b+1):flags[cp]|=8
for cp,cat in enumerate(category):
 if cat==3:flags[cp]|=16
fold_map=dict(zip(fold[::2],fold[1::2]));names=['upper','lower','title','fold','properties','category','digit'];hashes=[0xcbf29ce484222325]*7
for cp in range(0x110000):
 values=[m.get(cp,cp) for m in maps]+[fold_map.get(cp,cp),flags[cp],category[cp],digit[cp]]
 for i,value in enumerate(values):hashes[i]=((hashes[i]^value)*0x100000001b3)&((1<<64)-1)
golden=json.dumps({'version':'17.0.0',**{k:str(v) for k,v in zip(names,hashes)}},indent=2).encode()+b'\n'
path=ROOT/'scheme/testdata/unicode17-scalar-hashes.json'
if args.write:path.write_bytes(golden)
else:assert path.read_bytes()==golden
