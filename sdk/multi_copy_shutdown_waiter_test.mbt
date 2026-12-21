///|
struct MultiShutdownWaiterProbe {
  name : String
  events : Ref[Array[String]]
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownWaiterProbe with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownWaiterProbe with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownWaiterProbe with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownWaiterProbe with fn drain_before_shutdown(
  self,
) {
  self.events.val.push(self.name + ":drain")
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownWaiterProbe with fn shutdown(self) {
  self.events.val.push(self.name + ":shutdown")
}

///|
pub extend MultiShutdownWaiterProbe with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  shutdown,
}

///|
test "multi completion runs a copy shutdown requested during the completion round" {
  let events : Ref[Array[String]] = Ref([])
  let original_child : MultiShutdownWaiterProbe = { name: "original", events, }
  let copy_child : MultiShutdownWaiterProbe = { name: "copy", events, }
  let original = @sdk.MultiSpanProcessor::new(processors=[original_child])
  let copy = original.with_processor(copy_child)
  let completions : Ref[Int32] = Ref(0)
  original.set_shutdown_completion(fn() {
    completions.val = completions.val + 1
    copy.shutdown()
  })
  original.shutdown()
  assert_eq(completions.val, 1)
  assert_true(original.is_shutdown())
  assert_true(copy.is_shutdown())
  assert_eq(events.val, [
    "original:drain", "copy:drain", "copy:shutdown", "original:shutdown",
  ])
}

///|
struct NestedCompletionMultiChild {
  events : Ref[Array[String]]
  mut draining : Bool
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn drain_before_shutdown(
  self,
) {
  self.events.val.push("child:drain")
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn is_draining(
  self,
) {
  self.draining
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn set_shutdown_completion(
  self,
  completion,
) {
  // Finish the simulated drain synchronously, then notify the processor so it
  // can complete before the outer round resumes.
  self.draining = false
  self.events.val.push("child:complete")
  completion()
}

///|
pub impl @sdk.SpanProcessor for NestedCompletionMultiChild with fn shutdown(
  self,
) {
  self.events.val.push("child:shutdown")
}

///|
pub extend NestedCompletionMultiChild with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  is_draining,
  set_shutdown_completion,
  shutdown,
}

///|
test "nested multi completion round runs waiters queued while completing" {
  let events : Ref[Array[String]] = Ref([])
  let child : NestedCompletionMultiChild = { events, draining: false, }
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  multi.set_shutdown_completion(fn() {
    events.val.push("completion:outer")
    child.draining = true
    multi.set_shutdown_completion(fn() {
      events.val.push("completion:inner")
      multi.shutdown()
    })
  })
  multi.shutdown()
  assert_true(multi.is_shutdown())
  assert_eq(events.val, [
    "child:drain", "completion:outer", "child:complete", "completion:inner", "child:shutdown",
  ])
}
