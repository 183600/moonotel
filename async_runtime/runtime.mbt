// Native async runtime helpers for `183600/moonotel`: a background flush loop
// for batch span processors, context-aware task spawning and a one-call
// `setup` that exports spans over OTLP/HTTP from a background task.
//
// All helpers assume the caller runs inside `@async.with_task_group` (the
// standard structured-concurrency entry point of `moonbitlang/async`).

// Start a background flush loop for a batch processor: every
// `interval_millis` (the processor's own flush interval by default) the
// processor is ticked, and when the task group exits the processor is
// force-flushed.
//
// The loop is cancelled together with `group`, so no explicit shutdown is
// needed; spans still queued in the processor are flushed by the group defer
// as long as the exporter itself is synchronous.

///|
pub fn[G] spawn_flush_loop(
  group : @async.TaskGroup[G],
  processor : @sdk.BatchSpanProcessor,
  interval_millis? : Int32,
) -> Unit {
  let interval = match interval_millis {
    Some(value) => value
    None => processor.flush_interval_millis()
  }
  group.add_defer(() => processor.force_flush())
  if interval <= 0 {
    // Timed flushes are disabled for this processor; the defer above is the
    // only flush point.
    return
  }
  group.spawn_bg(no_wait=true) <| () => {
    while true {
      @async.sleep(interval)
      processor.tick()
    }
  }
}

// The context a spawned task starts with: the explicit context when one was
// supplied, otherwise the current context captured at the spawn site.

///|
fn context_or_current(context : @context.Context?) -> @context.Context {
  match context {
    Some(value) => value
    None => @context.current_context()
  }
}

// Run `f` with `carried` installed as the ambient context and restore the
// previous context when `f` finishes.

///|
async fn[X] with_attached_context(
  carried : @context.Context,
  f : async () -> X,
) -> X {
  let previous = @context.attach(carried)
  defer @context.detach(previous)
  f()
}

// Spawn a background task that starts with `context` (the current context
// when omitted) installed as the ambient context, and restores the previous
// context when it finishes. Use this instead of `TaskGroup::spawn_bg` to
// carry the current span and baggage into tasks that outlive the caller.
//
// The default context storage is process-wide, and the context is installed
// only at task entry. Interleaved tasks that read the ambient context still
// need explicit contexts or a task-aware backend.

///|
pub fn[G] spawn_bg(
  group : @async.TaskGroup[G],
  f : async () -> Unit,
  context? : @context.Context,
  no_wait? : Bool,
  allow_failure? : Bool,
) -> Unit {
  let carried = context_or_current(context)
  group.spawn_bg(
    () => with_attached_context(carried, f),
    no_wait?,
    allow_failure?,
  )
}

// Spawn a task that starts with `context` (the current context when omitted)
// installed as the ambient context, and restores the previous context when it
// finishes. Unlike `spawn_bg`, the returned task is joined through `group`
// and its result can be collected with `Task::wait`. The same default-storage
// caveat as `spawn_bg` applies.

///|
pub fn[G, X] spawn(
  group : @async.TaskGroup[G],
  f : async () -> X,
  context? : @context.Context,
  no_wait? : Bool,
  allow_failure? : Bool,
) -> @async.Task[X] {
  let carried = context_or_current(context)
  group.spawn(() => with_attached_context(carried, f), no_wait?, allow_failure?)
}

// Normalize an optional programmatic endpoint override. Blank values are
// unset, and surrounding whitespace is not part of the URL, matching the
// environment-variable path and `OtlpHttpConfig::new`. `setup` applies the
// same rule through `OtlpHttpConfig::with_endpoint_override`; this helper
// keeps the normalization contract directly testable.

///|
fn normalized_endpoint_override(endpoint : String?) -> String? {
  match endpoint {
    Some(value) => {
      let value = value.trim().to_owned()
      if value == "" {
        None
      } else {
        Some(value)
      }
    }
    None => None
  }
}

// Build the OTLP configuration from the environment, applying the
// programmatic endpoint and header overrides. Programmatic headers replace
// same-named environment headers case-insensitively but keep the other
// environment headers.

///|
fn otlp_config_with_overrides(
  endpoint? : String,
  headers? : Map[String, String],
) -> @otlp.OtlpHttpConfig {
  let config = @otlp.OtlpHttpConfig::from_env().with_endpoint_override(
    endpoint?=normalized_endpoint_override(endpoint),
  )
  match headers {
    Some(values) => config.with_headers(values)
    None => config
  }
}

// Apply the optional provider overrides in the order documented by `setup`.
// Resource detectors are merged last, so the attributes they detect override
// the environment resource and the explicit `resource`/`resource_attributes`
// values.

///|
fn provider_with_options(
  provider : @sdk.TracerProviderSdk,
  resource? : @sdk.Resource,
  resource_attributes? : Map[String, @sdk.AttributeValue],
  resource_detectors? : Array[&@sdk.ResourceDetector],
  sampler? : @sdk.Sampler,
  span_limits? : @sdk.SpanLimits,
  id_generator? : @sdk.IdGenerator,
) -> @sdk.TracerProviderSdk {
  let mut provider = provider
  match resource {
    Some(value) => provider = provider.with_resource(value)
    None => ()
  }
  match resource_attributes {
    Some(values) => provider = provider.with_resource_attributes(values)
    None => ()
  }
  match resource_detectors {
    Some(detectors) => provider = provider.with_resource_detectors(detectors)
    None => ()
  }
  match sampler {
    Some(value) => provider = provider.with_sampler(value)
    None => ()
  }
  match span_limits {
    Some(value) => provider = provider.with_span_limits(value)
    None => ()
  }
  match id_generator {
    Some(value) => provider = provider.with_id_generator(value)
    None => ()
  }
  provider
}

