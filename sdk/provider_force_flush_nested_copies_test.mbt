///|
struct NestedProviderCopyFlushTrigger {
  copies : Ref[Array[@sdk.TracerProviderSdk]]
}

///|
pub impl SpanProcessor for NestedProviderCopyFlushTrigger with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl SpanProcessor for NestedProviderCopyFlushTrigger with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl SpanProcessor for NestedProviderCopyFlushTrigger with fn force_flush(
  self,
) {
  for copy in self.copies.val {
    copy.force_flush()
  }
}

///|
pub impl SpanProcessor for NestedProviderCopyFlushTrigger with fn shutdown(
  self,
) {
  let _ = self
}

///|
pub extend NestedProviderCopyFlushTrigger with SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  shutdown,
}

///|
test "provider_nested_copy_force_flush_skips_shared_processor_flushed_by_earlier_copy" {
  let log : Ref[Array[String]] = Ref([])
  let child = multi_copy_flush_child("shared", log)
  let shared : &@sdk.SpanProcessor = child
  let copies : Ref[Array[@sdk.TracerProviderSdk]] = Ref([])
  let trigger : NestedProviderCopyFlushTrigger = { copies, }
  let base = @sdk.TracerProviderSdk::new(
    service_name="nested-copy-flush",
  ).with_span_processor(trigger)
  let copy1 = base.with_span_processor(shared)
  let copy2 = base.with_span_processor(shared)
  copies.val = [copy1, copy2]
  base.force_flush()
  assert_eq(log.val, ["shared:flush"])
}

///|
test "provider_force_flush_skips_processors_while_shutdown_waits_for_drain" {
  let processor : DrainingMultiForceFlushChild = {
    flushes: Ref(0),
    draining: Ref(true),
  }
  let provider = @sdk.TracerProviderSdk::new(
    service_name="draining-force-flush",
  ).with_span_processor(processor)
  provider.shutdown()
  assert_true(provider.is_shutdown())
  provider.force_flush()
  assert_eq(processor.flushes.val, 0)
}
