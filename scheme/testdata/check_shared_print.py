import pathlib,random,subprocess,sys
binary=str(pathlib.Path(sys.argv[1]).absolute())
rng=random.Random(0x715E)
expected=[];written=[]
def atom(x):return '()' if x is None else str(x)
def signature(nodes):
    seen={}
    def walk(value):
        if not isinstance(value,tuple):return '(atom '+atom(value)+')'
        idx=value[1]
        if idx in seen:return '(ref '+str(seen[idx])+')'
        serial=len(seen);seen[idx]=serial
        kind,items=nodes[idx]
        return '('+kind+' '+str(serial)+(' '+' '.join(map(walk,items)) if items else '')+')'
    return walk(('ref',0))
for case in range(200):
    size=rng.randrange(1,18)
    nodes=[]
    for i in range(size):
        kind=rng.choice(['pair','vector'])
        count=2 if kind=='pair' else rng.randrange(5)
        items=[('ref',rng.randrange(size)) if rng.random()<.7 else rng.choice([None,-1,0,1,42]) for _ in range(count)]
        nodes.append((kind,items))
    source=[]
    for i,(kind,items) in enumerate(nodes):
        source.append(f'(define n{i} '+('(cons #f #f)' if kind=='pair' else f'(make-vector {len(items)} #f)')+')')
    def expression(x):return 'n'+str(x[1]) if isinstance(x,tuple) else "'()" if x is None else str(x)
    for i,(kind,items) in enumerate(nodes):
        for j,item in enumerate(items):
            source.append(f'({["set-car!","set-cdr!"][j]} n{i} {expression(item)})' if kind=='pair' else f'(vector-set! n{i} {j} {expression(item)})')
    source.append('(write-shared n0) (newline)')
    r=subprocess.run([binary,'-e',' '.join(source)],capture_output=True,text=True,timeout=20)
    assert r.returncode==0 and not r.stderr,(case,r.stderr)
    written.append(r.stdout.strip());expected.append(signature(nodes))
guile=r'''
(use-modules (srfi srfi-38))
(define (signature root)
  (let ((seen (make-hash-table)) (next 0))
    (define (walk x)
      (if (or (pair? x) (vector? x))
          (let ((found (hashq-ref seen x)))
            (if found (list 'ref found)
                (let ((id next))
                  (set! next (+ next 1)) (hashq-set! seen x id)
                  (if (pair? x)
                      (let* ((head (walk (car x))) (tail (walk (cdr x))))
                        (list 'pair id head tail))
                      (cons 'vector (cons id
                        (let loop ((i 0) (items '()))
                          (if (= i (vector-length x)) (reverse items)
                              (let ((item (walk (vector-ref x i))))
                                (loop (+ i 1) (cons item items)))))))))))
          (list 'atom x)))
    (walk root)))
(let loop ()
  (let ((x (read-with-shared-structure)))
    (unless (eof-object? x)
      (write (signature x)) (newline) (loop))))
'''
r=subprocess.run(['guile','--no-auto-compile','-c',guile],input='\n'.join(written)+'\n',capture_output=True,text=True,timeout=30)
assert r.returncode==0,r.stderr
actual=r.stdout.splitlines()
assert len(actual)==len(expected),(len(actual),len(expected),r.stderr)
for i,(a,b) in enumerate(zip(actual,expected)):
    assert a==b,(i,written[i],a,b)
print(f'{len(expected)} generated graphs preserved identity and cycles through independent Guile reader')
