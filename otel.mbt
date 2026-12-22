// `183600/moonotel` is the main entry package. It re-exports the API, SDK,
// propagation and OTLP exporter surface and offers a one-call initializer.

///|
pub using @api {
  type SpanContext,
  type SpanKind,
  type StatusCode,
  invalid_span_context,
  span_context,
  span_context_from_hex,
  bytes_to_hex,
  bytes_from_hex,
  byte_to_hex_char,
  is_zero,
  TRACE_FLAGS_SAMPLED,
  TRACE_FLAGS_RANDOM,
}

///|
pub using @sdk {
  type AttributeValue,
  type SpanData,
  type SpanEvent,
  type SpanLink,
  type SamplingDecision,
  type SamplingResult,
  type SamplingParameters,
  sampling_decision_record_and_sample,
  sampling_decision_record_only,
  sampling_decision_drop,
  sampling_result,
  type ExportResult,
  type Sampler,
  type SpanLimits,
  type IdGenerator,
  type Resource,
  type ResourceAttributes,
  trait ResourceDetector,
  type SpanSdk,
  type Tracer,
  type TracerProviderSdk,
  type SimpleSpanProcessor,
  type BatchSpanProcessor,
  type MultiSpanProcessor,
  type BatchConfig,
  type InMemorySpanExporter,
  type ConsoleSpanExporter,
  trait SpanProcessor,
  trait SpanExporter,
  global_tracer,
  global_tracer_provider,
  no_op_tracer_provider,
  set_global_tracer_provider,
  shutdown_global_tracer_provider,
  force_flush_global_tracer_provider,
  traces_exporter_enabled,
  traces_exporter_disabled,
  exporter_selected,
  redact_sensitive_query_string,
  SDK_VERSION,
  TELEMETRY_SDK_NAME,
  TELEMETRY_SDK_LANGUAGE,
  TELEMETRY_SDK_VERSION,
  // Semantic-convention attribute keys.
  HTTP_REQUEST_METHOD,
  HTTP_RESPONSE_STATUS_CODE,
  HTTP_REQUEST_BODY_SIZE,
  HTTP_RESPONSE_BODY_SIZE,
  HTTP_ROUTE,
  HTTP_REQUEST_HEADER_PREFIX,
  HTTP_RESPONSE_HEADER_PREFIX,
  URL_FULL,
  URL_SCHEME,
  URL_PATH,
  URL_QUERY,
  URL_FRAGMENT,
  SERVER_ADDRESS,
  SERVER_PORT,
  CLIENT_ADDRESS,
  CLIENT_PORT,
  USER_AGENT_ORIGINAL,
  NETWORK_TRANSPORT,
  NETWORK_PROTOCOL_NAME,
  NETWORK_PROTOCOL_VERSION,
  NETWORK_PEER_ADDRESS,
  NETWORK_PEER_PORT,
  ERROR_TYPE,
  SERVICE_NAME,
  SERVICE_VERSION,
  DEPLOYMENT_ENVIRONMENT_NAME,
  DEPLOYMENT_ENVIRONMENT,
  EXCEPTION_TYPE,
  EXCEPTION_MESSAGE,
  EXCEPTION_STACKTRACE,
  EXCEPTION_ESCAPED,
}

///|
pub using @context {
  type Context,
  type ContextStorage,
  current_context,
  current_span_context,
  attach,
  detach,
  with_context,
  with_context_async,
  with_span_context,
  set_context_storage,
}

// `Context::with_baggage_entries` and `Context::baggage_entries` use the
// context package's own baggage member type (it carries W3C properties). It is
// distinct from the propagation `BaggageEntry` re-exported below, so expose it
// under a name that is unambiguous for facade-only users.

///|
pub type ContextBaggageEntry = @context.BaggageEntry

///|
pub using @propagation {
  type TextMapCarrier,
  type Tracestate,
  trait TextMapPropagator,
  type TraceContextPropagator,
  type BaggagePropagator,
  type CompositePropagator,
  type BaggageEntry,
  TRACESTATE_MAX_MEMBERS,
  TRACESTATE_MAX_LENGTH,
  BAGGAGE_MAX_MEMBERS,
  BAGGAGE_MAX_BYTES,
  inject,
  extract,
  inject_context,
  extract_context,
  extract_context_with,
  set_global_propagator,
  global_propagator,
  reset_global_propagator,
  traceparent_header_name,
  tracestate_header_name,
  format_traceparent,
  parse_traceparent,
  parse_tracestate,
  extract_tracestate,
  inject_with_tracestate,
  baggage_header_name,
  context_baggage_header,
  inject_baggage,
  extract_baggage,
  extract_baggage_context,
  parse_baggage,
  format_baggage,
  percent_encode,
  percent_decode,
  percent_encoded_length,
  parse_baggage_entries,
  format_baggage_entries,
  extract_baggage_entries,
  inject_baggage_entries,
}

