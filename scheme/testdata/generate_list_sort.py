"""Independent stable-order fixtures from Python's sort; no Vile implementation logic."""
import pathlib
import random
rng=random.Random(0x601157)
cases=[[],[1],[2,1],[1,1],[3,1,2,1,3],list(range(64)),list(range(63,-1,-1)),[0]*128]
cases += [[rng.randrange(-16,17) for _ in range(rng.randrange(2,258))] for _ in range(120)]
cases += [[rng.randrange(-64,65) for _ in range(4096)]]
rows=[]
for keys in cases:
    ascending=sorted(range(len(keys)),key=keys.__getitem__)
    descending=sorted(range(len(keys)),key=lambda i:-keys[i])
    rows.append('\t'.join(','.join(map(str,values)) for values in [keys,ascending,descending]))
pathlib.Path(__file__).with_name('list_sort.tsv').write_text('\n'.join(rows)+'\n')
