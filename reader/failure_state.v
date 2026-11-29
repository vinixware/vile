module reader

import lexer

// ReaderFailure preserves rare non-syntax IErrors while attaching parser state.
// Normal ReadError/LexError failures retain their existing concrete types.
pub struct ReaderFailure {
	Error
pub:
	cause      IError
	read_state lexer.SourceState
}

pub fn (e &ReaderFailure) msg() string { return e.cause.msg() }

pub fn (e &ReaderFailure) code() int { return e.cause.code() }

pub fn failure_state(cause IError) ?lexer.SourceState {
	if cause is ReadError {
		if cause.read_state_available { return cause.read_state }
	} else if cause is lexer.LexError {
		if cause.read_state_available { return cause.read_state }
	} else if cause is ReaderFailure {
		return cause.read_state
	}
	return none
}

pub fn failure_cause(cause IError) IError {
	if cause is ReaderFailure { return cause.cause }
	return cause
}

fn with_read_state(cause IError, state lexer.SourceState) IError {
	if cause is ReadError {
		return ReadError{ ...cause, read_state_available: true, read_state: state }
	}
	if cause is lexer.LexError {
		return lexer.LexError{ ...cause, read_state_available: true, read_state: state }
	}
	return ReaderFailure{ cause: failure_cause(cause), read_state: state }
}
