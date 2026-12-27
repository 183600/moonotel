// On a reconstructing backend, cleanup for one flow's `with_context` scope
// must preserve an equal-content attachment made concurrently by another flow.
// Matching the scope's active content against pending attachments must not
// consume another flow's token when the two flows happen to carry equal data.

///|
test "with_context_cleanup_preserves_equal_content_attachment_other_flow" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend : @context.ContextStorage = {
    current: () => {
      let slot = if active.val == 0 { slot_a.val } else { slot_b.val }
      @context.Context::root().with_value("backend", slot)
    },
    set: context => {
      let value = match context.value("backend") {
        Some(value) => value
        None => "root"
      }
      if active.val == 0 {
        slot_a.val = value
      } else {
        slot_b.val = value
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_b : Ref[@context.Context?] = Ref(None)
  @context.with_context(
    @context.Context::root().with_value("backend", "same"),
    () => {
      active.val = 1
      token_b.val = Some(
        @context.attach(@context.Context::root().with_value("backend", "same")),
      )
      active.val = 0
    },
  )
  assert_eq(slot_a.val, "root")
  assert_eq(slot_b.val, "same")
  active.val = 1
  @context.detach(token_b.val.unwrap())
  assert_eq(slot_b.val, "root")
}

///|
test "with_context_cleanup_discards_own_equal_content_attachment_other_flow_kept" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("root")
  let active : Ref[Int32] = Ref(0)
  let backend : @context.ContextStorage = {
    current: () => {
      let slot = if active.val == 0 { slot_a.val } else { slot_b.val }
      @context.Context::root().with_value("backend", slot)
    },
    set: context => {
      let value = match context.value("backend") {
        Some(value) => value
        None => "root"
      }
      if active.val == 0 {
        slot_a.val = value
      } else {
        slot_b.val = value
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_a : Ref[@context.Context?] = Ref(None)
  let token_b : Ref[@context.Context?] = Ref(None)
  @context.with_context(
    @context.Context::root().with_value("backend", "same"),
    () => {
      token_a.val = Some(
        @context.attach(@context.Context::root().with_value("backend", "same")),
      )
      active.val = 1
      token_b.val = Some(
        @context.attach(@context.Context::root().with_value("backend", "same")),
      )
      active.val = 0
    },
  )
  assert_eq(slot_a.val, "root")
  assert_eq(slot_b.val, "same")
  @context.detach(token_a.val.unwrap())
  assert_eq(slot_a.val, "root")
  active.val = 1
  @context.detach(token_b.val.unwrap())
  assert_eq(slot_b.val, "root")
}

///|
test "with_context_cleanup_preserves_other_flow_attach_with_equal_previous" {
  let slot_a : Ref[String] = Ref("root")
  let slot_b : Ref[String] = Ref("same")
  let active : Ref[Int32] = Ref(0)
  let backend : @context.ContextStorage = {
    current: () => {
      let slot = if active.val == 0 { slot_a.val } else { slot_b.val }
      @context.Context::root().with_value("backend", slot)
    },
    set: context => {
      let value = match context.value("backend") {
        Some(value) => value
        None => "root"
      }
      if active.val == 0 {
        slot_a.val = value
      } else {
        slot_b.val = value
      }
    },
  }
  let original = @context.set_context_storage(backend)
  defer @context.set_context_storage(original) |> ignore
  let token_b : Ref[@context.Context?] = Ref(None)
  @context.with_context(
    @context.Context::root().with_value("backend", "same"),
    () => {
      // Flow B's previous context also has content "same", so the
      // reconstructing backend makes its new attach look like it belongs to
      // flow A's scope.
      active.val = 1
      token_b.val = Some(
        @context.attach(
          @context.Context::root().with_value("backend", "B-attached"),
        ),
      )
      active.val = 0
    },
  )
  assert_eq(slot_a.val, "root")
  assert_eq(slot_b.val, "B-attached")
  active.val = 1
  @context.detach(token_b.val.unwrap())
  assert_eq(slot_b.val, "same")
  active.val = 0
}
