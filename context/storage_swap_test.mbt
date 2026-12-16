// Tests for the pluggable current-context storage backend.

///|
test "set_context_storage_routes_every_operation_through_the_backend" {
  let slot : Ref[String] = Ref("root")
  let backend : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("backend", slot.val),
    set: context => {
      slot.val = match context.value("backend") {
        Some(value) => value
        None => "<none>"
      }
    },
  }
  let previous = @context.set_context_storage(backend)
  defer @context.set_context_storage(previous) |> ignore
  assert_eq(@context.current_context().value("backend"), Some("root"))
  let before = @context.attach(
    @context.Context::root().with_value("backend", "inner"),
  )
  assert_eq(before.value("backend"), Some("root"))
  assert_eq(@context.current_context().value("backend"), Some("inner"))
  @context.detach(before)
  assert_eq(@context.current_context().value("backend"), Some("root"))
}

///|
test "swapping_storage_back_restores_the_global_slot" {
  let global_before = @context.current_context()
  let backend : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("swapped", "yes"),
    set: _ => (),
  }
  let previous = @context.set_context_storage(backend)
  assert_eq(@context.current_context().value("swapped"), Some("yes"))
  let _ = @context.set_context_storage(previous)
  assert_eq(
    @context.current_context().value("swapped"),
    global_before.value("swapped"),
  )
}

///|
test "detach_restores_the_previous_context_when_tokens_nest" {
  let a = @context.Context::root().with_value("mark", "a")
  let b = @context.Context::root().with_value("mark", "b")
  let outer = @context.attach(a)
  let inner = @context.attach(b)
  assert_eq(@context.current_context().value("mark"), Some("b"))
  @context.detach(inner)
  assert_eq(@context.current_context().value("mark"), Some("a"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), None)
}

///|
test "detach_is_idempotent_for_repeated_tokens" {
  let saved = @context.current_context()
  let token = @context.attach(@context.Context::root().with_value("k", "v"))
  @context.detach(token)
  @context.detach(token)
  assert_eq(@context.current_context().value("k"), saved.value("k"))
}

///|
test "stale_token_does_not_clobber_a_newer_attach" {
  let saved = @context.current_context()
  let first = @context.attach(
    @context.Context::root().with_value("mark", "first"),
  )
  @context.detach(first)
  let second = @context.attach(
    @context.Context::root().with_value("mark", "second"),
  )
  assert_eq(@context.current_context().value("mark"), Some("second"))
  // Detaching the already-spent token after a newer attach must be ignored.
  @context.detach(first)
  assert_eq(@context.current_context().value("mark"), Some("second"))
  @context.detach(second)
  assert_eq(@context.current_context().value("mark"), saved.value("mark"))
}

///|
test "non_token_detach_restores_through_the_current_backend" {
  let slot_a : Ref[String] = Ref("A-root")
  let slot_b : Ref[String] = Ref("B-root")
  let backend_a : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("backend", slot_a.val),
    set: context => {
      slot_a.val = match context.value("backend") {
        Some(value) => value
        None => "A-root"
      }
    },
  }
  let backend_b : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("backend", slot_b.val),
    set: context => {
      slot_b.val = match context.value("backend") {
        Some(value) => value
        None => "B-root"
      }
    },
  }
  let original = @context.set_context_storage(backend_a)
  defer @context.set_context_storage(original) |> ignore
  let _ = @context.set_context_storage(backend_b)
  // A context that was not returned by `attach` has no captured backend, so
  // the fallback restores through the backend that is current at `detach`.
  @context.detach(@context.Context::root().with_value("backend", "fallback"))
  assert_eq(slot_b.val, "fallback")
  assert_eq(slot_a.val, "A-root")
}

///|
test "stale_token_does_not_resurrect_an_older_context_after_nested_attach" {
  let saved = @context.current_context()
  let outer = @context.attach(
    @context.Context::root().with_value("mark", "outer"),
  )
  let inner = @context.attach(
    @context.Context::root().with_value("mark", "inner"),
  )
  @context.detach(inner)
  assert_eq(@context.current_context().value("mark"), Some("outer"))
  @context.detach(outer)
  let later = @context.attach(
    @context.Context::root().with_value("mark", "later"),
  )
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), Some("later"))
  @context.detach(later)
  assert_eq(@context.current_context().value("mark"), saved.value("mark"))
}

///|
test "out_of_order_detach_does_not_clobber_a_newer_attach" {
  let saved = @context.current_context()
  let outer = @context.attach(
    @context.Context::root().with_value("mark", "outer"),
  )
  let inner = @context.attach(
    @context.Context::root().with_value("mark", "inner"),
  )
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), Some("inner"))
  @context.detach(inner)
  assert_eq(@context.current_context().value("mark"), Some("outer"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), saved.value("mark"))
}
