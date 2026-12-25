// A task-aware backend that reconstructs Context values instead of preserving
// the installed object identity must still isolate concurrent flows for
// detach and scoped cleanup.

///|
fn reconstructing_task_aware_storage(
  slot_a : Ref[String],
  slot_b : Ref[String],
  active : Ref[Int32],
) -> @context.ContextStorage {
  {
    current: () => {
      let value = if active.val == 0 { slot_a.val } else { slot_b.val }
      @context.Context::root().with_value("flow", value)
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
test "non_identity_detach_ignores_a_newer_attachment_in_another_flow" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend = reconstructing_task_aware_storage(slot_a, slot_b, active)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a = @context.attach(
    @context.Context::root().with_value("flow", "A-inner"),
  )
  active.val = 1
  let token_b = @context.attach(
    @context.Context::root().with_value("flow", "B-inner"),
  )
  active.val = 0
  @context.detach(token_a)
  assert_eq(slot_a.val, "root")
  assert_eq(slot_b.val, "B-inner")
  active.val = 1
  @context.detach(token_b)
  assert_eq(slot_b.val, "root")
}

///|
test "non_identity_scope_cleanup_preserves_another_flows_attachment" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend = reconstructing_task_aware_storage(slot_a, slot_b, active)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a : Ref[@context.Context?] = Ref(None)
  let token_b : Ref[@context.Context?] = Ref(None)
  @context.with_context(
    @context.Context::root().with_value("flow", "A-scope"),
    () => {
      token_a.val = Some(
        @context.attach(@context.Context::root().with_value("flow", "A-inner")),
      )
      active.val = 1
      let first_b = @context.attach(
        @context.Context::root().with_value("flow", "B-inner"),
      )
      @context.detach(first_b)
      assert_eq(slot_b.val, "root")
      token_b.val = Some(
        @context.attach(
          @context.Context::root().with_value("flow", "B-attached"),
        ),
      )
      active.val = 0
    },
  )
  assert_eq(slot_a.val, "root")
  assert_eq(slot_b.val, "B-attached")
  @context.detach(token_a.val.unwrap())
  assert_eq(slot_a.val, "root")
  active.val = 1
  @context.detach(token_b.val.unwrap())
  assert_eq(slot_b.val, "root")
}
