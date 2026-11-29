module main

import crypto.sha256
import os
import reader
import time

struct AltReadCase {
	name string
	unit string
}

fn main() {
	size := if os.args.len > 1 { os.args[1].int() } else { 262144 }
	samples := if os.args.len > 2 { os.args[2].int() } else { 11 }
	if size < 128 || samples < 1 || samples > 101 || samples % 2 == 0 {
		panic('usage: alt_reader [bytes>=128] [odd samples 1..101] [--for]')
	}
	mut cases := [
		AltReadCase{'identifiers', 'alpha beta gamma delta\n'},
		AltReadCase{'calls', 'f(alpha,g(beta),h(gamma,delta))\n'},
		AltReadCase{'infix', 'result:=a+b*c<d && !flag\n'},
		AltReadCase{'vectors', '[alpha,42,fn(x){x+1},[beta,gamma]]\n'},
		AltReadCase{'control', 'if x>0 {while y<10 {y=y+1}} else {fn(z){z*z}(2)}\n'},
		AltReadCase{'for-calls', 'for(1,2,3)\n'},
	]
	if os.args.contains('--for') {
		cases << AltReadCase{'for-loops', 'for(i:=0,i<10,i=i+1){total=total+i}\n'}
	}
	for c in cases {
		source := c.unit.repeat(size / c.unit.len + 1)
		warm := reader.read_alt(source) or { panic(err.msg()) }
		mut times := []u64{len: samples}
		for i in 0 .. samples {
			start := time.sys_mono_now()
			doc := reader.read_alt(source) or { panic(err.msg()) }
			times[i] = time.sys_mono_now() - start
			if doc.forms.len != warm.forms.len || doc.arena.len() != warm.arena.len() {
				panic('inconsistent reader result for ${c.name} in sample ${i}')
			}
		}
		times.sort()
		println('{"case":"${c.name}","sha256":"${sha256.hexhash(source)}","bytes":${source.len},"nodes":${warm.arena.len()},"forms":${warm.forms.len},"samples":${samples},"read_ns":${times[samples / 2]}}')
	}
}
