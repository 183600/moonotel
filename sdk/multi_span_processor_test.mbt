///|
struct CompositeProbeProcessor {
  id : String
  log : Ref[Array[String]]
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanProcessor for CompositeProbeProcessor with fn on_start(
  self,
  span,
) {
  self.log.val.push(self.id + ":start:" + span.name())
}

///|
pub impl @sdk.SpanProcessor for CompositeProbeProcessor with fn on_end(
  self,
  data,
) {
  self.log.val.push(self.id + ":end:" + data.name)
}

///|
pub impl @sdk.SpanProcessor for CompositeProbeProcessor with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanProcessor for CompositeProbeProcessor with fn shutdown(self) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
fn composite_probe(
  id : String,
  log : Ref[Array[String]],
) -> CompositeProbeProcessor {
  { id, log, flushes: Ref(0), shutdowns: Ref(0), }
}

///|
test "multi_span_processor_forwards_in_order" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let second = composite_probe("second", log)
  let processors : Array[&@sdk.SpanProcessor] = [first, second]
  let multi = @sdk.MultiSpanProcessor::new(processors~)
  assert_eq(multi.processor_count(), 2)
  let provider = @sdk.TracerProviderSdk::new(service_name="multi")
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  provider.get_tracer("multi").start_root_span("root").end()
  assert_eq(log.val.length(), 4)
  assert_eq(log.val[0], "first:start:root")
  assert_eq(log.val[1], "second:start:root")
  assert_eq(log.val[2], "first:end:root")
  assert_eq(log.val[3], "second:end:root")
}

///|
test "multi_span_processor_forwards_events_to_a_repeated_child_once" {
  let log : Ref[Array[String]] = Ref([])
  let child = composite_probe("repeated", log)
  let shared : &@sdk.SpanProcessor = child
  let multi = @sdk.MultiSpanProcessor::new(processors=[shared, shared])
  let provider = @sdk.TracerProviderSdk::new(service_name="multi-repeated")
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  provider.get_tracer("multi-repeated").start_root_span("root").end()
  assert_eq(log.val.length(), 2)
  assert_eq(log.val[0], "repeated:start:root")
  assert_eq(log.val[1], "repeated:end:root")
}

///|
test "multi_span_processor_flushes_and_shuts_down_each_child_once" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let second = composite_probe("second", log)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first, second])
  multi.force_flush()
  multi.shutdown()
  multi.shutdown()
  multi.force_flush()
  assert_true(multi.is_shutdown())
  assert_eq(first.flushes.val, 1)
  assert_eq(second.flushes.val, 1)
  assert_eq(first.shutdowns.val, 1)
  assert_eq(second.shutdowns.val, 1)
}

///|
test "multi_span_processor_ignores_events_after_shutdown" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first])
  multi.shutdown()
  let provider = @sdk.TracerProviderSdk::new(service_name="multi-off").with_span_processor(
    multi,
  )
  provider.get_tracer("multi-off").start_root_span("late").end()
  assert_eq(log.val.length(), 0)
}

///|
test "multi_span_processor_with_processor_does_not_mutate_the_source" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let empty = @sdk.MultiSpanProcessor::new()
  let one = empty.with_processor(first)
  assert_eq(empty.processor_count(), 0)
  assert_eq(one.processor_count(), 1)
}

///|
test "shutdown_of_a_copy_releases_processors_added_after_the_source_shutdown" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first])
  multi.shutdown()
  assert_eq(first.shutdowns.val, 1)
  let second = composite_probe("second", log)
  let copy = multi.with_processor(second)
  assert_true(copy.is_shutdown())
  assert_eq(second.shutdowns.val, 0)
  // The new child is released once, and the child that was already shut down
  // is not shut down a second time through the copy.
  copy.shutdown()
  assert_eq(first.shutdowns.val, 1)
  assert_eq(second.shutdowns.val, 1)
}

