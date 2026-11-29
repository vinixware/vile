module scheme

// Optional focused probes for syntax-only binder birth at capture boundaries.
fn review_enum_capture_text(wrapper string) string {
	mut vm := new_with_options(Options{ max_steps: 1000000, max_frames: 24, max_expansions: 128 }) or { panic(err.msg()) }
	output := if wrapper == 'let' {
		"(list (syntax let) '() declaration use)"
	} else {
		'(list (syntax begin) declaration use)'
	}
	source := '
 (define-syntax make-enum
  (lambda (stx)
   (let ((a (syntax e)) (b (let ((e 99)) (syntax e))))
    (let ((declaration (list (syntax define-enumeration) (syntax t)
                            (list (syntax one) (syntax two)) a))
          (use (list (syntax enum-set->list) (list b (syntax one)))))
     ' + output + '))))
 ((lambda () (make-enum)))'
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_optional_generated_enumeration_alias_captures_constructor_in_new_scope() {
	assert review_enum_capture_text('let') == '(one)'
}

fn test_optional_generated_enumeration_alias_captures_constructor_added_at_boundary_scope() {
	assert review_enum_capture_text('begin') == '(one)'
}
