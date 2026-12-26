// A reconstructing backend can return contexts with the same visible baggage
// but different hidden baggage markers. Detach must not treat them as the
// installed context when the hidden state changes how a later merge behaves.

///|
fn preserving_copy(context : @context.Context) -> @context.Context {
  match context.span_context() {
    Some(sc) =>
      @context.Context::root().with_span(sc).with_baggage_from(context)
    None => @context.Context::root().with_baggage_from(context)
  }
}

///|
test "detach_ignores_hidden_baggage_state_change_on_non_identity_backend" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let backend : @context.ContextStorage = {
    current: () => preserving_copy(slot.val),
    set: context => slot.val = preserving_copy(context),
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("x", "1").without_value("y"),
  )
  // Install an equivalent-looking context without the deletion marker.
  @context.detach(@context.Context::root().with_value("x", "1"))
  @context.detach(outer)
  let current = @context.current_context()
  assert_eq(current.value("x"), Some("1"))
  let merged = @context.Context::root()
    .with_value("y", "outer")
    .with_baggage_from(current)
  assert_eq(merged.value("y"), Some("outer"))
}

///|
test "detach_ignores_replaced_context_on_non_identity_backend" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let backend : @context.ContextStorage = {
    current: () => preserving_copy(slot.val),
    set: context => slot.val = preserving_copy(context),
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(@context.Context::root().with_value("x", "outer"))
  @context.detach(@context.Context::root().with_value("x", "newer"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("x"), Some("newer"))
}
