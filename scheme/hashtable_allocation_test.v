module scheme

fn test_identity_table_reads_and_overwrites_allocate_no_operation_storage() {
	$if gcboehm ? {
		mut vm := new()
		mut table := new_hashtable(vm.owner, .eqv, boolean(false), vm.lookup('eqv?') or { panic(err) }, true, 64)
		for index in 0 .. 64 {
			table.store(identity_key_hash(integer(i64(index))), integer(i64(index)), integer(i64(index)), -1)
		}
		ref_args := [payload_value(.hashtable, table), integer(17), integer(0)]
		set_args := [payload_value(.hashtable, table), integer(17), integer(42)]
		gc_collect()
		before := gc_heap_usage().total_bytes
		for _ in 0 .. 10000 {
			hashtable_fast(mut vm, .ref, table, ref_args) or { panic(err) }
			hashtable_fast(mut vm, .set, table, set_args) or { panic(err) }
		}
		assert gc_heap_usage().total_bytes == before
		assert table.size == 64 && table.entries.len == 64
	}
}
