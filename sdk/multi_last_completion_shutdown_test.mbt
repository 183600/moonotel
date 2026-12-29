///|
struct MultiLastCompletionChild {
  name : String
  events : Ref[Array[String]]
  closed : Ref[Bool]
  closes_exporter : Bool
}

///|
pub impl @sdk.SpanProcessor for MultiLastCompletionChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLastCompletionChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLastCompletionChild with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLastCompletionChild with fn drain_before_shutdown(
  self,
) {
  self.events.val.push(self.name + ":drain")
}

///|
pub impl @sdk.SpanProcessor for MultiLastCompletionChild with fn shutdown(self) {
  self.events.val.push(self.name + ":shutdown")
  if self.closes_exporter {
    self.closed.val = true
    self.events.val.push("exporter:shutdown")
  }
}

///|
pub extend MultiLastCompletionChild with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  shutdown,
}

///|
test "multi second completion round defers a copy shutdown from the last completion" {
  let events : Ref[Array[String]] = Ref([])
  let closed : Ref[Bool] = Ref(false)
  let original_child : MultiLastCompletionChild = {
    name: "original",
    events,
    closed,
    closes_exporter: false,
  }
  let added_child : MultiLastCompletionChild = {
    name: "added",
    events,
    closed,
    closes_exporter: true,
  }
  let original = @sdk.MultiSpanProcessor::new(processors=[original_child])
  let copy = original.with_processor(added_child)
  original.set_shutdown_completion(fn() {
    original.set_shutdown_completion(fn() {
      events.val.push("completion:start")
      copy.shutdown()
      events.val.push(
        if closed.val {
          "completion:closed"
        } else {
          "completion:open"
        },
      )
      events.val.push("completion:end")
    })
  })
  original.shutdown()
  assert_true(copy.is_shutdown())
  assert_true(closed.val)
  assert_eq(events.val, [
    "original:drain", "completion:start", "completion:open", "completion:end", "added:drain",
    "added:shutdown", "exporter:shutdown", "original:shutdown",
  ])
}
