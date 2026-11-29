module reader

import lexer

fn state_read(source string, alt bool, fold bool) !Document {
	if alt { return read_alt(source, fold_case: fold) }
	return read_all(source, fold_case: fold)
}

fn test_constructor_errors_report_initial_mode_and_no_consumed_bytes() {
	for alt in [false, true] {
		for fold in [false, true] {
			if _ := state_read('#!NO-FOLD-CASE ' + [u8(0xff)].bytestr(), alt, fold) {
				assert false
			} else {
				assert err is lexer.LexError
				state := failure_state(err) or { panic('missing error state') }
				assert state.fold_case == fold && state.consumed == 0
			}
		}
	}
}

fn test_early_lexical_errors_preserve_actual_directive_state_and_cursor() {
	source := r'#!NO-FOLD-CASE "\q"'
	for alt in [false, true] {
		if _ := state_read(source, alt, true) {
			assert false
		} else {
			assert err is lexer.LexError
			if err is lexer.LexError {
				assert err.read_state_available && !err.incomplete
				assert err.offset == 16
			}
			state := failure_state(err) or { panic('missing error state') }
			assert !state.fold_case && state.consumed == 17
		}
	}
}

fn test_late_label_validation_reports_progress_after_later_directives() {
	for alt in [false, true] {
		for source in if alt {
			['#(#1#,#!NO-FOLD-CASE x)', "'(#1=#2#,#2=#1#,#!NO-FOLD-CASE x)"]
		} else {
			['(#1# #!NO-FOLD-CASE x)', '(#1=#2# #2=#1# #!NO-FOLD-CASE x)']
		} {
			if _ := state_read(source, alt, true) {
				assert false
			} else {
				assert err is ReadError
				if err is ReadError {
					assert !err.incomplete
					assert err.offset < source.len / 2
				}
				state := failure_state(err) or { panic('missing error state') }
				assert !state.fold_case && state.consumed == source.len
			}
		}
	}
}

fn test_early_duplicate_labels_do_not_apply_unread_later_directives() {
	for alt in [false, true] {
		source := if alt { "'(#1=1,#1=2,#!NO-FOLD-CASE x)" } else { '(#1=1 #1=2 #!NO-FOLD-CASE x)' }
		second := source.last_index('#1=') or { panic('missing duplicate') }
		if _ := state_read(source, alt, true) {
			assert false
		} else {
			assert err is ReadError
			state := failure_state(err) or { panic('missing error state') }
			assert state.fold_case && state.consumed == second + 3
		}
	}
}

fn test_incomplete_errors_expose_progress_and_leave_rollback_to_the_caller() {
	for alt in [false, true] {
		for initial in [false, true] {
			directive := if initial { '#!NO-FOLD-CASE ' } else { '#!FOLD-CASE ' }
			for suffix in ['(', r'"\X'] {
				source := directive + suffix
				if _ := state_read(source, alt, initial) {
					assert false
				} else {
					if err is ReadError {
						assert err.incomplete
					} else if err is lexer.LexError {
						assert err.incomplete
					} else {
						assert false
					}
					state := failure_state(err) or { panic('missing error state') }
					assert state.fold_case == !initial && state.consumed == source.len
				}
			}
		}
	}
}

fn test_rare_generic_failure_wrapper_preserves_cause_message_and_code() {
	cause := error_with_code('generic reader failure', 37)
	wrapped := with_read_state(cause, lexer.SourceState{ fold_case: false, consumed: 42 })
	assert wrapped is ReaderFailure
	assert wrapped.msg() == cause.msg() && wrapped.code() == 37
	assert failure_cause(wrapped).msg() == cause.msg() && failure_cause(wrapped).code() == 37
	state := failure_state(wrapped) or { panic('missing generic state') }
	assert !state.fold_case && state.consumed == 42
	assert failure_state(cause) == none
	assert sizeof(Cell) == 32 && sizeof(lexer.TokenSpan) == 40
}

fn test_commented_label_error_state_survives_temporary_discard_storage() {
	for alt in [false, true] {
		source := if alt {
			'#;#(#1#,#!NO-FOLD-CASE x)\nkept'
		} else {
			'#;(#1# #!NO-FOLD-CASE x) kept'
		}
		if _ := state_read(source, alt, true) {
			assert false
		} else {
			assert err is ReadError
			state := failure_state(err) or { panic('missing comment state') }
			overwritten := []u8{len: 10000, init: 0x5a}
			assert overwritten[99] == 0x5a
			assert err.msg().contains('undefined datum label')
			assert !state.fold_case && state.consumed == source.len
		}
	}
}
