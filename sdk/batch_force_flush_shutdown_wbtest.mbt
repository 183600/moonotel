// A shutdown requested while `export_spans` is still on the stack must not
// close the exporter before the call returns. The outer flush drains the rest
// of the queue and closes the exporter only after its export call completed.

///|
fn shutdown_export_probe_span(name : String) -> SpanData {
  {
    name,
    span_context: @api.span_context(
      @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
      @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
      @api.TRACE_FLAGS_SAMPLED,
    ),
    parent_span_id: [],
    parent_is_remote: None,
    kind: @api.SpanKind::Internal,
    start_time_unix_nano: 1L,
    end_time_unix_nano: 2L,
    attributes: Map([]),
    events: [],
    links: [],
    dropped_attributes_count: 0,
    dropped_events_count: 0,
    dropped_links_count: 0,
    status: @api.StatusCode::Unset,
    status_description: "",
    resource: ResourceAttributes::new(Map([])),
    scope_name: "batch-force-flush-shutdown",
    scope_version: "",
    scope_schema_url: "",
    scope_attributes: Map([], capacity=1),
  }
}

///|
struct ShutdownDuringExportExporter {
  processor : Ref[&SpanProcessor?]
  batches : Ref[Int32]
  shutdowns : Ref[Int32]
  closed : Ref[Bool]
  exports_after_shutdown_returned : Ref[Int32]
}

///|
pub impl SpanExporter for ShutdownDuringExportExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.batches.val = self.batches.val + 1
  // Only the first batch requests shutdown; a reentrant export from the
  // shutdown drain must not request it again.
  let processor = self.processor.val
  self.processor.val = None
  match processor {
    Some(processor) => processor.shutdown()
    None => ()
  }
  if self.closed.val {
    self.exports_after_shutdown_returned.val = self.exports_after_shutdown_returned.val +
      1
  }
  ExportSuccess
}

///|
pub impl SpanExporter for ShutdownDuringExportExporter with fn force_flush(self) {
  let _ = self
}

///|
pub impl SpanExporter for ShutdownDuringExportExporter with fn shutdown(self) {
  self.shutdowns.val = self.shutdowns.val + 1
  self.closed.val = true
}

///|
test "batch_force_flush_defers_exporter_shutdown_until_export_returns" {
  let exporter : ShutdownDuringExportExporter = {
    processor: Ref(None),
    batches: Ref(0),
    shutdowns: Ref(0),
    closed: Ref(false),
    exports_after_shutdown_returned: Ref(0),
  }
  let processor = BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.push_span(shutdown_export_probe_span("shutdown-mid-export-0"))
  processor.push_span(shutdown_export_probe_span("shutdown-mid-export-1"))
  processor.push_span(shutdown_export_probe_span("shutdown-mid-export-2"))
  processor.push_span(shutdown_export_probe_span("shutdown-mid-export-3"))
  assert_eq(processor.queue_size(), 4)
  processor.force_flush()
  assert_true(processor.is_shutdown())
  assert_eq(processor.queue_size(), 0)
  assert_eq(exporter.batches.val, 2)
  assert_eq(exporter.exports_after_shutdown_returned.val, 0)
  assert_eq(exporter.shutdowns.val, 1)
}

///|
test "batch_on_end_defers_exporter_shutdown_until_export_returns" {
  let exporter : ShutdownDuringExportExporter = {
    processor: Ref(None),
    batches: Ref(0),
    shutdowns: Ref(0),
    closed: Ref(false),
    exports_after_shutdown_returned: Ref(0),
  }
  let processor = BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=1,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(shutdown_export_probe_span("shutdown-on-end"))
  assert_true(processor.is_shutdown())
  assert_eq(processor.queue_size(), 0)
  assert_eq(exporter.batches.val, 1)
  assert_eq(exporter.exports_after_shutdown_returned.val, 0)
  assert_eq(exporter.shutdowns.val, 1)
}
