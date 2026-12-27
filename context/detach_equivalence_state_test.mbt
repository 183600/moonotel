///|
fn equivalence_state_copy(context : @context.Context) -> @context.Context {
  match context.span_context() {
    Some(sc) =>
      @context.Context::root().with_span(sc).with_baggage_from(context)
    None => @context.Context::root().with_baggage_from(context)
  }
}

///|
fn equivalence_state_backend(
  slot : Ref[@context.Context],
) -> @context.ContextStorage {
  {
    current: () => equivalence_state_copy(slot.val),
    set: context => slot.val = equivalence_state_copy(context),
  }
}

///|
fn equivalence_span_context(
  trace_hex : String,
  span_hex : String,
) -> @api.SpanContext {
  @api.span_context(
    @api.bytes_from_hex(trace_hex).unwrap(),
    @api.bytes_from_hex(span_hex).unwrap(),
    1,
  )
}

///|
test "detach_matches_equivalent_hidden_baggage_markers" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let original = @context.set_context_storage(
    equivalence_state_backend(slot),
  )
  defer @context.set_context_storage(original) |> ignore
  let deleted = @context.attach(
    @context.Context::root().with_value("x", "1").without_value("y"),
  )
  let merged_deleted = @context.Context::root()
    .with_value("y", "outer")
    .with_baggage_from(@context.current_context())
  assert_eq(merged_deleted.value("y"), None)
  @context.detach(deleted)
  assert_eq(@context.current_context().value("x"), None)
  let cleared = @context.attach(
    @context.Context::root().with_value("x", "1").without_baggage(),
  )
  let merged_cleared = @context.Context::root()
    .with_value("x", "outer")
    .with_baggage_from(@context.current_context())
  assert_eq(merged_cleared.value("x"), None)
  @context.detach(cleared)
  assert_eq(@context.current_context().value("x"), None)
}

///|
test "detach_rejects_replacement_with_different_hidden_deletion" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let original = @context.set_context_storage(
    equivalence_state_backend(slot),
  )
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().without_value("a"),
  )
  @context.detach(@context.Context::root().without_value("b"))
  @context.detach(outer)
  let current = @context.current_context()
  let merged_b = @context.Context::root()
    .with_value("b", "outer")
    .with_baggage_from(current)
  let merged_a = @context.Context::root()
    .with_value("a", "outer")
    .with_baggage_from(current)
  assert_eq(merged_b.value("b"), None)
  assert_eq(merged_a.value("a"), Some("outer"))
}

///|
test "detach_rejects_replacement_with_different_baggage_properties" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let original = @context.set_context_storage(
    equivalence_state_backend(slot),
  )
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_baggage_entry(
      "k",
      "v",
      properties=[("p", "1")],
    ),
  )
  @context.detach(
    @context.Context::root().with_baggage_entry(
      "k",
      "v",
      properties=[("p", "2")],
    ),
  )
  @context.detach(outer)
  let entry = @context.current_context().baggage_entry("k").unwrap()
  assert_eq(entry.value, "v")
  assert_eq(entry.properties, [("p", "2")])
}

///|
test "detach_compares_baggage_and_span_context_equivalence" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let original = @context.set_context_storage(
    equivalence_state_backend(slot),
  )
  defer @context.set_context_storage(original) |> ignore
  let trace_hex = "4bf92f359d1e75b7618a2d1f3c4e5a6b"
  let span_a = equivalence_span_context(trace_hex, "00f067aa0ba902b7")
  let span_b = equivalence_span_context(trace_hex, "0000000000000001")
  let matched = @context.attach(
    @context.Context::root().with_baggage_entry(
      "k",
      "v",
      properties=[("p", "1")],
    ).with_span(span_a),
  )
  @context.detach(matched)
  assert_true(@context.current_context().span_context() is None)
  let outer = @context.attach(@context.Context::root().with_span(span_a))
  @context.detach(@context.Context::root().with_span(span_b))
  @context.detach(outer)
  let current = @context.current_context()
  assert_eq(current.span_context().unwrap().span_id_hex(), "0000000000000001")
}
