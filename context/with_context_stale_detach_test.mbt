// Detaching an older token while a `with_context` scope is active must not
// overwrite the scoped context or consume the token. After the scope exits the
// outer attachment is still active and can be detached in order.

///|
test "detach_inside_with_context_does_not_clobber_the_scope" {
  let saved = @context.current_context()
  let scoped = @context.Context::root().with_value("mark", "scope")
  let outer = @context.attach(
    @context.Context::root().with_value("mark", "outer"),
  )
  @context.with_context(scoped, () => {
    @context.detach(outer)
    assert_eq(@context.current_context().value("mark"), Some("scope"))
  })
  assert_eq(@context.current_context().value("mark"), Some("outer"))
  @context.detach(outer)
  assert_eq(@context.current_context().value("mark"), saved.value("mark"))
}

///|
test "detach_inside_with_context_preserves_scope_on_non_identity_backend" {
  let slot : Ref[String] = Ref("root")
  let backend : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("backend", slot.val),
    set: context => {
      slot.val = match context.value("backend") {
        Some(value) => value
        None => "root"
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("backend", "outer"),
  )
  @context.with_context(
    @context.Context::root().with_value("backend", "scope"),
    () => {
      @context.detach(outer)
      assert_eq(slot.val, "scope")
    },
  )
  assert_eq(slot.val, "outer")
  @context.detach(outer)
  assert_eq(slot.val, "root")
}

///|
test "stale_detach_keeps_newer_equal_content_attachment_on_non_identity_backend" {
  let slot : Ref[String] = Ref("root")
  let backend : @context.ContextStorage = {
    current: () => @context.Context::root().with_value("backend", slot.val),
    set: context => {
      slot.val = match context.value("backend") {
        Some(value) => value
        None => "root"
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("backend", "same"),
  )
  let inner = @context.attach(
    @context.Context::root().with_value("backend", "same"),
  )
  @context.detach(outer)
  assert_eq(slot.val, "same")
  @context.detach(inner)
  assert_eq(slot.val, "same")
  @context.detach(outer)
  assert_eq(slot.val, "root")
}
