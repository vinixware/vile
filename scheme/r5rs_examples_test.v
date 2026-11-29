module scheme

import os

const examples_harness = "(define *tests-run* 0)
(define *tests-passed* 0)
(define *test-failures* '())
(define-syntax test
 (syntax-rules ()
  ((_ name expected expression) (test expected expression))
  ((_ expected expression)
   (let ((want expected) (actual expression))
    (set! *tests-run* (+ *tests-run* 1))
    (if (equal? want actual)
     (set! *tests-passed* (+ *tests-passed* 1))
     (set! *test-failures* (cons (list *tests-run* 'expression want actual) *test-failures*)))))))
(define-syntax skip-extension (syntax-rules () ((_ x ...) (if #f #f))))
(define (test-begin . name) #f)
"

fn test_independent_chibi_r5rs_examples_with_documented_later_language_exclusions() {
	body := os.read_file(@VMODROOT + '/scheme/testdata/chibi-r5rs-body.scm') or { panic(err) }
	mut vm := new()
	value := vm.eval(examples_harness + body + '\n(list *tests-run* *tests-passed* (reverse *test-failures*))') or { panic(err) }
	result := value.list_items() or { panic(err) }
	assert result.len == 3
	assert result[0].as_integer() or { panic(err) } == 184
	assert result[1].as_integer() or { panic(err) } == 184, write(result[2]) or { panic(err) }
	assert result[2].tag == .nil
}

fn test_required_r5rs_procedures_are_bound_in_both_root_and_report_environments() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/r5rs-required-procedures.txt') or { panic(err) }
	mut vm := new()
	report := vm.report_environment(5) or { panic(err) }
	mut count := 0
	for line in fixture.split_into_lines() {
		if line.len == 0 || line[0] == `;` { continue }
		root := vm.lookup(line) or { panic('${line}: ${err}') }
		assert root.tag == .procedure, line
		isolated := vm.eval_value(symbol(line) or { panic(err) }, report) or { panic('${line}: ${err}') }
		assert isolated.tag == .procedure, line
		assert eqv(root, isolated), line
		count++
	}
	assert count == 194
}
