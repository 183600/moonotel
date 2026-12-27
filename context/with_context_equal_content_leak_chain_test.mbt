// Multiple equal-content attachments leaked inside a `with_context` scope on
// a reconstructing backend must all be discarded in reverse attach order. An
// older leaked entry must not be removed first and leave a newer equal entry
// that blocks detaching an attachment made before the scope.

///|
fn equal_leak_chain_backend(slot : Ref[String]) -> @context.ContextStorage {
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
test "with_context_cleanup_discards_equal_content_leak_chain" {
  let slot : Ref[String] = Ref("root")
  let backend = equal_leak_chain_backend(slot)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let outer = @context.attach(
    @context.Context::root().with_value("flow", "outer"),
  )
  @context.with_context(@context.Context::root().with_value("flow", "scope"), () => {
    let _first = @context.attach(
      @context.Context::root().with_value("flow", "outer"),
    )
    let _second = @context.attach(
      @context.Context::root().with_value("flow", "outer"),
    )
  })
  assert_eq(slot.val, "outer")
  @context.detach(outer)
  assert_eq(slot.val, "root")
}
