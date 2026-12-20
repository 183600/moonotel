// A `MultiSpanProcessor` can contain a child that is already directly draining
// while the provider shuts down. The composite must report that draining state
// to the provider and arm the child's shutdown completion, so the provider does
// not close an exporter that the outer child drain still needs.

///|
struct MultiDrainSharedExporter {
  events : Ref[Array[String]]
  mut closed : Bool
  mut exports : Int32
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for MultiDrainSharedExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  if self.closed {
    self.events.val.push("export:closed")
    return @sdk.ExportFailure("exporter is shut down")
  }
  self.exports = self.exports + 1
  self.events.val.push("export:ok")
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for MultiDrainSharedExporter with fn shutdown(self) {
  self.closed = true
  self.shutdowns = self.shutdowns + 1
  self.events.val.push("exporter:shutdown")
}

///|
struct DirectDrainMultiProviderChild {
  provider : Ref[@sdk.TracerProviderSdk?]
  exporter : &@sdk.SpanExporter
  events : Ref[Array[String]]
  completions : Array[() -> Unit]
  mut draining : Bool
  mut shutdown_called : Bool
}

///|
fn direct_drain_multi_provider_child(
  exporter : &@sdk.SpanExporter,
  events : Ref[Array[String]],
) -> DirectDrainMultiProviderChild {
  {
    provider: Ref(None),
    exporter,
    events,
    completions: [],
    draining: false,
    shutdown_called: false,
  }
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn drain_before_shutdown(
  self,
) {
  if self.draining || self.shutdown_called {
    return
  }
  self.draining = true
  self.events.val.push("child:drain-start")
  match self.provider.val {
    Some(provider) => provider.shutdown()
    None => ()
  }
  let _ = self.exporter.export_spans([])
  self.events.val.push("child:drain-end")
  self.draining = false
  if self.completions.length() > 0 {
    let pending = self.completions.copy()
    self.completions.clear()
    for completion in pending {
      completion()
    }
  }
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn is_draining(
  self,
) {
  self.draining
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn set_shutdown_completion(
  self,
  completion,
) {
  self.completions.push(completion)
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiProviderChild with fn shutdown(
  self,
) {
  self.shutdown_called = true
  self.events.val.push("child:shutdown")
}

///|
pub extend DirectDrainMultiProviderChild with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  is_draining,
  set_shutdown_completion,
  shutdown,
}

///|
struct MultiDrainShutdownSibling {
  exporter : &@sdk.SpanExporter
  events : Ref[Array[String]]
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanProcessor for MultiDrainShutdownSibling with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiDrainShutdownSibling with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiDrainShutdownSibling with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiDrainShutdownSibling with fn shutdown(self) {
  self.shutdowns = self.shutdowns + 1
  self.events.val.push("sibling:shutdown")
  self.exporter.shutdown()
}

///|
test "provider waits for a draining multi child before closing a shared exporter" {
  let events : Ref[Array[String]] = Ref([])
  let exporter : MultiDrainSharedExporter = {
    events,
    closed: false,
    exports: 0,
    shutdowns: 0,
  }
  let child = direct_drain_multi_provider_child(exporter, events)
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  let sibling : MultiDrainShutdownSibling = { exporter, events, shutdowns: 0, }
  let provider = @sdk.TracerProviderSdk::new(
    service_name="multi-child-draining",
  ).with_span_processors([multi, sibling])
  child.provider.val = Some(provider)
  child.drain_before_shutdown()
  assert_true(child.shutdown_called)
  assert_true(provider.is_shutdown())
  assert_true(multi.is_shutdown())
  assert_eq(sibling.shutdowns, 1)
  assert_true(exporter.closed)
  assert_eq(exporter.shutdowns, 1)
  assert_eq(exporter.exports, 1)
  assert_eq(events.val, [
    "child:drain-start", "export:ok", "child:drain-end", "child:shutdown", "sibling:shutdown",
    "exporter:shutdown",
  ])
}

///|
struct DeferredDrainMultiChild {
  events : Ref[Array[String]]
  completions : Array[() -> Unit]
  mut draining : Bool
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn drain_before_shutdown(
  self,
) {
  if self.draining || self.shutdowns > 0 {
    return
  }
  self.draining = true
  self.events.val.push("child:drain-start")
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn is_draining(
  self,
) {
  self.draining
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn set_shutdown_completion(
  self,
  completion,
) {
  self.completions.push(completion)
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainMultiChild with fn shutdown(self) {
  self.draining = false
  self.shutdowns = self.shutdowns + 1
  self.events.val.push("child:shutdown")
}

///|
pub extend DeferredDrainMultiChild with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  is_draining,
  set_shutdown_completion,
  shutdown,
}

///|
test "multi shutdown waits for a child that starts draining during the drain pass" {
  let events : Ref[Array[String]] = Ref([])
  let child : DeferredDrainMultiChild = {
    events,
    completions: [],
    draining: false,
    shutdowns: 0,
  }
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  multi.shutdown()
  assert_true(child.draining)
  assert_eq(child.shutdowns, 0)
  assert_eq(events.val, ["child:drain-start"])
  assert_true(multi.is_shutdown())
  assert_true(multi.is_draining())
  child.draining = false
  let completions = child.completions.copy()
  child.completions.clear()
  for completion in completions {
    completion()
  }
  assert_eq(child.shutdowns, 1)
  assert_eq(events.val, ["child:drain-start", "child:shutdown"])
}
