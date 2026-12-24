// A scoped context cleanup may only discard attachments leaked by its own
// logical flow. Attachments made concurrently by another flow on the same
// task-aware backend must keep their pending tokens so a later `detach` can
// still restore that flow.

///|
fn concurrent_flow_cleanup_storage(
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
test "with_context_cleanup_preserves_another_flows_pending_attachment" {
  let root = @context.Context::root().with_value("flow", "root")
  let slot_a : Ref[@context.Context] = Ref(root)
  let slot_b : Ref[@context.Context] = Ref(root)
  let active : Ref[Int32] = Ref(0)
  let backend = concurrent_flow_cleanup_storage(slot_a, slot_b, active)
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
      // Another task attaches and suspends while this flow's scope is open.
      active.val = 1
      token_b.val = Some(
        @context.attach(
          @context.Context::root().with_value("flow", "B-attached"),
        ),
      )
      active.val = 0
    },
  )
  assert_eq(slot_a.val.value("flow"), Some("root"))
  assert_eq(slot_b.val.value("flow"), Some("B-attached"))
  @context.detach(token_a.val.unwrap())
  assert_eq(slot_a.val.value("flow"), Some("root"))
  active.val = 1
  @context.detach(token_b.val.unwrap())
  assert_eq(slot_b.val.value("flow"), Some("root"))
}