///|
test "multi_span_processor_shutdown_is_visible_across_copies" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let second = composite_probe("second", log)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first])
  let copy = multi.with_processor(second)
  assert_false(copy.is_shutdown())
  multi.shutdown()
  assert_true(copy.is_shutdown())
  // Events reaching the copy after the original was shut down are ignored.
  let provider = @sdk.TracerProviderSdk::new(service_name="multi-copy")
    .with_span_processor(copy)
    .with_sampler(@sdk.Sampler::always_on())
  provider.get_tracer("multi-copy").start_root_span("late").end()
  assert_eq(log.val.length(), 0)
  copy.shutdown()
  assert_eq(first.shutdowns.val, 1)
  assert_eq(second.shutdowns.val, 1)
}

///|
test "provider_registers_several_processors_at_once" {
  let log : Ref[Array[String]] = Ref([])
  let first = composite_probe("first", log)
  let second = composite_probe("second", log)
  let provider = @sdk.TracerProviderSdk::new(service_name="multi-provider")
    .with_span_processors([first, second])
    .with_sampler(@sdk.Sampler::always_on())
  assert_eq(provider.processor_count(), 2)
  provider.get_tracer("multi-provider").start_root_span("root").end()
  assert_eq(log.val.length(), 4)
  assert_eq(log.val[0], "first:start:root")
  assert_eq(log.val[2], "first:end:root")
}

///|
test "provider_forwards_events_to_a_repeated_processor_once" {
  let log : Ref[Array[String]] = Ref([])
  let child = composite_probe("repeated", log)
  let shared : &@sdk.SpanProcessor = child
  let provider = @sdk.TracerProviderSdk::new(service_name="repeated-provider")
    .with_span_processors([shared, shared])
    .with_sampler(@sdk.Sampler::always_on())
  provider.get_tracer("repeated-provider").start_root_span("root").end()
  assert_eq(log.val.length(), 2)
  assert_eq(log.val[0], "repeated:start:root")
  assert_eq(log.val[1], "repeated:end:root")
}

///|
test "multi_span_processor_flushes_a_repeated_child_once" {
  let log : Ref[Array[String]] = Ref([])
  let child = composite_probe("repeated", log)
  // Register the same child object twice. Reusing one trait-object reference
  // keeps the duplicate detectable on every backend; coercing the value at
  // each use may allocate a fresh box (for example on wasm-gc), and object
  // identity is not defined for separate boxes.
  let shared : &@sdk.SpanProcessor = child
  let multi = @sdk.MultiSpanProcessor::new(processors=[shared, shared])
  multi.force_flush()
  assert_eq(child.flushes.val, 1)
  multi.shutdown()
  assert_eq(child.shutdowns.val, 1)
}

///|
struct ReentrantShutdownFlushProcessor {
  multi : Ref[@sdk.MultiSpanProcessor?]
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanProcessor for ReentrantShutdownFlushProcessor with fn on_start(
  self,
  span,
) {
  let _ = (self, span)
}

///|
pub impl @sdk.SpanProcessor for ReentrantShutdownFlushProcessor with fn on_end(
  self,
  data,
) {
  let _ = (self, data)
}

///|
pub impl @sdk.SpanProcessor for ReentrantShutdownFlushProcessor with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
  // Flushing the first child shuts the composite down while the outer flush is
  // still iterating. The outer loop must stop instead of touching the
  // remaining children after shutdown.
  match self.multi.val {
    Some(multi) => multi.shutdown()
    None => ()
  }
}

///|
pub impl @sdk.SpanProcessor for ReentrantShutdownFlushProcessor with fn shutdown(
  self,
) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "multi_span_processor_stops_flushing_after_a_reentrant_shutdown" {
  let log : Ref[Array[String]] = Ref([])
  let holder : Ref[@sdk.MultiSpanProcessor?] = Ref(None)
  let first : ReentrantShutdownFlushProcessor = {
    multi: holder,
    flushes: Ref(0),
    shutdowns: Ref(0),
  }
  let second = composite_probe("second", log)
  let processors : Array[&@sdk.SpanProcessor] = [first, second]
  let multi = @sdk.MultiSpanProcessor::new(processors~)
  holder.val = Some(multi)
  multi.force_flush()
  assert_eq(first.flushes.val, 1)
  assert_eq(first.shutdowns.val, 1)
  // Shutdown closed the remaining child before the outer flush reached it.
  assert_eq(second.flushes.val, 0)
  assert_eq(second.shutdowns.val, 1)
  assert_true(multi.is_shutdown())
}
