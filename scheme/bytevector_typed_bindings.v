module scheme

const bytevector_typed_native_descriptors = [
	NativeDescriptor{'native-endianness', bytevector_native_endianness},
	NativeDescriptor{'bytevector=?', bytevector_equal_args},
	NativeDescriptor{'bytevector-fill!', bytevector_fill_args},
	NativeDescriptor{'bytevector-s8-ref', bv_bytevector_s8_ref},
	NativeDescriptor{'bytevector-s8-set!', bv_bytevector_s8_set},
	NativeDescriptor{'bytevector->u8-list', bv_bytevector_to_u8_list},
	NativeDescriptor{'u8-list->bytevector', bv_u8_list_to_bytevector},
	NativeDescriptor{'bytevector-uint-ref', bv_bytevector_uint_ref},
	NativeDescriptor{'bytevector-sint-ref', bv_bytevector_sint_ref},
	NativeDescriptor{'bytevector-uint-set!', bv_bytevector_uint_set},
	NativeDescriptor{'bytevector-sint-set!', bv_bytevector_sint_set},
	NativeDescriptor{'bytevector->uint-list', bv_bytevector_to_uint_list},
	NativeDescriptor{'bytevector->sint-list', bv_bytevector_to_sint_list},
	NativeDescriptor{'uint-list->bytevector', bv_uint_list_to_bytevector},
	NativeDescriptor{'sint-list->bytevector', bv_sint_list_to_bytevector},
	NativeDescriptor{'bytevector-u16-ref', bv_bytevector_u16_ref},
	NativeDescriptor{'bytevector-s16-ref', bv_bytevector_s16_ref},
	NativeDescriptor{'bytevector-u16-native-ref', bv_bytevector_u16_native_ref},
	NativeDescriptor{'bytevector-s16-native-ref', bv_bytevector_s16_native_ref},
	NativeDescriptor{'bytevector-u16-set!', bv_bytevector_u16_set},
	NativeDescriptor{'bytevector-s16-set!', bv_bytevector_s16_set},
	NativeDescriptor{'bytevector-u16-native-set!', bv_bytevector_u16_native_set},
	NativeDescriptor{'bytevector-s16-native-set!', bv_bytevector_s16_native_set},
	NativeDescriptor{'bytevector-u32-ref', bv_bytevector_u32_ref},
	NativeDescriptor{'bytevector-s32-ref', bv_bytevector_s32_ref},
	NativeDescriptor{'bytevector-u32-native-ref', bv_bytevector_u32_native_ref},
	NativeDescriptor{'bytevector-s32-native-ref', bv_bytevector_s32_native_ref},
	NativeDescriptor{'bytevector-u32-set!', bv_bytevector_u32_set},
	NativeDescriptor{'bytevector-s32-set!', bv_bytevector_s32_set},
	NativeDescriptor{'bytevector-u32-native-set!', bv_bytevector_u32_native_set},
	NativeDescriptor{'bytevector-s32-native-set!', bv_bytevector_s32_native_set},
	NativeDescriptor{'bytevector-u64-ref', bv_bytevector_u64_ref},
	NativeDescriptor{'bytevector-s64-ref', bv_bytevector_s64_ref},
	NativeDescriptor{'bytevector-u64-native-ref', bv_bytevector_u64_native_ref},
	NativeDescriptor{'bytevector-s64-native-ref', bv_bytevector_s64_native_ref},
	NativeDescriptor{'bytevector-u64-set!', bv_bytevector_u64_set},
	NativeDescriptor{'bytevector-s64-set!', bv_bytevector_s64_set},
	NativeDescriptor{'bytevector-u64-native-set!', bv_bytevector_u64_native_set},
	NativeDescriptor{'bytevector-s64-native-set!', bv_bytevector_s64_native_set},
	NativeDescriptor{'bytevector-ieee-single-native-ref', bv_bytevector_ieee_single_native_ref},
	NativeDescriptor{'bytevector-ieee-single-ref', bv_bytevector_ieee_single_ref},
	NativeDescriptor{'bytevector-ieee-double-native-ref', bv_bytevector_ieee_double_native_ref},
	NativeDescriptor{'bytevector-ieee-double-ref', bv_bytevector_ieee_double_ref},
	NativeDescriptor{'bytevector-ieee-single-native-set!', bv_bytevector_ieee_single_native_set},
	NativeDescriptor{'bytevector-ieee-single-set!', bv_bytevector_ieee_single_set},
	NativeDescriptor{'bytevector-ieee-double-native-set!', bv_bytevector_ieee_double_native_set},
	NativeDescriptor{'bytevector-ieee-double-set!', bv_bytevector_ieee_double_set},
	NativeDescriptor{'string->utf16', bv_string_to_utf16},
	NativeDescriptor{'string->utf32', bv_string_to_utf32},
	NativeDescriptor{'utf16->string', bv_utf16_to_string},
	NativeDescriptor{'utf32->string', bv_utf32_to_string},
]!

fn (mut vm VM) install_bytevector_typed_primitives() {
	for index in 0 .. bytevector_typed_native_descriptors.len {
		entry := &bytevector_typed_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, name: entry.name, owner: vm.owner, native: entry.callback }))
	}
}

fn bv_bytevector_s8_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s8-ref', 1, true, false, false)
}

