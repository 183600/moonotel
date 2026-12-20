// A provider shutdown requested while a processor is already draining must
// finish draining its siblings again after that outer drain, because the outer
// drain may queue more spans for them before it ends.

///|
struct DeferredDrainExporter {
  exported : Ref[Array[String]]
  mut closed : Bool
}

///|
pub impl @sdk.SpanExporter for DeferredDrainExporter with fn export_spans(
  self,
  spans,
) {
  if self.closed {
    return @sdk.ExportFailure("exporter is shut down")
  }
  for data in spans {
    self.exported.val.push(data.name)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for DeferredDrainExporter with fn shutdown(self) {
  self.closed = true
}

///|
pub extend DeferredDrainExporter with @sdk.SpanExporter::{
  export_spans,
  shutdown,
}

///|
struct DeferredDrainProcessor {
  provider : Ref[@sdk.TracerProviderSdk?]
  sibling : Ref[@sdk.BatchSpanProcessor?]
  exporter : &@sdk.SpanExporter
  completions : Array[() -> Unit]
  mut draining : Bool
  mut shutdown_called : Bool
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn drain_before_shutdown(
  self,
) {
  if self.draining || self.shutdown_called {
    return
  }
  self.draining = true
  match self.provider.val {
    Some(provider) => provider.shutdown()
    None => ()
  }
  match self.sibling.val {
    Some(sibling) => sibling.on_end(probe_span("late"))
    None => ()
  }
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
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn drain_before_shutdown_from_provider(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn is_draining(self) {
  self.draining
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn set_shutdown_completion(
  self,
  completion,
) {
  self.completions.push(completion)
}

///|
pub impl @sdk.SpanProcessor for DeferredDrainProcessor with fn shutdown(self) {
  if self.shutdown_called {
    return
  }
  self.shutdown_called = true
  self.exporter.shutdown()
}

///|
pub extend DeferredDrainProcessor with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  drain_before_shutdown_from_provider,
  is_draining,
  set_shutdown_completion,
  shutdown,
}

///|
test "provider shutdown defers sibling drains until an active direct drain ends" {
  let exporter : DeferredDrainExporter = { exported: Ref([]), closed: false, }
  let sibling = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let processor : DeferredDrainProcessor = {
    provider: Ref(None),
    sibling: Ref(Some(sibling)),
    exporter,
    completions: [],
    draining: false,
    shutdown_called: false,
  }
  let provider = @sdk.TracerProviderSdk::new(
      service_name="provider-deferred-drain",
    )
    .with_span_processors([processor, sibling])
    .with_sampler(@sdk.Sampler::always_on())
  processor.provider.val = Some(provider)
  processor.drain_before_shutdown()
  assert_true(provider.is_shutdown())
  assert_true(processor.shutdown_called)
  assert_true(sibling.is_shutdown())
  assert_eq(exporter.exported.val, ["late"])
}
