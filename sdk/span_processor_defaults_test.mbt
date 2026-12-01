///|
struct DefaultsProcessor {
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanProcessor for DefaultsProcessor with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DefaultsProcessor with fn on_end(self, _data) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DefaultsProcessor with fn force_flush(self) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanProcessor for DefaultsProcessor with fn shutdown(self) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
pub extend DefaultsProcessor with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  is_draining,
  set_shutdown_completion,
  shutdown,
}

///|
test "span_processor_defaults_are_no_ops" {
  let processor : DefaultsProcessor = { flushes: Ref(0), shutdowns: Ref(0) }
  assert_false(processor.is_draining())
  processor.drain_before_shutdown()
  let called : Ref[Bool] = Ref(false)
  processor.set_shutdown_completion(() => called.val = true)
  assert_false(called.val)
  let provider = @sdk.TracerProviderSdk::new(
    service_name="processor-defaults",
  ).with_span_processor(processor)
  provider.force_flush()
  provider.shutdown()
  assert_true(provider.is_shutdown())
  assert_eq(processor.flushes.val, 1)
  assert_eq(processor.shutdowns.val, 1)
}
