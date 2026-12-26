// A task-aware backend may have another flow's with_context scope open while
// this flow detaches its own attachment. The unrelated scope must not block
// the detach when the current context is this flow's installed attachment.

///|
test "detach_on_another_flow_is_not_blocked_by_unrelated_scope" {
  let root = @context.Context::root().with_value("flow", "root")
  let slot_a : Ref[@context.Context] = Ref(root)
  let slot_b : Ref[@context.Context] = Ref(root)
  let active : Ref[Int32] = Ref(0)
  let backend : @context.ContextStorage = {
    current: () => if active.val == 0 { slot_a.val } else { slot_b.val },
    set: context => {
      if active.val == 0 {
        slot_a.val = context
      } else {
        slot_b.val = context
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  active.val = 1
  let token_b = @context.attach(
    @context.Context::root().with_value("flow", "B-inner"),
  )
  active.val = 0
  @context.with_context(
    @context.Context::root().with_value("flow", "A-scope"),
    () => {
      active.val = 1
      @context.detach(token_b)
      assert_eq(slot_b.val.value("flow"), Some("root"))
      active.val = 0
    },
  )
}
