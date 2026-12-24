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
