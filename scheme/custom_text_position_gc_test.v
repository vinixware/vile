module scheme

// Getter tokens deliberately have no registry/global owner. A self-cycle does
// not keep an unreachable object alive; only the port/snapshot's coordinate
// Values should retain these opaque graphs across collections and half-close.
fn test_text_position_cyclic_unregistered_origins_survive_snapshot_and_input_close_gc() {
	mut vm := new()
	p := vm.eval('(define source (string-copy "#falsX_")) (define cursor 0) (define closes 0)
 (define p (make-custom-textual-input/output-port "gc-origins"
  (lambda (b s n)
   (let ((count (min n 1 (- (string-length source) cursor))))
    (string-copy! b s source cursor (+ cursor count))
    (set! cursor (+ cursor count)) count))
  (lambda (b s n) (string-copy! source cursor b s (+ s n)) (set! cursor (+ cursor n)) n)
  (lambda () (let ((raw (vector cursor #f))) (vector-set! raw 1 raw) raw))
  (lambda (raw) (if (not (eq? raw (vector-ref raw 1))) (car 0))
   (set! cursor (vector-ref raw 0)))
  (lambda () (set! closes (+ closes 1))))) p') or { panic(err.msg()) }
	assert !(vm.read(p) or { panic(err.msg()) }).is_true()
	saved := vm.port_position(p) or { panic(err.msg()) }
	assert (vm.read_string(p, 3) or { panic(err.msg()) }).text() == 'als'
	vm.close_input_port(p) or { panic(err.msg()) }
	for replacement in ['Y', 'Z'] {
		// Drop the evaluator's temporary roots, then collect opaque vectors
		// that can no longer be reached through the closed input facet.
		vm.eval('(do ((i 0 (+ i 1))) ((= i 3000)) (make-vector 64 i))') or { panic(err.msg()) }
		gc_collect()
		gc_collect()
		vm.set_port_position(p, saved) or { panic(err.msg()) }
		vm.define('replacement', string_value(replacement)) or { panic(err.msg()) }
		vm.eval('(put-string p replacement)') or { panic(err.msg()) }
	}
	assert (vm.lookup('source') or { panic(err.msg()) }).text() == '#fZlsX_'
	assert !(vm.eval('(input-port-open? p)') or { panic(err.msg()) }).is_true()
	assert (vm.eval('(output-port-open? p)') or { panic(err.msg()) }).is_true()
	vm.close_port(p) or { panic(err.msg()) }
	assert (vm.lookup('closes') or { panic(err.msg()) }).whole() == 1
	assert vm.active.len == 0
}
