"""Replay independent bytevector fixtures through a supplied CLI executable."""
import pathlib,subprocess,sys,json,struct,math,hashlib
if len(sys.argv) not in [2,3]:raise SystemExit('usage: check_bytevector_typed.py BINARY [REPORT_JSON]')
binary=str(pathlib.Path(sys.argv[1]).resolve());fixture=pathlib.Path(__file__).with_name('bytevector_typed.tsv')
rows=[line.split('\t') for line in fixture.read_text().splitlines() if line and not line.startswith(';')]
valid=[r for r in rows if r[0]!='error'];errors=[r for r in rows if r[0]=='error']
for start in range(0,len(valid),32):
 batch=valid[start:start+32];cmd=[binary,'-s']
 for _,source,_ in batch:cmd+=['-e',source]
 run=subprocess.run(cmd,text=True,capture_output=True,timeout=30)
 assert run.returncode==0 and not run.stderr,(run.stderr,batch)
 actual=run.stdout.splitlines();assert len(actual)==len(batch),(actual,batch)
 for (kind,source,expected),text in zip(batch,actual):
  if kind=='text':assert text==expected,(source,text,expected)
  elif expected=='nan':assert text in ['+nan.0','-nan.0'],(source,text)
  else:
   x={'+inf.0':math.inf,'-inf.0':-math.inf}.get(text)
   if x is None:x=float(text)
   bits=struct.unpack('>Q',struct.pack('>d',x))[0]
   assert bits==int(expected),(source,bits,expected)
for _,source,_ in errors:
 run=subprocess.run([binary,'-s','-e',source],text=True,capture_output=True,timeout=10)
 assert run.returncode!=0 and run.stderr,(source,run.stdout)
report={'status':'passed','fixture_cases':len(rows),'successful_results':len(valid),'expected_errors':len(errors),'binary_sha256':hashlib.sha256(pathlib.Path(binary).read_bytes()).hexdigest(),'fixture_sha256':hashlib.sha256(fixture.read_bytes()).hexdigest(),'scope':'Manual CLI fixture replay; separate from committed V test-function counts.'}
if len(sys.argv)==3:pathlib.Path(sys.argv[2]).write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report))
