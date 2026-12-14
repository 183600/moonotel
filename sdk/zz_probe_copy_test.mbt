test "probe copy direct drain completion" {
  let trigger = multi_copy_completion_processor()
  let copy_child = multi_copy_completion_processor()
  let extra = multi_copy_completion_processor()
  let original = @sdk.MultiSpanProcessor::new(processors=[trigger])
  let copy = original.with_processor(copy_child)
  let provider = @sdk.TracerProviderSdk::new(
      service_name="probe-copy-completion",
    )
    .with_span_processors([original, extra])
  trigger.provider.val = Some(provider)
  copy.drain_before_shutdown()
  println("trigger drains=\{trigger.drains.val} shutdowns=\{trigger.shutdowns.val}")
  println("copy_child drains=\{copy_child.drains.val} shutdowns=\{copy_child.shutdowns.val}")
  println("extra drains=\{extra.drains.val} shutdowns=\{extra.shutdowns.val}")
  println("original shutdown=\{original.is_shutdown()} copy shutdown=\{copy.is_shutdown()} provider shutdown=\{provider.is_shutdown()}")
}
