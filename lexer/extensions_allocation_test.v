module lexer

import arena

fn test_successful_streaming_extended_tokens_keep_storage_in_source_and_scalars() {
	for source in [
		'(define (f n) (+ n 123)) ; ending\n',
		r'#!NO-FOLD-CASE #!fOlD-cAsE #!R6RS #!NO-FOLD-CASE |A B| \x31;name \X41; |\X41;| "a\x41;\n\X41;" #\space #u8(1 2) #1=(a . #1#)',
		'λ Straße Σςσ #true #false #|a #|b|# c|# #;name',
		'"' + 'a'.repeat(100000) + r'\"\\' + 'b'.repeat(100000) + '"',
	] {
		mut storage := arena.new(chunk_size: 4096)
		storage.push()
		before := storage.used()
		mut s := new_scanner(source) or { panic(err.msg()) }
		mut count := 0
		for {
			t := s.next() or { panic(err.msg()) }
			count++
			if t.kind == .eof { break }
		}
		assert count > 1
		assert storage.used() == before, 'prepared source scanner allocated'
		storage.pop()
		storage.free()
	}
	assert sizeof(TokenSpan) == 40
}
