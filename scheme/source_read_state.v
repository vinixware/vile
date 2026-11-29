module scheme

import lexer
import reader

// SourceReadState belongs to the caller. Reuse it for successive pieces of one
// input stream; ordinary eval/eval_file entries keep independent initial states.
pub struct SourceReadState {
pub mut:
	fold_case bool = true
}

// Incomplete source will be reparsed with more input, so it keeps its initial
// mode. A fatal parse failure commits only the scanner state actually consumed,
// including directives encountered before a late label-validation failure.
fn commit_read_failure(mut state SourceReadState, failure IError) {
	cause := reader.failure_cause(failure)
	if cause is reader.ReadError {
		if cause.incomplete { return }
	}
	if cause is lexer.LexError {
		if cause.incomplete { return }
	}
	if progress := reader.failure_state(failure) { state.fold_case = progress.fold_case }
}

// eval_with_read_state parses once and commits reader directives before running
// any forms. Execution failures do not roll back consumed source. Source-only
// .auto uses Scheme; filenames still select the frontend in eval_file_as.
pub fn (mut vm VM) eval_with_read_state(source string, syntax SourceSyntax, mut state SourceReadState) !Value {
	vm.ready()!
	vm.check_entry_control()!
	doc := read_source_input(vm, text: source, syntax: syntax, fold_case: state.fold_case) or {
		commit_read_failure(mut state, err)
		return err
	}
	state.fold_case = doc.final_fold_case()
	return vm.eval_document(doc, unsafe { nil }, '')
}
