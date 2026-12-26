// `with_context` cleanup must discard attachments leaked inside the scope even
// when an outer attachment has the same visible content on a reconstructing
// backend.

///|
test "with_context_cleanup_discards_equal_content_leaked_attachment" {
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
  @context.with_context(
    @context.Context::root().with_value("backend", "same"),
    () => {
      let _leaked = @context.attach(
        @context.Context::root().with_value("backend", "same"),
      )
    },
  )
  @context.detach(outer)
  assert_eq(slot.val, "root")
}
