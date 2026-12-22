// Tests that `defer` statements run when an awaited async call raises. This
// is the guarantee the scoped helpers (`Tracer::with_span_async`,
// `async_runtime.spawn`, ...) rely on to end spans and restore the previous
// context on the error path.

///|
async fn scoped_runner(f : async () -> Unit) -> Unit {
  let previous = @context.attach(
    @context.Context::root().with_value("scoped_runner", "on"),
  )
  defer @context.detach(previous)
  f()
}

///|
async test "defer runs when an awaited async call raises" {
  let caught : Ref[Bool] = Ref(false)
  scoped_runner(() => {
    @async.sleep(1)
    fail("boom")
  }) catch {
    _ => caught.val = true
  }
  assert_true(caught.val)
  assert_eq(@context.current_context().value("scoped_runner"), None)
}

///|
async test "with_context_async restores context and discards leaked attach" {
  let slot : Ref[String] = Ref("root")
  let backend = async_leaked_attach_backend(slot)
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let leaked : Ref[@context.Context?] = Ref(None)
  @context.with_context_async(
    @context.Context::root().with_value("backend", "scope"),
    async fn() {
      @async.sleep(0)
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