// Wrap a batch processor as a span processor and start its flush loop in
// `group`.

///|
fn[G] batch_processor_with_flush_loop(
  group : @async.TaskGroup[G],
  processor : @sdk.BatchSpanProcessor,
) -> &@sdk.SpanProcessor {
  spawn_flush_loop(group, processor)
  let span_processor : &@sdk.SpanProcessor = processor
  span_processor
}

// The processor that feeds the async OTLP exporter. An explicit `batch`
// configuration always selects the batch processor and its flush loop;
// otherwise `use_batch` selects between batch (with the flush loop) and simple
// processing. The async exporter's own queue performs the batching when no
// processor is used.

///|
fn[G] async_otlp_span_processor(
  exporter : OtlpHttpAsyncSpanExporter,
  group : @async.TaskGroup[G],
  use_batch? : Bool,
  batch? : @sdk.BatchConfig,
) -> &@sdk.SpanProcessor {
  match batch {
    Some(config) =>
      batch_processor_with_flush_loop(
        group,
        @sdk.BatchSpanProcessor::with_config(exporter, config),
      )
    None =>
      if use_batch.unwrap_or(false) {
        batch_processor_with_flush_loop(
          group,
          @sdk.BatchSpanProcessor::from_env(exporter),
        )
      } else {
        let processor : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(
          exporter,
        )
        processor
      }
  }
}

// One-call native setup: build a TracerProvider that exports over OTLP/HTTP
// through a background task in `group`, and install it as the process-wide
// provider. The exporters are selected by the `exporters` list when it is
// supplied and by the comma-separated `OTEL_TRACES_EXPORTER` environment
// variable otherwise: `otlp` (the default) installs the async OTLP exporter,
// `console` prints every finished span, and `none` disables export entirely
// (spans are recorded but not exported). When `OTEL_SDK_DISABLED=true`, no
// exporter or processor is installed, since the provider never records a span.
//
// `endpoint` overrides the value read from the OTEL_EXPORTER_OTLP_*
// environment variables, `headers` is merged into the environment headers
// (overriding same-named entries case-insensitively), `resource` replaces the
// resource built from the environment, `resource_attributes` are merged into
// it, and `resource_detectors` are merged last, so their detected attributes
// override the environment and explicit resource values. `span_limits`
// replaces the limits read from the OTEL_SPAN_* environment variables, and
// `id_generator` replaces the default random trace/span ID generator. Spans
// are handed to the background task when they end and sent in coalesced
// batches; pending spans are drained when the task group exits.
//
// When `use_batch` is true (or an explicit `batch` configuration is supplied),
// a `BatchSpanProcessor` is installed in front of the async exporter and a
// background flush loop is started in `group`. The batch defaults come from
// the standard OTEL_BSP_* variables. By default the async exporter's own queue
// performs the batching.
//
// The provider is installed as the process-wide provider unless
// `install_global` is false, which keeps it private (useful when several
// providers coexist in one process, or in tests where a global shutdown from
// unrelated code must not flush this provider's spans).

///|
pub fn[G] setup(
  group : @async.TaskGroup[G],
  service_name? : String,
  resource? : @sdk.Resource,
  resource_attributes? : Map[String, @sdk.AttributeValue],
  resource_detectors? : Array[&@sdk.ResourceDetector],
  endpoint? : String,
  headers? : Map[String, String],
  sampler? : @sdk.Sampler,
  span_limits? : @sdk.SpanLimits,
  id_generator? : @sdk.IdGenerator,
  exporters? : Array[String],
  max_queue_size? : Int32,
  use_batch? : Bool,
  batch? : @sdk.BatchConfig,
  install_global? : Bool,
) -> @sdk.TracerProviderSdk {
  // A blank programmatic endpoint is treated as unset, and programmatic
  // headers are merged into the environment headers instead of replacing them.
  let config = otlp_config_with_overrides(endpoint?, headers?)
  let mut provider = provider_with_options(
    @sdk.TracerProviderSdk::new(service_name?),
    resource?,
    resource_attributes?,
    resource_detectors?,
    sampler?,
    span_limits?,
    id_generator?,
  )
  if !provider.is_disabled() {
    if @sdk.exporter_selected(exporters, "console") {
      let processor : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(
        @sdk.ConsoleSpanExporter::new(),
      )
      provider = provider.with_span_processor(processor)
    }
    if @sdk.exporter_selected(exporters, "otlp") {
      let exporter = OtlpHttpAsyncSpanExporter::new(
        config,
        group,
        max_queue_size?,
      )
      provider = provider.with_span_processor(
        async_otlp_span_processor(exporter, group, use_batch?, batch?),
      )
    }
  }
  // The setup is scoped to `group`: once it exits, stop accepting spans so a
  // process-wide provider installed here cannot outlive the infrastructure it
  // was built with. For OTLP the exporter's sender also lives in `group`;
  // defer registration order makes this shutdown run before the exporter's
  // final drain, so queued spans are still flushed.
  group.add_defer(() => provider.shutdown())
  if install_global.unwrap_or(true) {
    @sdk.set_global_tracer_provider(provider)
  }
  provider
}
