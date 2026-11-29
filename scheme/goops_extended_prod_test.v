module scheme

// Keep both setup and verification outside assertions: -prod removes them.
fn test_goops_extended_production_tail_calls_and_method_snapshots() {
	mut vm := new_with_options(Options{ max_frames: 16, max_steps: 500000 }) or { panic(err) }
	result := vm.eval('(define-method (sum-parent (n <integer>) acc)
   (if (= n 0) acc (sum-extended (- n 1) (+ acc n))))
 (define sum-extended (make-extended-generic (list sum-parent)))
 (sum-extended 10000 0)') or { panic(err) }
	if result.whole() != 50005000 { panic('wrong inherited tail-call result') }
	snapshot := vm.eval('(define-method (parent (x <number>)) (list (quote old)))
 (define extended (make-extended-generic (list parent)))
 (define saved #f)
 (define-method (extended (x <integer>))
   (set! saved next-method)
   (cons (quote child) (next-method)))
 (extended 42)
 (define-method (parent (x <number>)) (list (quote new)))
 (list (saved) (extended 42))') or { panic(err) }
	text := write(snapshot) or { panic(err) }
	if text != '((old) (child new))' { panic('wrong inherited next-method snapshot: ${text}') }
}

fn test_goops_production_bootstrap_preserves_a_one_instruction_host_limit() {
	mut vm := new_with_options(Options{ max_steps: 1 }) or { panic(err) }
	if _ := vm.eval('42') {
		panic('bootstrap replaced the production caller step limit')
	} else {
		if !err.msg().contains('evaluation step limit exceeded') { panic(err) }
	}
}
