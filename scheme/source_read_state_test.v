module scheme

import context
import lexer
import reader

fn read_state_native(mut _vm VM, args []Value) !Value {
	return args[0]
}

fn test_host_case_options_keep_default_folding_and_encode_external_names_consistently() {
	mut vm := new()
	vm.define('MiXeD', integer(1)) or { panic(err) }
	vm.define('MiXeD', integer(2), fold_case: false) or { panic(err) }
	assert vm.lookup('MIXED') or { panic(err) }.whole() == 1
	assert vm.lookup('MiXeD', fold_case: false) or { panic(err) }.whole() == 2
	assert symbol('Straße') or { panic(err) }.symbol_name() or { panic(err) } == 'strasse'
	assert symbol('Straße', fold_case: false) or { panic(err) }.symbol_name() or { panic(err) } == 'Straße'
	vm.register('Echo', read_state_native, fold_case: false) or { panic(err) }
	assert vm.eval('#!no-fold-case (Echo MiXeD)') or { panic(err) }.whole() == 2
	from := vm.new_environment() or { panic(err) }
	into := vm.new_environment() or { panic(err) }
	vm.define_in(from, 'Value', integer(42), fold_case: false) or { panic(err) }
	vm.import_bindings(into, from, {
		'Value': 'Alias'
	}, fold_case: false) or { panic(err) }
	assert vm.lookup_in(into, 'Alias', fold_case: false) or { panic(err) }.whole() == 42
	if _ := vm.lookup_in(into, 'Alias') {
		assert false
	}
	// NUL is a valid decoded symbol scalar, including at the beginning. Host
	// imports must use the same external-name encoding as define/lookup/compiler.
	vm.define_in(from, r'|\x0;Private|', integer(43), fold_case: false) or { panic(err) }
	vm.import_bindings(into, from, {
		r'|\x0;Private|': r'|\x0;Alias|'
	}, fold_case: false) or { panic(err) }
	assert vm.lookup_in(into, r'|\x0;Alias|', fold_case: false) or { panic(err) }.whole() == 43
	vm.define_in(from, '||', integer(44)) or { panic(err) }
	vm.import_bindings(into, from, {
		'||': '||'
	}) or { panic(err) }
	assert vm.lookup_in(into, '||') or { panic(err) }.whole() == 44
}

fn test_source_read_state_persists_across_inputs_in_both_frontends() {
	for syntax in [SourceSyntax.scheme, .vile] {
		mut vm := new()
		mut state := SourceReadState{}
		assert vm.eval_with_read_state('#!NO-FOLD-CASE', syntax, mut state) or { panic(err) }.tag == .unspecified
		assert !state.fold_case
		definition := if syntax == .vile { 'MiXeD:=42' } else { '(define MiXeD 42)' }
		vm.eval_with_read_state(definition, syntax, mut state) or { panic(err) }
		assert vm.eval_with_read_state('MiXeD', syntax, mut state) or { panic(err) }.whole() == 42
		if _ := vm.eval_with_read_state('mixed', syntax, mut state) {
			assert false
		}
		assert !state.fold_case
		vm.eval_with_read_state('#!FoLd-CaSe', syntax, mut state) or { panic(err) }
		assert state.fold_case
		// Independent eval still starts with the shared dialect's R5RS fold.
		assert vm.eval('(define LOWER 7) lower') or { panic(err) }.whole() == 7
		assert vm.eval_with_read_state('LOWER', syntax, mut state) or { panic(err) }.whole() == 7
	}
	mut vm := new()
	mut state := SourceReadState{}
	assert vm.eval_with_read_state('(+ 20 22)', .auto, mut state) or { panic(err) }.whole() == 42
}

fn test_fatal_parse_failures_commit_consumed_directives_without_scanning_future_text() {
	for syntax in [SourceSyntax.scheme, .vile] {
		for source in ['#!no-fold-case ) 7 #!fold-case', '#!no-fold-case #bad 7 #!fold-case'] {
			mut vm := new()
			mut state := SourceReadState{}
			if _ := vm.eval_with_read_state(source, syntax, mut state) {
				assert false, source
			} else {
				progress := reader.failure_state(err) or { panic('missing parser progress: ${err}') }
				assert !progress.fold_case
				assert progress.consumed < source.len
			}
			assert !state.fold_case
		}
	}
	mut vm := new()
	mut state := SourceReadState{}
	// Diagnostic location points backwards to #1#, but a later directive has
	// already been consumed when datum-end label resolution reports the error.
	if _ := vm.eval_with_read_state('(#1# #!no-fold-case) 7 #!fold-case', .scheme, mut state) {
		assert false
	} else {
		assert err is reader.ReadError
		progress := reader.failure_state(err) or { panic(err.msg()) }
		assert !progress.fold_case
		if err is reader.ReadError {
			assert progress.consumed > err.offset
		}
	}
	assert !state.fold_case
}

fn test_incomplete_parse_rolls_back_case_mode_until_source_is_complete() {
	for syntax in [SourceSyntax.scheme, .vile] {
		unfinished := if syntax == .vile { 'list(' } else { '(' }
		for body in [unfinished, '"unfinished', '#| unfinished'] {
			mut vm := new()
			mut state := SourceReadState{}
			if _ := vm.eval_with_read_state('#!no-fold-case ' + body, syntax, mut state) {
				assert false, body
			} else {
				cause := reader.failure_cause(err)
				mut incomplete := false
				if cause is reader.ReadError { incomplete = cause.incomplete }
				if cause is lexer.LexError { incomplete = cause.incomplete }
				assert incomplete, '${body}: ${err}'
			}
			assert state.fold_case
		}
	}
}

fn test_runtime_failures_do_not_undo_successfully_consumed_source_state() {
	mut vm := new()
	mut state := SourceReadState{}
	if _ := vm.eval_with_read_state('#!no-fold-case (define MiXeD 42) missing', .scheme, mut state) {
		assert false
	} else {
		assert err is EvalError
	}
	assert !state.fold_case
	assert vm.lookup('MiXeD', fold_case: false) or { panic(err) }.whole() == 42
	assert vm.eval_with_read_state('MiXeD', .scheme, mut state) or { panic(err) }.whole() == 42
}

fn test_read_state_entry_control_runs_before_parsing_or_case_state_changes() {
	for syntax in [SourceSyntax.scheme, .vile] {
		mut background := context.background()
		mut ctx, cancel := context.with_cancel(mut background)
		defer { cancel() }
		mut vm := new()
		if _ := vm.with_context(mut ctx, fn [cancel, syntax] (mut vm VM) !Value {
			mut state := SourceReadState{}
			cancel()
			vm.eval_with_read_state('#!no-fold-case #bad', syntax, mut state) or {
				assert err is CancellationRequest, err.msg()
				assert state.fold_case
				return err
			}
			return failure('canceled read-state entry parsed source')
		}) {
			assert false
		} else {
			assert err is CancellationRequest
		}
		assert vm.active.len == 0 && isnil(vm.system.evaluation)
	}
}
