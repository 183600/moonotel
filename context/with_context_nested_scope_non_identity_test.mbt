///|
fn nested_scope_backend(slot : Ref[String]) -> @context.ContextStorage {
  {
    current: () => @context.Context::root().with_value("flow", slot.val),
    set: context => {
      slot.val = match context.value("flow") {
        Some(value) => value
        None => "root"
      }
    },
  }
}

///|
test "non_identity_nested_scope_detach_is_not_blocked_by_outer_equal_scope" {
  let slot : Ref[String] = Ref("root")
  let backend = nested_scope_backend(slot)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  @context.with_context(
    @context.Context::root().with_value("flow", "outer"),
    () => {
      @context.with_context(
        @context.Context::root().with_value("flow", "inner"),
        () => {
          let token = @context.attach(
            @context.Context::root().with_value("flow", "outer"),
          )
          assert_eq(slot.val, "outer")
          @context.detach(token)
          assert_eq(slot.val, "inner")
        },
      )
      assert_eq(slot.val, "outer")
    },
  )
  assert_eq(slot.val, "root")
}
