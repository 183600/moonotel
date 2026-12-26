// An unrelated `with_context` scope with equal content on another flow must
// not block detach of this flow's attachment on an identity-preserving
// backend, where the scope's object is distinct from the installed context.

///|
test "detach_on_another_flow_is_not_blocked_by_equal_content_scope" {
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
    @context.Context::root().with_value("flow", "same"),
  )
  active.val = 0
  @context.with_context(
    @context.Context::root().with_value("flow", "same"),
    () => {
      active.val = 1
      @context.detach(token_b)
      assert_eq(slot_b.val.value("flow"), Some("root"))
      active.val = 0
    },
  )
}
