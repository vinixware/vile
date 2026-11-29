module scheme

fn test_class_printers_see_the_port_and_cyclic_graphs_only_invoke_them_once() {
	mut vm := new()
	result := vm.eval("(define-class <stamp> () (n #:init-value 7))
(define stamp (make <stamp>))
(define calls 0)
(slot-set! <stamp> 'print
  (lambda (object out)
    (set! calls (+ calls 1))
    (display \"@\" out)
    (display (slot-ref object 'n) out)))
(define p (open-output-string))
(define cell (list stamp))
(set-cdr! cell cell)
(write cell p)
(parameterize ((current-output-port p)) (display (vector stamp)))
(put-datum p stamp)
(list calls (get-output-string p))") or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != '(3 "#0=(@7 . #0#)#(@7)@7")' { panic(actual) }
	if _ := vm.eval('(write-simple cell p)') { panic('write-simple accepted a cycle') }
	after := vm.eval('calls') or { panic(err) }
	if after.whole() != 3 { panic('failed graph formatting ran a printer') }
	printed := vm.eval_alt('write(stamp,p)\nget-output-string(p)') or { panic(err) }
	text := printed.as_string() or { panic(err) }
	if !text.ends_with('@7@7') { panic(text) }
}

fn test_class_printer_continuation_retains_only_remaining_output() {
	mut vm := new()
	result := vm.eval("(define-class <item> ())
(define p (open-output-string))
(define resume #f)
(slot-set! <item> 'print
 (lambda (item out)
   (write-string \"A\" out)
   (call/cc (lambda (k) (set! resume k)))
   (write-string \"B\" out)))
(write-shared (list (make <item>) 2) p)
(get-output-string p)") or { panic(err) }
	if result.text() != '(AB 2)' { panic(result.text()) }
	vm.eval('(resume #f)') or { panic(err) }
	after := vm.eval('(get-output-string p)') or { panic(err) }
	if after.text() != '(AB 2)B 2)' { panic(after.text()) }
}

fn test_nested_primitive_write_methods_reach_the_class_printer_via_next_method() {
	mut vm := new()
	result := vm.eval("(define-class <item> ())
(slot-set! <item> 'print (lambda (item port) (write-string \"leaf\" port)))
(define-method (write (item <item>) port)
  (write-string \"{\" port) (next-method) (write-string \"}\" port))
(define item (make <item>)) (define p (open-output-string))
(write (vector item (list item)) p)
(get-output-string p)") or { panic(err) }
	if result.text() != '#({leaf} ({leaf}))' { panic(result.text()) }
}
