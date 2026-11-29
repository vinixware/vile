"""Independent signed64 multiplication oracles, computed with Python integers."""
from pathlib import Path
import random

root=Path(__file__).resolve().parent
boundaries=[-(1<<63),-(1<<63)+1,-(1<<62),-3037000500,-3037000499,
            -2,-1,0,1,2,3037000499,3037000500,1<<62,(1<<63)-2,(1<<63)-1]
pairs={(a,b) for a in boundaries for b in boundaries}
for k in range(64):
    for delta in [-1,0,1]:
        for sign in [-1,1]:
            a=sign*((1<<k)+delta)
            if -(1<<63)<=a<(1<<63):
                for b in [-3,-2,-1,0,1,2,3]:pairs.add((a,b))
rng=random.Random(393001)
for _ in range(4096):
    ka=rng.randrange(1,65);kb=rng.randrange(1,65)
    a=rng.randrange(-(1<<(ka-1)),1<<(ka-1))
    b=rng.randrange(-(1<<(kb-1)),1<<(kb-1))
    pairs.add((a,b))
rows=['# Independent Python integer products; seed393001; original signed64 operands.',
      '# a\tb\tproduct\trepresentation']
for a,b in sorted(pairs):
    product=a*b
    kind='integer' if -(1<<63)<=product<(1<<63) else 'big_integer'
    rows.append(f'{a}\t{b}\t{product}\t{kind}')
fixture=root/'small_product393.tsv';fixture.write_text('\n'.join(rows)+'\n')
print('Wrote',len(pairs),'independent product pairs',flush=True)
