module scheme

import arena

fn test_string_cursor_tracks_character_boundaries_and_rejects_invalid_indices() {
	value := string_value('aλ😀中é\x00z')
	text := value.string_pointer()
	expected := [0, 1, 3, 7, 10, 12, 13, 14]
	for _ in 0 .. 4 {
		for i, offset in expected { assert text_offset(text, i)! == offset }
		for i := expected.len - 1; i >= 0; i-- { assert text_offset(text, i)! == expected[i] }
		for i in [3, 1, 6, 2, 5, 0, 4] { assert text_offset(text, i)! == expected[i] }
	}
	for index in [i64(-1), i64(expected.len), i64(exact_max)] {
		if _ := text_offset(text, index) { assert false }
	}
	assert text_offset(text, 2)! == 3
	assert text.revision == 0
}

fn test_string_cursor_invalidates_on_in_place_edits_and_width_changes_in_both_frontends() {
	for alternate in [false, true] {
		mut vm := new()
		target := string_value('λλλλ')
		vm.define('s', target)!
		for alias, name in {'ref': 'string-ref', 'copy': 'string-copy!', 'fill': 'string-fill!', 'put': 'string-set!'} {
			vm.define(alias, vm.lookup(name)!)!
		}
		vm.define('narrow', character(`é`)!)!
		vm.define('wide', character(`😀`)!)!
		assert vm.call(vm.lookup('ref')!, [target, integer(2)])!.as_character()! == `λ`
		// This replaces six bytes with six bytes but changes internal boundaries.
		if alternate { vm.eval_alt('copy(s, 0, "😀ab")')! }
		else { vm.eval('(copy s 0 "😀ab")')! }
		assert vm.call(vm.lookup('ref')!, [target, integer(2)])!.as_character()! == `b`
		assert target.text() == '😀abλ'
		if alternate { vm.eval_alt('fill(s, narrow, 0, 3)')! }
		else { vm.eval('(fill s narrow 0 3)')! }
		assert vm.call(vm.lookup('ref')!, [target, integer(2)])!.as_character()! == `é`
		if alternate { vm.eval_alt('put(s, 0, wide)')! }
		else { vm.eval('(put s 0 wide)')! }
		assert vm.call(vm.lookup('ref')!, [target, integer(3)])!.as_character()! == `λ`
		assert target.text() == '😀ééλ'
		assert target.string_pointer().length == 4
	}
}

fn test_string_cursor_observes_input_into_existing_aliases_and_keeps_snapshots_owned() {
	mut vm := new()
	target := string_value('λλλλ')
	snapshot := target.as_string()!
	assert text_offset(target.string_pointer(), 2)! == 4
	port := vm.open_input_string('😀a')!
	assert vm.read_string_into(port, target, 0, 2)!.whole() == 2
	assert target.text() == '😀aλλ'
	assert text_offset(target.string_pointer(), 2)! == 5
	assert text_offset(target.string_pointer(), 3)! == 7
	assert snapshot == 'λλλλ'
	vm.close_port(port)!
}

fn test_string_cursor_lookup_uses_no_operation_allocation() {
	mut region := arena.new()
	region.push()
	defer { region.pop(); region.free() }
	value := string_value('λ😀a'.repeat(100))
	text := value.string_pointer()
	before := region.used()
	for _ in 0 .. 1000 {
		for i in 0 .. 100 {
			assert text_offset(text, 3 * i)! == 7 * i
			assert text_offset(text, 3 * i + 1)! == 7 * i + 2
			assert text_offset(text, 3 * i + 2)! == 7 * i + 6
		}
	}
	assert region.used() == before
}

fn cursor_readonly_worker(text &StringData, phase int) bool {
	expected := [0, 1, 3, 7, 10, 12]
	for i in 0 .. 20000 {
		index := (i * 5 + phase) % expected.len
		offset := text_offset(text, index) or { return false }
		if offset != expected[index] { return false }
	}
	return true
}

fn test_string_cursor_readonly_readers_share_a_consistent_position() {
	value := string_value('aλ😀中é')
	first := spawn cursor_readonly_worker(value.string_pointer(), 0)
	second := spawn cursor_readonly_worker(value.string_pointer(), 3)
	assert first.wait()
	assert second.wait()
	assert value.text() == 'aλ😀中é'
}