fn bv_bytevector_s8_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s8-set!', 1, true, false, true)
}

fn bv_bytevector_to_u8_list(mut _vm VM, args []Value) !Value {
	return bytevector_integer_list(args, 'bytevector->u8-list', false, true, false)
}

fn bv_u8_list_to_bytevector(mut _vm VM, args []Value) !Value {
	return bytevector_integer_list(args, 'u8-list->bytevector', false, true, true)
}

fn bv_bytevector_uint_ref(mut _vm VM, args []Value) !Value {
	return bytevector_generic_integer(args, 'bytevector-uint-ref', false, false)
}

fn bv_bytevector_sint_ref(mut _vm VM, args []Value) !Value {
	return bytevector_generic_integer(args, 'bytevector-sint-ref', true, false)
}

fn bv_bytevector_uint_set(mut _vm VM, args []Value) !Value {
	return bytevector_generic_integer(args, 'bytevector-uint-set!', false, true)
}

fn bv_bytevector_sint_set(mut _vm VM, args []Value) !Value {
	return bytevector_generic_integer(args, 'bytevector-sint-set!', true, true)
}

fn bv_bytevector_to_uint_list(mut _vm VM, args []Value) !Value {
	return bytevector_integer_list(args, 'bytevector->uint-list', false, false, false)
}

fn bv_bytevector_to_sint_list(mut _vm VM, args []Value) !Value {
	return bytevector_integer_list(args, 'bytevector->sint-list', true, false, false)
}

fn bv_uint_list_to_bytevector(mut _vm VM, args []Value) !Value {
	return bytevector_integer_list(args, 'uint-list->bytevector', false, false, true)
}

fn bv_sint_list_to_bytevector(mut _vm VM, args []Value) !Value {
	return bytevector_integer_list(args, 'sint-list->bytevector', true, false, true)
}

fn bv_bytevector_u16_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u16-ref', 2, false, false, false)
}

fn bv_bytevector_s16_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s16-ref', 2, true, false, false)
}

fn bv_bytevector_u16_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u16-native-ref', 2, false, true, false)
}

fn bv_bytevector_s16_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s16-native-ref', 2, true, true, false)
}

fn bv_bytevector_u16_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u16-set!', 2, false, false, true)
}

fn bv_bytevector_s16_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s16-set!', 2, true, false, true)
}

fn bv_bytevector_u16_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u16-native-set!', 2, false, true, true)
}

fn bv_bytevector_s16_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s16-native-set!', 2, true, true, true)
}

fn bv_bytevector_u32_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u32-ref', 4, false, false, false)
}

fn bv_bytevector_s32_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s32-ref', 4, true, false, false)
}

fn bv_bytevector_u32_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u32-native-ref', 4, false, true, false)
}

fn bv_bytevector_s32_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s32-native-ref', 4, true, true, false)
}

fn bv_bytevector_u32_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u32-set!', 4, false, false, true)
}

fn bv_bytevector_s32_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s32-set!', 4, true, false, true)
}

fn bv_bytevector_u32_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u32-native-set!', 4, false, true, true)
}

fn bv_bytevector_s32_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s32-native-set!', 4, true, true, true)
}

fn bv_bytevector_u64_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u64-ref', 8, false, false, false)
}

fn bv_bytevector_s64_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s64-ref', 8, true, false, false)
}

fn bv_bytevector_u64_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u64-native-ref', 8, false, true, false)
}

fn bv_bytevector_s64_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s64-native-ref', 8, true, true, false)
}

fn bv_bytevector_u64_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u64-set!', 8, false, false, true)
}

fn bv_bytevector_s64_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s64-set!', 8, true, false, true)
}

fn bv_bytevector_u64_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-u64-native-set!', 8, false, true, true)
}

fn bv_bytevector_s64_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_integer(args, 'bytevector-s64-native-set!', 8, true, true, true)
}

fn bv_bytevector_ieee_single_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-single-native-ref', 4, true, false)
}

fn bv_bytevector_ieee_single_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-single-ref', 4, false, false)
}

fn bv_bytevector_ieee_double_native_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-double-native-ref', 8, true, false)
}

fn bv_bytevector_ieee_double_ref(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-double-ref', 8, false, false)
}

fn bv_bytevector_ieee_single_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-single-native-set!', 4, true, true)
}

fn bv_bytevector_ieee_single_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-single-set!', 4, false, true)
}

fn bv_bytevector_ieee_double_native_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-double-native-set!', 8, true, true)
}

fn bv_bytevector_ieee_double_set(mut _vm VM, args []Value) !Value {
	return bytevector_fixed_float(args, 'bytevector-ieee-double-set!', 8, false, true)
}

fn bv_string_to_utf16(mut _vm VM, args []Value) !Value {
	return bytevector_unicode_codec(args, 'string->utf16', 16, true)
}

fn bv_string_to_utf32(mut _vm VM, args []Value) !Value {
	return bytevector_unicode_codec(args, 'string->utf32', 32, true)
}

fn bv_utf16_to_string(mut _vm VM, args []Value) !Value {
	return bytevector_unicode_codec(args, 'utf16->string', 16, false)
}

fn bv_utf32_to_string(mut _vm VM, args []Value) !Value {
	return bytevector_unicode_codec(args, 'utf32->string', 32, false)
}
