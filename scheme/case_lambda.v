module scheme

import reader

fn (mut b Builder) case_lambda_form(nodes []reader.NodeId, origin reader.NodeId) ! {
	for clause in nodes[1..] {
		parts := b.code.nodes(clause)!
		if parts.len < 2 { return failure('case-lambda clause needs parameters and a body') }
		params, rest := b.code.formals(parts[0])!
		// Each clause captures the enclosing lexical region directly. There is
		// no variadic wrapper activation or argument list on the call path.
		b.make_closure(b.source_child(params, rest, parts[1..]), clause)
	}
	b.emit(.case_lambda, nodes.len - 1, 0, origin)
}

fn (mut m Machine) make_case_lambda(owner &Owner, count int) {
	start := m.stack.len - count
	// Retain the closures once at construction, never copy arguments at calls.
	clauses := m.arguments(start).clone()
	m.truncate(start)
	m.push(procedure_value(&Procedure{
		mode:  .case_lambda
		name:  'case-lambda'
		owner: owner
		env:   &Environment{ slots: clauses }
	}))
}

fn (p &Procedure) select_case_clause(argc int) !Value {
	for clause in p.env.slots {
		function := clause.procedure_pointer().function
		if argc == function.params || (function.rest && argc >= function.params) {
			return clause
		}
	}
	return failure('case-lambda has no clause accepting ${argc} arguments')
}
