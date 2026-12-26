///|
struct NestedCopyFlushTrigger {
  copies : Ref[Array[@sdk.MultiSpanProcessor]]
}

///|
pub impl SpanProcessor for NestedCopyFlushTrigger with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl SpanProcessor for NestedCopyFlushTrigger with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl SpanProcessor for NestedCopyFlushTrigger with fn force_flush(self) {
  for copy in self.copies.val {
    copy.force_flush()
  }
}

///|
pub impl SpanProcessor for NestedCopyFlushTrigger with fn shutdown(self) {
  let _ = self
}

///|
pub extend NestedCopyFlushTrigger with SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  shutdown,
}

///|
test "multi_nested_copy_force_flush_skips_shared_child_flushed_by_earlier_copy" {
  let log : Ref[Array[String]] = Ref([])
  let child = multi_copy_flush_child("shared", log)
  let shared : &@sdk.SpanProcessor = child
  let copies : Ref[Array[@sdk.MultiSpanProcessor]] = Ref([])
  let trigger : NestedCopyFlushTrigger = { copies, }
  let base = @sdk.MultiSpanProcessor::new(processors=[trigger])
  let copy1 = base.with_processor(shared)
  let copy2 = base.with_processor(shared)
  copies.val = [copy1, copy2]
  base.force_flush()
  assert_eq(log.val, ["shared:flush"])
}
