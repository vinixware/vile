module scheme

fn io_catalog_expect(value Value, expected string) {
	actual := write(value) or { panic(err.msg()) }
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_selected_io_custom_constructors_and_halfclose_exports_keep_pristine_identity() {
	names := ['make-custom-binary-input-port', 'make-custom-binary-output-port',
		'make-custom-binary-input/output-port', 'make-custom-textual-input-port',
		'make-custom-textual-output-port', 'make-custom-textual-input/output-port', 'input-port-open?',
		'output-port-open?', 'close-input-port', 'close-output-port']
	mut vm := new()
	mut originals := []Value{cap: names.len}
	for name in names {
		originals << vm.lookup(name) or { panic(err.msg()) }
		vm.define(name, integer(0)) or { panic(err.msg()) }
	}
	vm.eval('(import (prefix (rnrs io ports) r:) (prefix (vile io ports) v:))') or { panic(err.msg()) }
	for index, name in names {
		for prefix in ['r:', 'v:'] {
			imported := vm.lookup(prefix + name) or { panic(err.msg()) }
			if !eqv(imported, originals[index]) {
				panic('${prefix}${name}: lost pristine identity')
			}
		}
	}
	if _ := vm.eval('(set! r:make-custom-binary-output-port 0)') {
		panic('imported constructor location must remain immutable')
	}
	io_catalog_expect(vm.eval('(let ((p (r:make-custom-binary-output-port "renamed"
	 (lambda (b s n) n) #f #f #f)))
	 (v:close-output-port p) (list (r:output-port? p) (r:output-port-open? p)))') or { panic(err.msg()) }, '(#t #f)')
}

fn test_selected_io_all_six_custom_constructors_execute_in_both_frontends() {
	scheme_source := '(import (prefix (rnrs io ports) io:))
	 (define closes 0) (define (done) (set! closes (+ closes 1)))
	 (define (rx b s n) (bytevector-u8-set! b s 65) 1)
	 (define (rt b s n) (string-set! b s #\\A) 1)
	 (define (tx b s n) n)
	 (define bi (io:make-custom-binary-input-port "bi" rx #f #f done))
	 (define bo (io:make-custom-binary-output-port "bo" tx #f #f done))
	 (define bc (io:make-custom-binary-input/output-port "bc" rx tx #f #f done))
	 (define ti (io:make-custom-textual-input-port "ti" rt #f #f done))
	 (define to (io:make-custom-textual-output-port "to" tx #f #f done))
	 (define tc (io:make-custom-textual-input/output-port "tc" rt tx #f #f done))
	 (define result (list (io:get-u8 bi) (io:get-u8 bc)
	  (char->integer (io:get-char ti)) (char->integer (io:get-char tc))))
	 (io:put-u8 bo 65) (io:put-u8 bc 65) (io:put-string to "λ") (io:put-char tc #\\A)
	 (for-each io:close-port (list bi bo bc ti to tc)) (append result (list closes))'
	vile_source := 'import(prefix((vile,io,ports),io:))
	 closes := 0
	 done() := { closes = closes + 1 }
	 rx(b,s,n) := { bytevector-u8-set!(b,s,65), 1 }
	 rt(b,s,n) := { string-set!(b,s,#\\A), 1 }
	 tx(b,s,n) := n
	 bi := io:make-custom-binary-input-port("bi",rx,#f,#f,done)
	 bo := io:make-custom-binary-output-port("bo",tx,#f,#f,done)
	 bc := |io:make-custom-binary-input/output-port|("bc",rx,tx,#f,#f,done)
	 ti := io:make-custom-textual-input-port("ti",rt,#f,#f,done)
	 to := io:make-custom-textual-output-port("to",tx,#f,#f,done)
	 tc := |io:make-custom-textual-input/output-port|("tc",rt,tx,#f,#f,done)
	 result := list(io:get-u8(bi),io:get-u8(bc),char->integer(io:get-char(ti)),char->integer(io:get-char(tc)))
	 io:put-u8(bo,65)
	 io:put-u8(bc,65)
	 io:put-string(to,"λ")
	 io:put-char(tc,#\\A)
	 for-each(io:close-port,list(bi,bo,bc,ti,to,tc))
	 append(result,list(closes))'
	mut scheme_vm := new()
	io_catalog_expect(scheme_vm.eval(scheme_source) or { panic(err.msg()) }, '(65 65 65 65 6)')
	mut vile_vm := new()
	io_catalog_expect(vile_vm.eval_alt(vile_source) or { panic(err.msg()) }, '(65 65 65 65 6)')
}

fn test_selected_io_renamed_constructor_reexports_use_r7rs_library_namespaces() {
	mut vm := new()
	value := vm.eval('(define-library (example custom-output)
	 (export run)
	 (import (scheme base) (rename (only (rnrs io ports) make-custom-binary-output-port put-u8)
	  (make-custom-binary-output-port create) (put-u8 send)))
	 (begin (define (run)
	  (let ((count 0))
	   (let ((p (create "private" (lambda (b s n) (set! count (+ count n)) n) #f #f #f)))
	    (send p 65) (send p 66) (close-port p) count)))))
	 (import (example custom-output)) (run)') or { panic(err.msg()) }
	io_catalog_expect(value, '2')
}
