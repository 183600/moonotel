///|
fn equal_content_task_aware_backend(
  slot_a : Ref[String],
  slot_b : Ref[String],
  active : Ref[Int32],
) -> @context.ContextStorage {
  {
    current: () => {
      let slot = if active.val == 0 { slot_a.val } else { slot_b.val }
      @context.Context::root().with_value("flow", slot)
    },
    set: context => {
      let value = match context.value("flow") {
        Some(value) => value
        None => "root"
      }
      if active.val == 0 {
        slot_a.val = value
      } else {
        slot_b.val = value
      }
    },
  }
}

///|
test "non_identity_detach_ignores_equal_content_attachment_in_another_flow" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend = equal_content_task_aware_backend(slot_a, slot_b, active)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a = @context.attach(
    @context.Context::root().with_value("flow", "same"),
  )
  active.val = 1
  let token_b = @context.attach(
    @context.Context::root().with_value("flow", "same"),
  )
  active.val = 0
  @context.detach(token_a)
  assert_eq(slot_a.val, "root")
  assert_eq(slot_b.val, "same")
  active.val = 1
  @context.detach(token_b)
  assert_eq(slot_b.val, "root")
}

///|
test "detach_blocks_nested_equal_attachment_even_inside_different_scope" {
  let slot : Ref[String] = Ref("root")
  let backend : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("flow", slot.val),
    set: context => {
      slot.val = match context.value("flow") {
        Some(value) => value
        None => "root"
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("flow", "same"),
  )
  @context.with_context(@context.Context::root().with_value("flow", "scope"), () => {
    let inner = @context.attach(
      @context.Context::root().with_value("flow", "same"),
    )
    @context.detach(outer)
    assert_eq(slot.val, "same")
    @context.detach(inner)
    assert_eq(slot.val, "scope")
  })
  assert_eq(slot.val, "same")
  @context.detach(outer)
  assert_eq(slot.val, "root")
}

///|
test "detach_uses_scope_identity_mode_when_backend_canonicalizes" {
  let slot : Ref[@context.Context] = Ref(@context.Context::root())
  let canonical : Ref[@context.Context?] = Ref(None)
  let backend : @context.ContextStorage = {
    current: () => slot.val,
    set: context => {
      if context.value("k") == Some("v") {
        match canonical.val {
          Some(existing) => slot.val = existing
          None => {
            canonical.val = Some(context)
            slot.val = context
          }
        }
      } else {
        slot.val = context
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(@context.Context::root().with_value("k", "v"))
  @context.with_context(@context.Context::root().with_value("k", "v"), () => {
    @context.detach(outer)
    assert_eq(@context.current_context().value("k"), Some("v"))
  })
  assert_eq(@context.current_context().value("k"), Some("v"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("k"), None)
}

///|
test "detach_blocks_same_flow_descendant_with_duplicate_equal_state" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend = equal_content_task_aware_backend(slot_a, slot_b, active)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a = @context.attach(
    @context.Context::root().with_value("flow", "same"),
  )
  active.val = 1
  let token_b = @context.attach(
    @context.Context::root().with_value("flow", "same"),
  )
  active.val = 0
  let token_child = @context.attach(
    @context.Context::root().with_value("flow", "child"),
  )
  @context.detach(token_a)
  assert_eq(slot_a.val, "child")
  @context.detach(token_child)
  assert_eq(slot_a.val, "same")
  @context.detach(token_a)
  assert_eq(slot_a.val, "root")
  active.val = 1
  @context.detach(token_b)
  assert_eq(slot_b.val, "root")
}

///|
test "non_identity_detach_not_blocked_by_equal_content_scope_in_another_flow" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend = equal_content_task_aware_backend(slot_a, slot_b, active)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a = @context.attach(
    @context.Context::root().with_value("flow", "same"),
  )
  active.val = 1
  @context.with_context(@context.Context::root().with_value("flow", "same"), () => {
    active.val = 0
    @context.detach(token_a)
    assert_eq(slot_a.val, "root")
    active.val = 1
  })
  assert_eq(slot_b.val, "root")
}
