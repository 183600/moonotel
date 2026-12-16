///|
struct SimpleShutdownCallbackExporter {
  processor : Ref[@sdk.SimpleSpanProcessor?]
  exported : Ref[Array[String]]
  mut shutdown_visible : Bool
  mut flushes : Int32
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for SimpleShutdownCallbackExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.exported.val.push(data.name)
  }
  match self.processor.val {
    Some(processor) => {
      self.processor.val = None
      processor.shutdown()
      self.shutdown_visible = processor.is_shutdown()
      processor.force_flush()
      processor.on_end(probe_span("nested"))
    }
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SimpleShutdownCallbackExporter with fn force_flush(
  self,
) {
  self.flushes = self.flushes + 1
}

///|
pub impl @sdk.SpanExporter for SimpleShutdownCallbackExporter with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
struct BatchShutdownCallbackExporter {
  processor : Ref[@sdk.BatchSpanProcessor?]
  exported : Ref[Array[String]]
  mut shutdown_visible : Bool
  mut flushes : Int32
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for BatchShutdownCallbackExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.exported.val.push(data.name)
  }
  match self.processor.val {
    Some(processor) => {
      self.processor.val = None
      processor.shutdown()
      self.shutdown_visible = processor.is_shutdown()
      processor.force_flush()
      processor.on_end(probe_span("nested"))
    }
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for BatchShutdownCallbackExporter with fn force_flush(
  self,
) {
  self.flushes = self.flushes + 1
}

///|
pub impl @sdk.SpanExporter for BatchShutdownCallbackExporter with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
test "simple_shutdown_from_export_callback_is_immediately_visible" {
  let exporter : SimpleShutdownCallbackExporter = {
    processor: Ref(None),
    exported: Ref([]),
    shutdown_visible: false,
    flushes: 0,
    shutdowns: 0,
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer"))
  assert_true(exporter.shutdown_visible)
  assert_eq(exporter.exported.val, ["outer"])
  assert_eq(exporter.flushes, 0)
  assert_eq(exporter.shutdowns, 1)
}

///|
test "batch_shutdown_from_export_callback_is_immediately_visible" {
  let exporter : BatchShutdownCallbackExporter = {
    processor: Ref(None),
    exported: Ref([]),
    shutdown_visible: false,
    flushes: 0,
    shutdowns: 0,
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=1,
    flush_interval_millis=1000000,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer"))
  assert_true(exporter.shutdown_visible)
  assert_eq(exporter.exported.val, ["outer"])
  assert_eq(exporter.flushes, 0)
  assert_eq(exporter.shutdowns, 1)
}

///|
struct MultiShutdownChild {
  multi : Ref[@sdk.MultiSpanProcessor?]
  name : String
  request_shutdown : Bool
  events : Ref[Array[String]]
  ended : Ref[Array[String]]
  shutdown_visible : Ref[Bool]
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownChild with fn on_start(self, _span) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownChild with fn on_end(self, data) {
  self.ended.val.push(self.name + ":" + data.name)
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownChild with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownChild with fn drain_before_shutdown(
  self,
) {
  self.events.val.push(self.name + ":drain")
  if self.request_shutdown {
    match self.multi.val {
      Some(multi) => {
        multi.shutdown()
        self.shutdown_visible.val = multi.is_shutdown()
        multi.on_end(probe_span("nested"))
      }
      None => ()
    }
  }
}

///|
pub impl @sdk.SpanProcessor for MultiShutdownChild with fn shutdown(self) {
  self.events.val.push(self.name + ":shutdown")
}

///|
test "multi_shutdown_from_child_drain_is_immediately_visible" {
  let events : Ref[Array[String]] = Ref([])
  let ended : Ref[Array[String]] = Ref([])
  let shutdown_visible = Ref(false)
  let first : MultiShutdownChild = {
    multi: Ref(None),
    name: "a",
    request_shutdown: true,
    events,
    ended,
    shutdown_visible,
  }
  let second : MultiShutdownChild = {
    multi: Ref(None),
    name: "b",
    request_shutdown: false,
    events,
    ended,
    shutdown_visible,
  }
  let multi = @sdk.MultiSpanProcessor::new(processors=[first, second])
  first.multi.val = Some(multi)
  multi.drain_before_shutdown()
  assert_true(shutdown_visible.val)
  assert_eq(ended.val, [])
  assert_eq(events.val, ["a:drain", "b:drain", "a:shutdown", "b:shutdown"])
}
