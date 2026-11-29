module scheme

// Parent-suggested cross-feature hazard, independently traced in frozen118.
// Self-contained: no helpers/constants from another _test.v. No execution.
const tpf_review_fixture = '
(define tpf-data #u8(65 66 67 68)) (define tpf-index 0)
(define tpf-mode #f) (define tpf-saved #f) (define tpf-leave #f)
(define tpf-sets 0) (define tpf-closes 0)
(define (tpf-read b s n)
 (let ((count (min n (- (bytevector-length tpf-data) tpf-index))))
  (bytevector-copy! b s tpf-data tpf-index (+ tpf-index count))
  (set! tpf-index (+ tpf-index count)) count))
(define (tpf-write b s n) n)
(define (tpf-get)
 (if (eq? tpf-mode (quote get))
  (begin (set! tpf-mode #f)
   (call/cc (lambda (k) (set! tpf-saved k) (tpf-leave 77)))))
 tpf-index)
(define (tpf-set pos)
 (if (eq? tpf-mode (quote set))
  (begin (set! tpf-mode #f)
   (call/cc (lambda (k) (set! tpf-saved k) (tpf-leave 77)))))
 (set! tpf-sets (+ tpf-sets 1)) (set! tpf-index pos) (values 1 2))
(define (tpf-close) (set! tpf-closes (+ tpf-closes 1)))'

fn tpf_review_case(mode string) {
	mut vm := new()
	vm.eval(tpf_review_fixture) or { panic(err.msg()) }
	p := vm.make_custom_binary_input_output_port('deferred-close-transfer',
		vm.lookup('tpf-read') or { panic(err.msg()) },
		vm.lookup('tpf-write') or { panic(err.msg()) },
		vm.lookup('tpf-get') or { panic(err.msg()) }, vm.lookup('tpf-set') or { panic(err.msg()) },
		vm.lookup('tpf-close') or { panic(err.msg()) },
		read_size: 1
	) or { panic(err.msg()) }
	vm.define('tpf-p', p) or { panic(err.msg()) }
	assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == 65
	assert (vm.eval('(set! tpf-mode (quote ${mode}))
 (call/cc (lambda (leave) (set! tpf-leave leave) (close-input-port tpf-p)))') or { panic(err.msg()) }).whole() == 77
	assert (vm.eval('(and (input-port-open? tpf-p) (output-port-open? tpf-p))') or { panic(err.msg()) }).is_true()
	// Neither getter variant nor setter-before-sideeffect variant moved the
	// physical cursor: A remains unread exactly once in the original buffer.
	assert (vm.lookup('tpf-index') or { panic(err.msg()) }).whole() == 1
	view := vm.eval('(define tpf-view
 (transcoded-port tpf-p (make-transcoder (utf-8-codec) (eol-style none))))
 tpf-view') or { panic(err.msg()) }
	assert !(vm.eval('(or (input-port-open? tpf-p) (output-port-open? tpf-p))') or { panic(err.msg()) }).is_true()
	// Reentering the stale closing lease must fail before it rewinds a source,
	// clears NEW adapter buffers, or claims that new facade's physical closer.
	if _ := vm.eval('(tpf-saved 0)') {
		assert false
	} else {
		assert !is_control_transfer(err), err.msg()
	}
	assert (vm.lookup('tpf-sets') or { panic(err.msg()) }).whole() == 0
	assert (vm.lookup('tpf-closes') or { panic(err.msg()) }).whole() == 0
	assert (vm.read_string(view, 4) or { panic(err.msg()) }).text() == 'ABCD'
	assert (vm.eval('(and (input-port-open? tpf-view) (output-port-open? tpf-view))') or { panic(err.msg()) }).is_true()
	vm.close_port(view) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert (vm.lookup('tpf-closes') or { panic(err.msg()) }).whole() == 1
	assert vm.active.len == 0
}

fn test_tpf_review_old_deferred_getter_close_cannot_release_transferred_text_adapter() {
	tpf_review_case('get')
}

fn test_tpf_review_old_deferred_setter_close_cannot_seek_or_release_transferred_text_adapter() {
	tpf_review_case('set')
}
