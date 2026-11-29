module scheme

const unicode_native_descriptors = [
	NativeDescriptor{'char-titlecase', unicode_char_titlecase},
	NativeDescriptor{'char-foldcase', unicode_char_foldcase},
	NativeDescriptor{'char-title-case?', unicode_char_title_case},
	NativeDescriptor{'char-general-category', unicode_char_general_category},
	NativeDescriptor{'digit-value', unicode_digit_value},
	NativeDescriptor{'string-upcase', unicode_string_upcase},
	NativeDescriptor{'string-downcase', unicode_string_downcase},
	NativeDescriptor{'string-titlecase', unicode_string_titlecase},
	NativeDescriptor{'string-foldcase', unicode_string_foldcase},
	NativeDescriptor{'string-normalize-nfd', unicode_string_nfd},
	NativeDescriptor{'string-normalize-nfkd', unicode_string_nfkd},
	NativeDescriptor{'string-normalize-nfc', unicode_string_nfc},
	NativeDescriptor{'string-normalize-nfkc', unicode_string_nfkc},
]!

const unicode_category_names = ['Cn', 'Lu', 'Ll', 'Lt', 'Lm', 'Lo', 'Mn', 'Mc', 'Me', 'Nd', 'Nl',
	'No', 'Pc', 'Pd', 'Ps', 'Pe', 'Pi', 'Pf', 'Po', 'Sm', 'Sc', 'Sk', 'So', 'Zs', 'Zl', 'Zp', 'Cc',
	'Cf', 'Cs', 'Co']!

fn (mut vm VM) install_unicode_primitives() {
	for index in 0 .. unicode_native_descriptors.len {
		entry := &unicode_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, name: entry.name, owner: vm.owner, native: entry.callback }))
	}
}

fn unicode_char_titlecase(mut _vm VM, args []Value) !Value {
	check_arity('char-titlecase', args.len, 1, 1)!
	return character(unicode_simple_case(args[0].as_character()!, 2))
}

fn unicode_char_foldcase(mut _vm VM, args []Value) !Value {
	check_arity('char-foldcase', args.len, 1, 1)!
	return character(unicode_simple_fold(args[0].as_character()!))
}

fn unicode_char_title_case(mut _vm VM, args []Value) !Value {
	check_arity('char-title-case?', args.len, 1, 1)!
	return boolean(C.vile_unicode17_category(i32(args[0].as_character()!)) == 3)
}

fn unicode_char_general_category(mut _vm VM, args []Value) !Value {
	check_arity('char-general-category', args.len, 1, 1)!
	category := C.vile_unicode17_category(i32(args[0].as_character()!))
	// Category spelling is case-sensitive data, independent of identifier folding.
	return text_value(.symbol, unicode_category_names[category])
}

fn unicode_digit_value(mut _vm VM, args []Value) !Value {
	check_arity('digit-value', args.len, 1, 1)!
	digit := unicode_decimal(args[0].as_character()!)
	return if digit < 0 { boolean(false) } else { integer(digit) }
}

fn unicode_string_upcase(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-upcase', .upper)
}

fn unicode_string_downcase(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-downcase', .lower)
}

fn unicode_string_titlecase(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-titlecase', .title)
}

fn unicode_string_foldcase(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-foldcase', .fold)
}

fn unicode_string_nfd(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-normalize-nfd', .nfd)
}

fn unicode_string_nfkd(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-normalize-nfkd', .nfkd)
}

fn unicode_string_nfc(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-normalize-nfc', .nfc)
}

fn unicode_string_nfkc(mut _vm VM, args []Value) !Value {
	return unicode_transform_args(args, 'string-normalize-nfkc', .nfkc)
}
