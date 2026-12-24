// `detach` must restore through the backend that served the matching
// `attach`, even when the process-wide storage backend is swapped in between.

///|
fn attach_detach_backend(
  slot : Ref[String],
  root : String,
) -> @context.ContextStorage {
  {
    current: () => @context.Context::root().with_value("backend", slot.val),
    set: context => {
      slot.val = match context.value("backend") {
        Some(value) => value
        None => root
      }
    },
  }
}

///|
test "detach_restores_the_backend_captured_at_attach" {
  let slot_a : Ref[String] = Ref("A-root")
  let slot_b : Ref[String] = Ref("B-root")
  let backend_a = attach_detach_backend(slot_a, "A-root")
  let backend_b = attach_detach_backend(slot_b, "B-root")
  let original = @context.set_context_storage(backend_a)
  defer @context.set_context_storage(original) |> ignore
  let token = @context.attach(
    @context.Context::root().with_value("backend", "A-inner"),
  )
  let _ = @context.set_context_storage(backend_b)
  @context.detach(token)
  let _ = @context.set_context_storage(backend_a)
  // Restoring through the current backend would leave A holding the scoped
  // value forever.
  assert_eq(slot_a.val, "A-root")
}

// A task-aware backend keeps one Context slot per logical flow and selects
// the flow through `active`. Both flows share the same process-wide
// `ContextStorage` value while only the selected slot changes during `current`
// and `set`.

///|
fn task_aware_storage(
  slot_a : Ref[@context.Context],
  slot_b : Ref[@context.Context],
  active : Ref[Int32],
) -> @context.ContextStorage {
  {
    current: () => if active.val == 0 { slot_a.val } else { slot_b.val },
    set: context => {
      if active.val == 0 {
        slot_a.val = context
      } else {
        slot_b.val = context
      }
    },
  }
}

///|
test "detach_restores_each_flow_on_a_shared_task_aware_backend" {
  let root = @context.Context::root().with_value("backend", "root")
  let slot_a : Ref[@context.Context] = Ref(root)
  let slot_b : Ref[@context.Context] = Ref(root)
  let active : Ref[Int32] = Ref(0)
  let backend = task_aware_storage(slot_a, slot_b, active)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a = @context.attach(
    @context.Context::root().with_value("backend", "A-inner"),
  )
  active.val = 1
  let token_b = @context.attach(
    @context.Context::root().with_value("backend", "B-inner"),
  )
  // Flow A detaches while flow B still has a newer attachment on the same
  // backend. Replacing only A's slot must not be treated as clobbering B.
  active.val = 0
  @context.detach(token_a)
  assert_eq(slot_a.val.value("backend"), Some("root"))
  assert_eq(slot_b.val.value("backend"), Some("B-inner"))
  active.val = 1
  @context.detach(token_b)
  assert_eq(slot_b.val.value("backend"), Some("root"))
}

///|
test "out_of_order_detach_of_equal_context_values_keeps_the_inner_attach" {
  let saved = @context.current_context()
  let context = @context.Context::root().with_value("mark", "same")
  let outer = @context.attach(context)
  let inner = @context.attach(context)
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), Some("same"))
  @context.detach(inner)
  assert_eq(@context.current_context().value("mark"), Some("same"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), saved.value("mark"))
}
