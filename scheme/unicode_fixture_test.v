module scheme

import arena
import json2
import os
import strconv
import strings

struct UnicodeScalarHashes {
	version    string
	upper      string
	lower      string
	title      string
	fold       string
	properties string
	category   string
	digit      string
}

fn unicode_hex_text(codes string) !string {
	mut result := strings.new_builder(codes.len)
	defer { unsafe { result.free() } }
	for field in codes.split(' ') {
		if field == '' { continue }
		cp := strconv.parse_uint(field, 16, 32)!
		mut encoded := [4]u8{}
		length := C.vile_unicode17_encode(i32(cp), &encoded[0])
		unsafe { result.write_ptr(&encoded[0], int(length)) }
	}
	return result.str()
}

fn unicode_normalization_row(region &arena.Arena, line string) ! {
	region.push()
	defer { region.pop() }
	fields := line.split(';')
	mut columns := []string{cap: 5}
	mut values := []Value{cap: 5}
	for field in fields[..5] {
		text := unicode_hex_text(field.trim_space())!
		columns << text
		values << owned_string(text, unicode_length(text))
	}
	for index, value in values {
		for operation in [UnicodeTransform.nfc, .nfd, .nfkc, .nfkd] {
			expected := match operation {
				.nfc { columns[if index < 3 { 1 } else { 3 }] }
				.nfd { columns[if index < 3 { 2 } else { 4 }] }
				.nfkc { columns[3] }
				else { columns[4] }
			}
			actual := unicode_transform_value(value, operation)!
			if actual.text() != expected || actual.string_pointer().length != unicode_length(expected) {
				return error('normalization ${operation} column${index}: ${line}')
			}
		}
	}
}

fn test_complete_official_unicode17_normalization_conformance() {
	fixture := os.read_file(@VMODROOT + '/tools/unicode/data/NormalizationTest.txt') or { panic(err) }
	mut region := arena.new()
	defer { region.free() }
	mut rows := 0
	for raw in fixture.split_into_lines() {
		line := raw.all_before('#').trim_space()
		if line == '' || line.starts_with('@') { continue }
		unicode_normalization_row(&region, line) or { panic(err) }
		region.reset()
		assert region.used() == 0
		rows++
	}
	assert rows == 20034
}

fn unicode_word_break_row(region &arena.Arena, line string) ! {
	region.push()
	defer { region.pop() }
	mut text := strings.new_builder(line.len)
	defer { unsafe { text.free() } }
	mut expected := []int{}
	for field in line.split(' ') {
		if field == '' || field == '×' { continue }
		if field == '÷' {
			expected << text.len
			continue
		}
		cp := strconv.parse_uint(field, 16, 32)!
		mut encoded := [4]u8{}
		length := C.vile_unicode17_encode(i32(cp), &encoded[0])
		unsafe { text.write_ptr(&encoded[0], int(length)) }
	}
	input := text.str()
	mut offset, mut index := 0, 1
	for offset < input.len {
		width := C.vile_unicode17_word_break(unsafe { input.str + offset }, input.len - offset)
		if width <= 0 || width > input.len - offset {
			return error('invalid word-break width: ${line}')
		}
		offset += int(width)
		if index >= expected.len || expected[index] != offset {
			return error('word-break boundary ${index}: ${line}')
		}
		index++
	}
	if index != expected.len { return error('missing word-break boundary: ${line}') }
}

fn test_complete_official_unicode17_word_break_conformance() {
	fixture := os.read_file(@VMODROOT + '/tools/unicode/data/WordBreakTest.txt') or { panic(err) }
	mut region := arena.new()
	defer { region.free() }
	mut rows := 0
	for raw in fixture.split_into_lines() {
		line := raw.all_before('#').trim_space()
		if line == '' { continue }
		unicode_word_break_row(&region, line) or { panic(err) }
		region.reset()
		rows++
	}
	assert rows == 1944
}

fn test_unicode17_all_scalar_mappings_predicates_categories_and_decimal_values() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/unicode17-scalar-hashes.json') or { panic(err) }
	expected := json2.decode[UnicodeScalarHashes](fixture) or { panic(err) }
	assert expected.version == '17.0.0'
	mut hashes := [7]u64{init: u64(0xcbf29ce484222325)}
	for cp in 0 .. 0x110000 {
		ch := rune(cp)
		flags := u64(unicode_alphabetic(ch)) | (u64(unicode_case_property(ch, true)) << 1) |
			(u64(unicode_case_property(ch, false)) << 2) | (u64(unicode_white_space(ch)) << 3) |
			(u64(C.vile_unicode17_category(i32(ch)) == 3) << 4)
		values := [u64(unicode_simple_case(ch, 0)), u64(unicode_simple_case(ch, 1)),
			u64(unicode_simple_case(ch, 2)), u64(unicode_simple_fold(ch)), flags,
			u64(C.vile_unicode17_category(i32(ch))), u64(unicode_decimal(ch) + 1)]!
		for index in 0 .. hashes.len {
			hashes[index] = (hashes[index] ^ values[index]) * u64(0x100000001b3)
		}
	}
	for index, text in [expected.upper, expected.lower, expected.title, expected.fold,
		expected.properties, expected.category, expected.digit] {
		assert hashes[index] == strconv.parse_uint(text, 10, 64) or { panic(err) }, '${index}: ${text}'
	}
}

fn test_unicode17_full_fold_expansion_bound_and_cursor_match_official_cf_data() {
	fixture := os.read_file(@VMODROOT + '/tools/unicode/data/CaseFolding.txt') or { panic(err) }
	mut region := arena.new()
	defer { region.free() }
	mut rows, mut maximum := 0, 0
	for raw in fixture.split_into_lines() {
		line := raw.all_before('#').trim_space()
		if line == '' { continue }
		parts := line.split(';').map(it.trim_space())
		if parts[1] !in ['C', 'F'] { continue }
		region.push()
		input := unicode_hex_text(parts[0]) or { panic(err) }
		expected := unicode_hex_text(parts[2]) or { panic(err) }
		mut cursor := UnicodeFoldCursor{ text: input }
		mut count := 0
		for ch in expected.runes_iterator() {
			assert cursor.next() or { panic(line) } == ch
			count++
		}
		if _ := cursor.next() {
			assert false, line
		}
		if count > maximum { maximum = count }
		actual := unicode_transform_value(owned_string(input, 1), .fold) or { panic(err) }
		assert actual.text() == expected, line
		region.pop()
		region.reset()
		rows++
	}
	assert rows == 1585 && maximum == unicode_fold_max
}
