module scheme

import arena
import strconv

fn test_unicode_outputs_are_independent_and_identity_preserves_read_only_values() {
	mut vm := new()
	source := literal_value(string_value('Straße'))
	changed := unicode_transform_value(source, .upper) or { panic(err) }
	assert changed.pointer() != source.pointer() && changed.text() == 'STRASSE'
	assert !changed.read_only
	vm.call(vm.lookup('string-set!') or { panic(err) }, [changed, integer(0),
		character(`X`) or { panic(err) }]) or { panic(err) }
	assert source.text() == 'Straße' && changed.text() == 'XTRASSE'
	identity := literal_value(string_value('ascii'))
	for operation in [UnicodeTransform.lower, .fold, .nfc, .nfd, .nfkc, .nfkd] {
		result := unicode_transform_value(identity, operation) or { panic(err) }
		assert result.pointer() == identity.pointer() && result.read_only
	}
	if _ := vm.call(vm.lookup('string-set!') or { panic(err) }, [identity, integer(0),
		character(`X`) or { panic(err) }]) {
		assert false
	}
}

fn test_unicode_exports_survive_region_free_and_changed_host_input() {
	mut region := arena.new()
	region.push()
	mut host := 'Straße é ﬃ'.clone()
	input := string_value(host)
	unsafe {
		vmemset(host.str, `x`, host.len)
		host.free()
	}
	upper := unicode_transform_value(input, .upper) or { panic(err) }
	normalized := unicode_transform_value(input, .nfc) or { panic(err) }
	assert region.owns(upper.pointer()) && region.owns(upper.text().str)
	assert region.owns(normalized.text().str)
	region.pop()
	upper_export := upper.as_string() or { panic(err) }
	normalized_export := normalized.as_string() or { panic(err) }
	region.free()
	assert upper_export == 'STRASSE É FFI'
	assert normalized_export == 'Straße é ﬃ'
	unsafe {
		upper_export.free()
		normalized_export.free()
	}
}

fn test_unicode_malformed_host_bytes_follow_the_existing_v_decoder_in_every_operation() {
	for bytes, count in {
		'ff':       1
		'e282':     2
		'c0af':     2
		'eda080':   3
		'f4908080': 4
	} {
		mut raw := []u8{}
		for index in 0 .. bytes.len / 2 {
			raw << u8(strconv.parse_uint(bytes[index * 2..index * 2 + 2], 16, 8) or { panic(err) })
		}
		raw << `A`
		input := string_value(raw.bytestr())
		for operation in [UnicodeTransform.upper, .lower, .title, .fold, .nfd, .nfc, .nfkd, .nfkc] {
			result := unicode_transform_value(input, operation) or { panic(err) }
			suffix := if operation in [.lower, .fold] { 'a' } else { 'A' }
			assert result.text() == '�'.repeat(count) + suffix, '${bytes} ${operation}'
			assert result.string_pointer().length == count + 1
		}
		assert compare_text(input.text(), '�'.repeat(count) + 'a', true) == 0
	}
	input := string_value('a\x00ß')
	for operation in [UnicodeTransform.upper, .lower, .title, .fold, .nfd, .nfc, .nfkd, .nfkc] {
		result := unicode_transform_value(input, operation) or { panic(err) }
		assert result.text().contains('\x00')
	}
}

fn test_large_unicode_scratch_is_released_before_owned_results_escape_nested_regions() {
	mut outer := arena.new()
	mut inner := arena.new()
	defer { outer.free() }
	defer { inner.free() }
	for _ in 0 .. 32 {
		outer.push()
		input := string_value('ßé'.repeat(400))
		inner.push()
		borrowed := unicode_transform_value(input, .upper) or { panic(err) }
		assert inner.owns(borrowed.pointer()) && inner.owns(borrowed.text().str)
		inner.pop()
		exported := borrowed.as_string() or { panic(err) }
		assert outer.owns(exported.str) && !inner.owns(exported.str)
		inner.reset()
		assert exported == 'SSÉ'.repeat(400)
		malformed := string_value([u8(0xff)].repeat(700).bytestr())
		normalized := unicode_transform_value(malformed, .nfc) or { panic(err) }
		assert normalized.text() == '�'.repeat(700)
		assert outer.owns(normalized.text().str)
		outer.pop()
		outer.reset()
		assert outer.used() == 0 && inner.used() == 0
	}
}

fn test_unicode_results_in_closures_reentry_and_retained_continuations() {
	mut vm := new()
	vm.register('host-normalize', fn (mut vm VM, args []Value) !Value {
		return vm.call(vm.lookup('string-normalize-nfc')!, args)
	}) or { panic(err) }
	assert unicode_host_text(mut vm, '(define f (let ((s (host-normalize "é"))) (lambda () (string-upcase s)))) (f)') == '"É"'
	gc_collect()
	assert unicode_host_text(mut vm, '(f)') == '"É"'
}

fn unicode_host_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err) }) or { panic(err) }
}
