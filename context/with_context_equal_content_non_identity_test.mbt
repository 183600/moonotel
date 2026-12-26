// Detaching an outer token inside a `with_context` scope must not overwrite
// the scope even when a reconstructing backend reports the same content.

///|
fn equal_content_non_identity_storage(
  slot : Ref[String],
) -> @context.ContextStorage {
  {
    current: () => @context.Context::root().with_value("backend", slot.val),
    set: context => {
      slot.val = match context.value("backend") {
        Some(value) => value
        None => "root"
      }
    },
  }
}

///|
test "detach_outer_token_does_not_clobber_equal_non_identity_scope" {
  let slot : Ref[String] = Ref("root")
  let backend = equal_content_non_identity_storage(slot)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("backend", "same"),
  )
  @context.with_context(
    @context.Context::root().with_value("backend", "same"),
    () => {
      @context.detach(outer)
      assert_eq(slot.val, "same")
    },
  )
  assert_eq(slot.val, "same")
  @context.detach(outer)
  assert_eq(slot.val, "root")
}

///|
test "detach_outer_token_does_not_clobber_equal_scope" {
  let saved = @context.current_context()
  let context = @context.Context::root().with_value("mark", "same")
  let outer = @context.attach(context)
  @context.with_context(@context.current_context(), () => {
    @context.detach(outer)
    assert_eq(@context.current_context().value("mark"), Some("same"))
  })
  assert_eq(@context.current_context().value("mark"), Some("same"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), saved.value("mark"))
}
