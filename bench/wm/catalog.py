"""Mock-WM suite catalog, checked against a separate Python state model."""
from pathlib import Path
import hashlib,importlib.util,json
from model import expected
from workloads import WORKLOADS

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('_shared_benchmark_catalog', ROOT/'bench/native/catalog.py')
shared = importlib.util.module_from_spec(spec);spec.loader.exec_module(shared)
SEEDS = (0, 1, 2, 3)
SCALING_CASES = ('wm-callback-chain', 'wm-focus-cycle')

def expected_values(name):
    return [expected(name.removeprefix('wm-'), seed) for seed in SEEDS]

def vile_source(case, root):
    setup = case['vile_setup'].replace('@FIXTURE_ROOT@', json.dumps(str(root/'bench/wm/fixtures')))
    return setup + '\n' + (root/case['source']).read_text()

def guile_wrapper(case, root):
    case = dict(case, guile_setup=case['guile_setup'].replace('@FIXTURE_ROOT@', json.dumps(str(root/'bench/wm/fixtures'))))
    return shared.guile_wrapper(case, root)

def validate_catalog(record, root):
    assert record['schema_version']==3 and record['seed_values']==list(SEEDS)
    assert len(record['cases'])==len(WORKLOADS)==12
    for path, digest in record['dependencies'].items():
        assert hashlib.sha256((root/path).read_bytes()).hexdigest()==digest,path
    common=(root/'bench/wm/common.scm').read_text()
    for case in record['cases']:
        category, body=WORKLOADS[case['name'].removeprefix('wm-')]
        assert case['category']==category and case['definitions']==common+'\n'+body
        assert case['expected_by_seed']==expected_values(case['name'])
        assert len(set(case['expected_by_seed']))==4
        assert case['batch_calls']==4 and case['warmup_calls']==5
        data=(case['definitions']+'\n'+shared.batch_source(case)).encode()
        assert (root/case['source']).read_bytes()==data,case['name']
        assert hashlib.sha256(data).hexdigest()==case['source_sha256'],case['name']

def generate():
    common=(HERE/'common.scm').read_text();cases=[]
    for name,(category,body) in WORKLOADS.items():
        name='wm-'+name;values=expected_values(name)
        case=dict(name=name,category=category,definitions=common+'\n'+body,
                  expected=values[0],expected_by_seed=values,batch_calls=4,warmup_calls=5,
                  source='bench/wm/'+name+'.scm',
                  vile_setup='(define wm-fixture-root @FIXTURE_ROOT@) (define wm-config-environment (interaction-environment))',
                  guile_setup='(define-module (vile benchmarks '+name+') #:use-module (guile))\n(define wm-fixture-root @FIXTURE_ROOT@) (define wm-config-environment (current-module))',
                  oracle='Independent Python dictionary-state model checks every state field and client geometry through the common checksum protocol.')
        data=(case['definitions']+'\n'+shared.batch_source(case)).encode()
        (ROOT/case['source']).write_bytes(data);case['source_sha256']=hashlib.sha256(data).hexdigest();cases.append(case)
    dependencies=[HERE/'common.scm',HERE/'model.py',HERE/'workloads.py',*sorted((HERE/'fixtures').glob('*.scm'))]
    record=dict(schema_version=3,suite='mock-window-manager-v1',seed_values=list(SEEDS),cases=cases,
                original_cases_path='bench/wm/model.py',original_cases_sha256=hashlib.sha256((HERE/'model.py').read_bytes()).hexdigest(),
                dependencies={str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in dependencies})
    (HERE/'cases.json').write_text(json.dumps(record,indent=2)+'\n');validate_catalog(record,ROOT)
    print('Generated and checked',len(cases),'WM cases with four seed oracles each.')

if __name__=='__main__':generate()
