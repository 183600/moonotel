// A shutdown requested while a processor is directly draining must complete
// after the outer drain finishes. The provider-owned drain path must still
// leave shared-exporter shutdown to the provider's later shutdown pass.

///|
struct DirectDrainSelfShutdownExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  exported : Ref[Array[String]]
  mut reenter : Bool
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for DirectDrainSelfShutdownExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.exported.val.push(data.name)
  }
  if self.reenter {
    self.reenter = false
    match self.processor.val {
      Some(processor) => processor.shutdown()
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for DirectDrainSelfShutdownExporter with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
test "direct batch drain completes a reentrant shutdown after exporting" {
  let exporter : DirectDrainSelfShutdownExporter = {
    processor: Ref(None),
    exported: Ref([]),
    reenter: true,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  exporter.processor.val = Some(batch)
  batch.on_end(probe_span("s0"))
  batch.on_end(probe_span("s1"))
  batch.drain_before_shutdown()
  assert_eq(exporter.exported.val, ["s0", "s1"])
  assert_eq(exporter.shutdowns, 1)
  assert_true(batch.is_shutdown())
  assert_eq(batch.queue_size(), 0)
  batch.shutdown()
  assert_eq(exporter.shutdowns, 1)
}

///|
struct DirectDrainMultiChild {
  name : String
  multi : Ref[@sdk.MultiSpanProcessor?]
  reenter : Bool
  events : Ref[Array[String]]
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiChild with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiChild with fn drain_before_shutdown(
  self,
) {
  self.events.val.push(self.name + ":drain")
  if self.reenter {
    match self.multi.val {
      Some(multi) => multi.shutdown()
      None => ()
    }
  }
}

///|
pub impl @sdk.SpanProcessor for DirectDrainMultiChild with fn shutdown(self) {
  self.events.val.push(self.name + ":shutdown")
}

///|
fn direct_drain_multi_child(
  name : String,
  events : Ref[Array[String]],
  reenter? : Bool,
) -> DirectDrainMultiChild {
  { name, multi: Ref(None), reenter: reenter.unwrap_or(false), events, }
}

///|
test "direct multi drain completes a reentrant shutdown after all children drain" {
  let events : Ref[Array[String]] = Ref([])
  let first = direct_drain_multi_child("a", events, reenter=true)
  let second = direct_drain_multi_child("b", events)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first, second])
  first.multi.val = Some(multi)
  multi.drain_before_shutdown()
  assert_eq(events.val, ["a:drain", "b:drain", "a:shutdown", "b:shutdown"])
  assert_true(multi.is_shutdown())
  multi.shutdown()
  assert_eq(events.val, ["a:drain", "b:drain", "a:shutdown", "b:shutdown"])
}
