// Temporary probe: direct drains must honor a reentrant shutdown after the
// drain completes (PLAN: "outer drain owns the queue; later requests run after
// the drain ends"). Not intended to be committed.

///|
struct ProbeDirectDrainBatchExporter {
  mut shutdowns : Int32
  reenter : Ref[@sdk.BatchSpanProcessor?]
}

///|
pub impl @sdk.SpanExporter for ProbeDirectDrainBatchExporter with fn export_spans(
  self,
  _spans,
) {
  match self.reenter.val {
    Some(batch) => {
      self.reenter.val = None
      batch.shutdown()
    }
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ProbeDirectDrainBatchExporter with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
pub extend ProbeDirectDrainBatchExporter with @sdk.SpanExporter::{
  export_spans,
  shutdown,
}

///|
struct ProbeDirectDrainMultiChild {
  multi : Ref[@sdk.MultiSpanProcessor?]
  mut drains : Int32
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanProcessor for ProbeDirectDrainMultiChild with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for ProbeDirectDrainMultiChild with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for ProbeDirectDrainMultiChild with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for ProbeDirectDrainMultiChild with fn drain_before_shutdown(
  self,
) {
  self.drains = self.drains + 1
  match self.multi.val {
    Some(multi) => multi.shutdown()
    None => ()
  }
}

///|
pub impl @sdk.SpanProcessor for ProbeDirectDrainMultiChild with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
pub extend ProbeDirectDrainMultiChild with @sdk.SpanProcessor::{
  on_start,
  on_end,
  force_flush,
  drain_before_shutdown,
  shutdown,
}

///|
test "probe direct batch drain reentrant shutdown" {
  let reenter : Ref[@sdk.BatchSpanProcessor?] = Ref(None)
  let exporter : ProbeDirectDrainBatchExporter = { shutdowns: 0, reenter, }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  reenter.val = Some(batch)
  batch.on_end(probe_span("s0"))
  batch.drain_before_shutdown()
  assert_false(batch.is_shutdown())
  assert_eq(exporter.shutdowns, 0)
}

///|
test "probe direct multi drain reentrant shutdown" {
  let child : ProbeDirectDrainMultiChild = {
    multi: Ref(None),
    drains: 0,
    shutdowns: 0,
  }
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  child.multi.val = Some(multi)
  multi.drain_before_shutdown()
  assert_false(multi.is_shutdown())
  assert_eq(child.drains, 1)
  assert_eq(child.shutdowns, 0)
}