///|
pub using @otlp {
  type OtlpHttpConfig,
  type OtlpHttpExporter,
  type Transport,
  type TransportResponse,
  type RetryWait,
  OTLP_HTTP_PROTOBUF_PROTOCOL,
  OTLP_HTTP_JSON_PROTOCOL,
  OTLP_DEFAULT_MAX_REQUEST_SIZE,
  OTLP_DEFAULT_MAX_RESPONSE_SIZE,
  is_supported_protocol,
  is_json_protocol,
  effective_protocol,
  effective_compression,
  default_user_agent,
  normalize_size_limit,
  request_size_limit_failure,
  response_size_limit_failure,
  content_type_for_protocol,
  is_valid_http_header_name,
  is_valid_http_header_value,
  decode_export_response,
  decode_export_response_json,
  encode_trace_request,
  encode_trace_request_json,
}

// Apply the optional provider overrides in the order documented by `setup`.
// Detectors are merged last, so the attributes they detect override the
// environment resource and the explicit `resource`/`resource_attributes`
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

///|
fn console_span_processor() -> &@sdk.SpanProcessor {
  let processor : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(
    @sdk.ConsoleSpanExporter::new(),
  )
  processor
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
    endpoint?,
  )
  match headers {
    Some(values) => config.with_headers(values)
    None => config
  }
}

// The processor that feeds the OTLP exporter. An explicit `batch`
// configuration always selects the batch processor; otherwise `use_batch`
// selects between batch (the default) and simple processing.

///|
fn otlp_span_processor(
  exporter : @otlp.OtlpHttpExporter,
  use_batch? : Bool,
  batch? : @sdk.BatchConfig,
) -> &@sdk.SpanProcessor {
  match batch {
    Some(config) => {
      let value : &@sdk.SpanProcessor = @sdk.BatchSpanProcessor::with_config(
        exporter, config,
      )
      value
    }
    None =>
      if use_batch.unwrap_or(true) {
        let value : &@sdk.SpanProcessor = @sdk.BatchSpanProcessor::from_env(
          exporter,
        )
        value
      } else {
        let value : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(
          exporter,
        )
        value
      }
  }
}

// One-call setup: build a TracerProvider, optionally wire the exporters
// selected by `OTEL_TRACES_EXPORTER`, and install it as the process-wide
// provider.
//
// `endpoint` overrides the value read from the OTEL_EXPORTER_OTLP_*
// environment variables. `headers` is merged into the environment headers,
// overriding same-named entries case-insensitively. `resource` replaces the
// resource built from the environment, `resource_attributes` are merged into
// it, and `resource_detectors` are merged last, so their detected attributes
// override the environment and explicit resource values. `span_limits`
// replaces the limits read from the OTEL_SPAN_* environment variables, and
// `id_generator` replaces the default random trace/span ID generator.
//
// The exporters are selected by the `exporters` list when it is supplied and
// by the comma-separated `OTEL_TRACES_EXPORTER` environment variable
// otherwise: `otlp` (the default) installs the OTLP/HTTP exporter when a
// `transport` is supplied, `console` installs a `ConsoleSpanExporter` that
// prints every finished span, and `none` disables export. Spans are exported
// through a batch processor unless `use_batch` is false; `batch` overrides
// the queue size, export batch size and flush interval read from the
// OTEL_BSP_* environment variables. The console exporter always uses a simple
// processor.
//
// The OTLP exporter needs a `transport` to send the payload. When the OTLP
// exporter is selected but no transport is supplied, the console exporter is
// installed instead so that finished spans are still exported (and visible)
// instead of being dropped silently. Selecting `none`, or an exporter that is
// not supported, still installs nothing. When `OTEL_SDK_DISABLED=true`, no
// exporter or processor is installed, since the provider never records a span.
//
// The provider is installed as the process-wide provider unless
// `install_global` is false, which keeps it private (useful when several
// providers coexist in one process, or in tests where a global shutdown from
// unrelated code must not flush this provider's spans).

///|
pub fn setup(
  service_name? : String,
  resource? : @sdk.Resource,
  resource_attributes? : Map[String, @sdk.AttributeValue],
  resource_detectors? : Array[&@sdk.ResourceDetector],
  endpoint? : String,
  headers? : Map[String, String],
  sampler? : @sdk.Sampler,
  span_limits? : @sdk.SpanLimits,
  id_generator? : @sdk.IdGenerator,
  transport? : @otlp.Transport,
  exporters? : Array[String],
  use_batch? : Bool,
  batch? : @sdk.BatchConfig,
  install_global? : Bool,
) -> @sdk.TracerProviderSdk {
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
    let console_selected = @sdk.exporter_selected(exporters, "console")
    let otlp_selected = @sdk.exporter_selected(exporters, "otlp")
    if console_selected {
      provider = provider.with_span_processor(console_span_processor())
    }
    match transport {
      Some(send) =>
        if otlp_selected {
          let config = otlp_config_with_overrides(endpoint?, headers?)
          let exporter = @otlp.OtlpHttpExporter::new(config, send)
          provider = provider.with_span_processor(
            otlp_span_processor(exporter, use_batch?, batch?),
          )
        }
      None =>
        if otlp_selected && !console_selected {
          // The OTLP exporter is selected but there is no transport to send the
          // payload with, so fall back to the console exporter rather than
          // dropping every span silently.
          provider = provider.with_span_processor(console_span_processor())
        }
    }
  }
  if install_global.unwrap_or(true) {
    @sdk.set_global_tracer_provider(provider)
  }
  provider
}
