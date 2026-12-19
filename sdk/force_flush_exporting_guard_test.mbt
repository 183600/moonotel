// A provider or composite force flush requested while a sibling processor is
// exporting must not invoke the shared exporter's force-flush hook from inside
// `export_spans`. Individual processors refuse to reenter their exporter while
// an export is on the stack; the aggregate processors must preserve the same
// guarantee for children that share an exporter.

///|
struct ForceFlushDuringSiblingExportExporter {
  provider : Ref[@sdk.TracerProviderSdk?]
  multi : Ref[@sdk.MultiSpanProcessor?]
  mut exporting : Bool
  mut armed : Bool
  mut flushes : Int32
  mut flushes_while_exporting : Int32
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for ForceFlushDuringSiblingExportExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.exporting = true
  if self.armed {
    self.armed = false
    match self.provider.val {
      Some(provider) => provider.force_flush()
      None => ()
    }
    match self.multi.val {
      Some(multi) => multi.force_flush()
      None => ()
    }
  }
  self.exporting = false
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ForceFlushDuringSiblingExportExporter with fn force_flush(
  self,
) {
  self.flushes = self.flushes + 1
  if self.exporting {
    self.flushes_while_exporting = self.flushes_while_exporting + 1
  }
}

///|
pub impl @sdk.SpanExporter for ForceFlushDuringSiblingExportExporter with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
fn force_flush_during_sibling_export_exporter(
  provider? : @sdk.TracerProviderSdk,
  multi? : @sdk.MultiSpanProcessor,
) -> ForceFlushDuringSiblingExportExporter {
  {
    provider: Ref(provider),
    multi: Ref(multi),
    exporting: false,
    armed: true,
    flushes: 0,
    flushes_while_exporting: 0,
    shutdowns: 0,
  }
}

///|
test "provider_force_flush_from_export_spans_does_not_flush_a_sibling_processor" {
  let exporter = force_flush_during_sibling_export_exporter()
  let first = @sdk.SimpleSpanProcessor::new(exporter)
  let second = @sdk.SimpleSpanProcessor::new(exporter)
  let provider = @sdk.TracerProviderSdk::new(
    service_name="flush-sibling-provider",
  ).with_span_processors([first, second])
  exporter.provider.val = Some(provider)
  first.on_end(probe_span("outer"))
  assert_eq(exporter.flushes_while_exporting, 0)
  assert_eq(exporter.flushes, 0)
  provider.force_flush()
  assert_eq(exporter.flushes, 2)
}

///|
test "multi_force_flush_from_export_spans_does_not_flush_a_sibling_child" {
  let exporter = force_flush_during_sibling_export_exporter()
  let first = @sdk.SimpleSpanProcessor::new(exporter)
  let second = @sdk.SimpleSpanProcessor::new(exporter)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first, second])
  exporter.multi.val = Some(multi)
  first.on_end(probe_span("outer"))
  assert_eq(exporter.flushes_while_exporting, 0)
  assert_eq(exporter.flushes, 0)
  multi.force_flush()
  assert_eq(exporter.flushes, 2)
}
