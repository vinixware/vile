module scheme

const binary_position_replay_fixture = '
(define data (bytevector 65 66 67 68 69 70))
(define cursor 0) (define origin 0)
(define reads 0) (define writes 0) (define gets 0) (define sets 0)
(define closes 0) (define fail-get #f) (define fail-set #f)
(define (rx b s n)
 (set! reads (+ reads 1))
 (let ((count (min n (- (bytevector-length data) cursor))))
  (do ((i 0 (+ i 1))) ((= i count))
   (bytevector-u8-set! b (+ s i) (bytevector-u8-ref data (+ cursor i))))
  (set! cursor (+ cursor count)) count))
(define (tx b s n)
 (set! writes (+ writes 1))
 (do ((i 0 (+ i 1))) ((= i n))
  (bytevector-u8-set! data (+ cursor i) (bytevector-u8-ref b (+ s i))))
 (set! cursor (+ cursor n)) n)
(define (getter) (set! gets (+ gets 1))
 (if fail-get (car 0) (+ origin cursor)))
(define (setter pos) (set! sets (+ sets 1))
 (if fail-set (car 0) (set! cursor (- pos origin))) (values 1 2))
(define (closer) (set! closes (+ closes 1)))
(define (make-p g s)
 (make-custom-binary-input/output-port "positioned" rx tx
  (if g getter #f) (if s setter #f) closer))'

fn binary_replay_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_binary_duplex_same_callback_replay_advances_physical_anchor_once_per_request() {
	mut vm := new()
	vm.eval(binary_position_replay_fixture) or { panic(err.msg()) }
	vm.eval('(define saved #f) (define original-tx tx)
 (set! tx (lambda (b s n)
  (if saved (original-tx b s n)
   (begin (original-tx b s 1)
    (call/cc (lambda (k) (set! saved k) 1))))))
 (define p (make-p #f #t)) (set-port-position! p 0)
 (put-bytevector p #u8(97 98 99))') or { panic(err.msg()) }
	assert binary_replay_eval(mut vm, 'cursor') == '3'
	vm.eval('(saved 1)') or { panic(err.msg()) }
	assert binary_replay_eval(mut vm, 'cursor') == '5'
	assert binary_replay_eval(mut vm, '(peek-u8 p)') == '70'
	vm.eval('(put-u8 p 90)') or { panic(err.msg()) }
	assert binary_replay_eval(mut vm, '(list cursor data)') == '(6 #u8(97 98 99 98 99 90))'
}

fn test_binary_duplex_host_full_close_does_not_require_a_surviving_output_cursor() {
	mut vm := new()
	vm.eval(binary_position_replay_fixture) or { panic(err.msg()) }
	p := vm.eval('(define p (make-p #t #f)) (peek-u8 p) p') or { panic(err.msg()) }
	vm.close_port(p) or { panic('full close must not rewind: ${err.msg()}') }
	assert binary_replay_eval(mut vm, '(list closes gets sets (input-port-open? p) (output-port-open? p))') == '(1 0 0 #f #f)'
	assert vm.active.len == 0
}
