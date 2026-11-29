module scheme

const zero_text_fixture = '
(define tpr-text "") (define tpr-cursor 0) (define tpr-stride 1)
(define tpr-reads 0) (define tpr-writes 0) (define tpr-gets 0) (define tpr-sets 0)
(define tpr-closes 0) (define tpr-tokens (quote ())) (define tpr-serial 0)
(define tpr-buffer #f) (define tpr-last-get -1) (define tpr-read-origins (quote ()))
(define tpr-check-origin #f) (define tpr-stale-origin #f)
(define tpr-raw-false #f) (define tpr-false-sets 0)
(define tpr-fail-set #f) (define tpr-read-problem 0) (define tpr-after-seek #f)
(define tpr-cap-read-at -1) (define tpr-read-k #f) (define tpr-read-escape #f)
(define tpr-cap-get #f) (define tpr-get-k #f) (define tpr-get-token #f)
(define tpr-leave #f)
(define (tpr-rx b s n)
 (set! tpr-buffer b)
 (cond ((and tpr-after-seek (= tpr-read-problem 1)) (car 0))
  ((and tpr-after-seek (= tpr-read-problem 2)) 0)
  (else
   (set! tpr-reads (+ tpr-reads 1))
   (if (and tpr-check-origin (not (= tpr-last-get tpr-cursor)))
    (set! tpr-stale-origin #t))
   (set! tpr-read-origins (cons tpr-cursor tpr-read-origins))
   (let ((count (min n tpr-stride (- (string-length tpr-text) tpr-cursor))))
    (string-copy! b s tpr-text tpr-cursor (+ tpr-cursor count))
    (set! tpr-cursor (+ tpr-cursor count))
    (if (= tpr-cursor tpr-cap-read-at)
     (begin (set! tpr-cap-read-at -1)
      (call/cc (lambda (k) (set! tpr-read-k k)
       (if tpr-read-escape (tpr-leave 77) count)))) count)))))
(define (tpr-tx b s n)
 (set! tpr-writes (+ tpr-writes 1))
 (string-copy! tpr-text tpr-cursor b s (+ s n))
 (set! tpr-cursor (+ tpr-cursor n)) n)
(define (tpr-get)
 (set! tpr-gets (+ tpr-gets 1))
 (set! tpr-last-get tpr-cursor)
 (set! tpr-serial (+ tpr-serial 1))
 (let ((token (if (and tpr-raw-false (= tpr-cursor 0)) #f
               (cons tpr-cursor tpr-serial))))
  (set! tpr-tokens (cons token tpr-tokens))
  (if tpr-cap-get
   (begin (set! tpr-cap-get #f)
    (call/cc (lambda (k) (set! tpr-get-k k) (set! tpr-get-token token) token)))
   token)))
(define (tpr-set token)
 (if (not (memq token tpr-tokens)) (car 0))
 (set! tpr-sets (+ tpr-sets 1))
 (if tpr-fail-set (car 0))
 (if (eq? token #f) (set! tpr-false-sets (+ tpr-false-sets 1)))
 (set! tpr-cursor (if (eq? token #f) 0 (car token)))
 (set! tpr-after-seek #t) (values 10 20))
(define (tpr-close) (set! tpr-closes (+ tpr-closes 1)))'

fn zero_text_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn zero_text_print(mut vm VM, source string) string {
	return write(zero_text_eval(mut vm, source)) or { panic(err.msg()) }
}

fn zero_text_make(mut vm VM, source string, stride int, read_size int, getter bool, setter bool) Value {
	vm.eval(zero_text_fixture) or { panic(err.msg()) }
	vm.define('tpr-text', string_value(source)) or { panic(err.msg()) }
	vm.define('tpr-stride', integer(stride)) or { panic(err.msg()) }
	vm.eval('(set! tpr-text (string-copy tpr-text))') or { panic(err.msg()) }
	p := vm.make_custom_textual_input_output_port('tpr-independent',
		vm.lookup('tpr-rx') or { panic(err.msg()) }, vm.lookup('tpr-tx') or { panic(err.msg()) },
		if getter { vm.lookup('tpr-get') or { panic(err.msg()) } } else { boolean(false) },
		if setter { vm.lookup('tpr-set') or { panic(err.msg()) } } else { boolean(false) },
		vm.lookup('tpr-close') or { panic(err.msg()) },
		read_size: read_size
	) or { panic(err.msg()) }
	vm.define('tpr-p', p) or { panic(err.msg()) }
	return p
}

fn zero_text_clean(vm &VM, p Value) {
	assert vm.active.len == 0
	assert !p.input_pointer().busy && !p.output_pointer().busy
	resource := custom_port_resource(p)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn test_text_zero_reads_are_observational_during_escaped_hidden_replay() {
	mut vm := new()
	p := zero_text_make(mut vm, 'ABCDEFGH', 4, 4, true, true)
	vm.read_char(p) or { panic(err.msg()) }
	assert zero_text_print(mut vm, '(set! tpr-cap-read-at 1) (set! tpr-read-escape #t)
 (call/cc (lambda (k) (set! tpr-leave k) (put-string tpr-p "X")))') == '77'
	before := zero_text_print(mut vm, '(list tpr-reads tpr-gets tpr-sets tpr-writes)')
	assert (vm.read_string(p, 0) or { panic(err.msg()) }).text() == ''
	assert zero_text_eval(mut vm, '(get-string-n tpr-p 0)').text() == ''
	assert zero_text_print(mut vm, '(define target (string-copy "ZZ")) (get-string-n! tpr-p target 1 0)') == '0'
	assert zero_text_print(mut vm, '(list tpr-reads tpr-gets tpr-sets tpr-writes)') == before
	assert zero_text_print(mut vm, 'target') == '"ZZ"'
	zero_text_eval(mut vm, '(tpr-read-k 1)')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AXCDEFGH'
	zero_text_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_text_zero_reads_do_not_invalidate_pending_datum_probe_or_callback_stamp() {
	mut vm := new()
	p := zero_text_make(mut vm, '#trX', 1, 1, true, true)
	assert zero_text_print(mut vm, '(set! tpr-cap-read-at 3) (set! tpr-read-escape #t)
 (call/cc (lambda (k) (set! tpr-leave k) (get-datum tpr-p)))') == '77'
	before := zero_text_print(mut vm, '(list tpr-reads tpr-gets tpr-sets tpr-writes)')
	assert (vm.read_string(p, 0) or { panic(err.msg()) }).text() == ''
	assert zero_text_eval(mut vm, '(get-string-n tpr-p 0)').text() == ''
	assert zero_text_print(mut vm, '(define target (string-copy "ZZ")) (get-string-n! tpr-p target 0 0)') == '0'
	assert zero_text_print(mut vm, '(list tpr-reads tpr-gets tpr-sets tpr-writes)') == before
	assert zero_text_eval(mut vm, '(string-set! tpr-buffer 0 #\\r) (tpr-read-k 1)').is_true()
	assert (vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'rX'
	zero_text_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}
