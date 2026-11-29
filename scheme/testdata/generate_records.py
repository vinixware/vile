"""Independent default-record hierarchy, field-layout and inspection oracle.
Run: python3 scheme/testdata/generate_records.py [output.tsv]
Protocol/continuation/hygiene regressions are separate semantic tests.
"""
from pathlib import Path
import random,sys
rng=random.Random(63017);rows=[];operations=0
for case in range(120):
 depth=rng.randrange(1,9);types=[];fields=[];program=[];checks=[];expected=[];opaque=False
 for level in range(depth):
  name=f'g{case}-t{level}';own=[(f'f{i%2}',bool(rng.getrandbits(1))) for i in range(rng.randrange(0,6))]
  requested=bool(rng.randrange(5)==0);opaque|=requested
  parent=types[-1] if types else '#f';uid=f"'uid{case}" if level==0 and case%3==0 else '#f'
  spec=' '.join(f"({'mutable' if mutable else 'immutable'} {name})" for name,mutable in own)
  program.append(f"(define {name} (make-record-type-descriptor '{name} {parent} {uid} #f {'#t' if requested else '#f'} '#({spec})))")
  types.append(name);fields.append(own)
  checks +=[f'(record-type-field-names {name})',f'(record-type-opaque? {name})',f'(record-type-generative? {name})']
  expected+=['#('+' '.join(f for f,_ in own)+')','#t' if opaque else '#f','#f' if uid!='#f' else '#t']
  if level:checks +=[f'(eq? (record-type-parent {name}) {parent})'];expected+=['#t']
  if uid!='#f':
   program.append(f"(define alias{case} (make-record-type-descriptor 'informational-name {parent} {uid} #f {'#t' if requested else '#f'} '#({spec})))")
   checks +=[f'(eq? alias{case} {name})'];expected+=['#t']
 flat=[rng.randrange(-10000,10001) for own in fields for _ in own]
 record=f'r{case}';program +=[f'(define {record} ((record-constructor (make-record-constructor-descriptor {types[-1]} #f #f)) '+' '.join(map(str,flat))+'))']
 offset=0
 for rtd,own in zip(types,fields):
  checks +=[f'((record-predicate {rtd}) {record})'];expected+=['#t']
  for index,(field,mutable) in enumerate(own):
   if mutable and (index+case)%2==0:
    flat[offset+index]+=1000;program.append(f'((record-mutator {rtd} {index}) {record} {flat[offset+index]})')
   checks +=[f'((record-accessor {rtd} {index}) {record})',f'(record-field-mutable? {rtd} {index})'];expected +=[str(flat[offset+index]),'#t' if mutable else '#f']
  offset+=len(own)
 checks +=[f'(record? {record})'];expected+=['#f' if opaque else '#t']
 if not opaque:checks +=[f'(eq? (record-rtd {record}) {types[-1]})'];expected+=['#t']
 program+=['(list '+' '.join(checks)+')'];rows.append((' '.join(program),'('+' '.join(expected)+')'));operations+=len(checks)
out=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).with_name('records.tsv')
out.write_text('; Independent Python record hierarchy/field model.\n'+'\n'.join(s+'\t'+e for s,e in rows)+'\n')
print(f'{len(rows)} programs; {operations} modeled observations; {out}')
