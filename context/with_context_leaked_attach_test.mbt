// An `attach` that is not detached before `with_context` returns must not leave
// a pending token that can later restore the scoped context or block outer
// attachments from being detached.

///|
fn leaked_attach_backend(slot : Ref[String]) -> @context.ContextStorage {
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
test "with_context_discards_attach_tokens_leaked_inside_scope" {
  let slot : Ref[String] = Ref("root")
  let backend = leaked_attach_backend(slot)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let leaked : Ref[@context.Context?] = Ref(None)
  @context.with_context(
    @context.Context::root().with_value("backend", "scope"),
    () => {
      leaked.val = Some(
        @context.attach(@context.Context::root().with_value("backend", "inner")),
      )
    },
  )
  assert_eq(slot.val, "root")
  let later = @context.attach(
    @context.Context::root().with_value("backend", "later"),
  )
  @context.detach(later)
  assert_eq(slot.val, "root")
  @context.detach(leaked.val.unwrap())
  assert_eq(slot.val, "root")
}

///|
test "with_context_cleanup_keeps_attachments_created_before_the_scope" {
  let slot : Ref[String] = Ref("root")
  let backend = leaked_attach_backend(slot)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("backend", "outer"),
  )
  let leaked : Ref[@context.Context?] = Ref(None)
  @context.with_context(
    @context.Context::root().with_value("backend", "scope"),
    () => {
      leaked.val = Some(
        @context.attach(@context.Context::root().with_value("backend", "inner")),
      )
    },
  )
  assert_eq(slot.val, "outer")
  @context.detach(outer)
  assert_eq(slot.val, "root")
  @context.detach(leaked.val.unwrap())
  assert_eq(slot.val, "root")
}
