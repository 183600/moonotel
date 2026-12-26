///|
struct DrainingMultiForceFlushChild {
  flushes : Ref[Int32]
  draining : Ref[Bool]
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn drain_before_shutdown(
  self,
) {
  let _ = self
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn is_draining(
  self,
) {
  self.draining.val
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn set_shutdown_completion(
  self,
  completion,
) {
  let _ = (self, completion)
}

///|
pub impl SpanProcessor for DrainingMultiForceFlushChild with fn shutdown(
  self,
) {
  let _ = self
}

///|
pub extend DrainingMultiForceFlushChild with SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  is_draining,
  set_shutdown_completion,
  shutdown,
}

///|
test "multi_force_flush_skips_children_while_shutdown_waits_for_drain" {
  let child : DrainingMultiForceFlushChild = {
    flushes: Ref(0),
    draining: Ref(true),
  }
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  multi.shutdown()
  assert_true(multi.is_shutdown())
  assert_true(multi.is_draining())
  multi.force_flush()
  assert_eq(child.flushes.val, 0)
}
