module scheme

// Codec and transcoder choices are immutable scalars. Copying their Value
// handles exports every option without retaining a VM, source or allocator.
pub enum CodecKind as u8 {
	latin1
	utf8
	utf16
}

pub enum EolStyle as u8 {
	lf
	cr
	crlf
	nel
	crnel
	ls
	none
}

pub enum ErrorHandlingMode as u8 {
	ignore
	raise
	replace
}

pub fn codec_value(kind CodecKind) Value {
	return Value{ tag: .codec, bits: ValueBits{ whole: i64(kind) } }
}

pub fn transcoder_value(codec CodecKind, eol EolStyle, mode ErrorHandlingMode) Value {
	return Value{ tag: .transcoder, bits: ValueBits{ whole: i64(codec) | (i64(eol) << 2) | (i64(mode) << 5) } }
}

pub fn (value Value) as_codec() !CodecKind {
	if value.tag != .codec || value.whole() < 0 || value.whole() > 2 {
		return failure('expected a codec')
	}
	return unsafe { CodecKind(value.whole()) }
}

pub fn (value Value) as_transcoder() !(CodecKind, EolStyle, ErrorHandlingMode) {
	if value.tag != .transcoder { return failure('expected a transcoder') }
	word := value.whole()
	codec, eol, mode := word & 3, (word >> 2) & 7, (word >> 5) & 3
	if word < 0 || word > 127 || codec > 2 || eol > 6 || mode > 2 {
		return failure('invalid transcoder options')
	}
	return unsafe { CodecKind(codec) }, unsafe { EolStyle(eol) }, unsafe { ErrorHandlingMode(mode) }
}

fn native_eol() EolStyle {
	$if windows {
		return .crlf
	} $else {
		return .lf
	}
}

fn codec_name(kind CodecKind) string {
	return match kind {
		.latin1 { 'latin1' }
		.utf8 { 'utf8' }
		.utf16 { 'utf16' }
	}
}

fn eol_name(style EolStyle) string {
	return match style {
		.lf { 'lf' }
		.cr { 'cr' }
		.crlf { 'crlf' }
		.nel { 'nel' }
		.crnel { 'crnel' }
		.ls { 'ls' }
		.none { 'none' }
	}
}

fn error_mode_name(mode ErrorHandlingMode) string {
	return match mode {
		.ignore { 'ignore' }
		.raise { 'raise' }
		.replace { 'replace' }
	}
}

fn parse_eol(value Value) !EolStyle {
	if value.tag != .symbol { return failure('expected an end-of-line style symbol') }
	return parse_eol_name(value.text())
}

fn parse_eol_name(name string) !EolStyle {
	return match name {
		'lf' { EolStyle.lf }
		'cr' { .cr }
		'crlf' { .crlf }
		'nel' { .nel }
		'crnel' { .crnel }
		'ls' { .ls }
		'none' { .none }
		else { return failure('unsupported end-of-line style') }
	}
}

fn parse_error_mode(value Value) !ErrorHandlingMode {
	if value.tag != .symbol { return failure('expected an error-handling mode symbol') }
	return parse_error_mode_name(value.text())
}

fn parse_error_mode_name(name string) !ErrorHandlingMode {
	return match name {
		'ignore' { ErrorHandlingMode.ignore }
		'raise' { .raise }
		'replace' { .replace }
		else { return failure('unsupported error-handling mode') }
	}
}

// The names and symbol headers are process literals. Static headers keep a cold
// accessor from publishing a shorter caller arena's allocations into the VM.
const transcoder_eol_names = [Text{ value: 'lf' }, Text{ value: 'cr' }, Text{ value: 'crlf' },
	Text{ value: 'nel' }, Text{ value: 'crnel' }, Text{ value: 'ls' }, Text{ value: 'none' }]!

const transcoder_mode_names = [Text{ value: 'ignore' }, Text{ value: 'raise' },
	Text{ value: 'replace' }]!

const transcoder_symbol_table = TranscoderSymbols{
	eol:  [payload_value(.symbol, &transcoder_eol_names[0]),
		payload_value(.symbol, &transcoder_eol_names[1]),
		payload_value(.symbol, &transcoder_eol_names[2]),
		payload_value(.symbol, &transcoder_eol_names[3]),
		payload_value(.symbol, &transcoder_eol_names[4]),
		payload_value(.symbol, &transcoder_eol_names[5]),
		payload_value(.symbol, &transcoder_eol_names[6])]!
	mode: [payload_value(.symbol, &transcoder_mode_names[0]),
		payload_value(.symbol, &transcoder_mode_names[1]),
		payload_value(.symbol, &transcoder_mode_names[2])]!
}

@[heap]
struct TranscoderSymbols {
mut:
	eol  [7]Value
	mode [3]Value
}

fn (mut vm VM) transcoder_symbols() &TranscoderSymbols {
	mut state := vm.port_state()
	if isnil(state.transcoder_symbols) {
		state.transcoder_symbols = &transcoder_symbol_table
	}
	return state.transcoder_symbols
}
