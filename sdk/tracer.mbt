// The SDK Tracer. A tracer creates spans for one instrumentation scope and
// links them to an explicit parent SpanContext when one is supplied.

///|
pub struct Tracer {
  provider : TracerProviderSdk
  scope_name : String
  scope_version : String
  scope_schema_url : String
  scope_attributes : Map[String, AttributeValue]
}

// The instrumentation scope name of this tracer.

///|
pub fn Tracer::scope_name(self : Tracer) -> String {
  self.scope_name
}

// The instrumentation scope version of this tracer.

///|
pub fn Tracer::scope_version(self : Tracer) -> String {
  self.scope_version
}

// The instrumentation scope schema URL of this tracer, or an empty string
// when no schema URL was supplied.

///|
pub fn Tracer::scope_schema_url(self : Tracer) -> String {
  self.scope_schema_url
}

// A copy of the instrumentation scope attributes of this tracer.

///|
pub fn Tracer::scope_attributes(self : Tracer) -> Map[String, AttributeValue] {
  copy_attribute_map(self.scope_attributes)
}

// Whether this tracer can export spans. False when the SDK is disabled through
// `OTEL_SDK_DISABLED`, when no span processor is registered and after the
// provider has been shut down, as specified by the OpenTelemetry tracing SDK.
// A tracer with no processors may still create recording spans that remain
// readable by the application; those spans are simply not exported.

///|
pub fn Tracer::enabled(self : Tracer) -> Bool {
  !self.provider.disabled &&
  !self.provider.is_shutdown() &&
  self.provider.processor_count() > 0
}

// Assemble a span from provider and tracer state, so start paths do not repeat
// the resource, scope and processor plumbing.

///|
fn Tracer::build_span(
  self : Tracer,
  name : String,
  context : @api.SpanContext,
  parent_span_id : Array[Int32],
  parent_is_remote : Bool?,
  kind : @api.SpanKind,
  start_time_unix_nano : Int64,
  recording : Bool,
  links : Array[SpanLink]?,
) -> SpanSdk {
  create_span(
    name,
    context,
    parent_span_id,
    parent_is_remote,
    kind,
    start_time_unix_nano,
    recording,
    links,
    self.provider.span_limits(),
    self.provider.processors,
    self.provider.shutdown_called,
    self.provider.resource.snapshot(),
    self.scope_name,
    self.scope_version,
    self.scope_schema_url,
    self.scope_attributes,
  )
}

// Start a new span. When `parent` is a valid SpanContext, the new span joins
// that trace; otherwise the span is the root of a new trace. `links` may
// associate the new span with other spans in the same or a different trace.
// When the SDK is disabled or the provider has been shut down, the tracer acts
// as a no-op tracer: the returned span is non-recording and wraps the parent
// SpanContext (or an empty SpanContext for root spans).

///|
pub fn Tracer::start_span(
  self : Tracer,
  name : String,
  kind? : @api.SpanKind,
  parent? : @api.SpanContext,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> SpanSdk {
  let valid_parent = match parent {
    Some(ctx) => if has_live_valid_ids(ctx) { Some(ctx) } else { None }
    None => None
  }
  let parent_is_remote : Bool? = Some(
    match valid_parent {
      Some(ctx) => ctx.is_remote()
      None => false
    },
  )
  let span_kind = kind.unwrap_or(@api.SpanKind::Internal)
  let start_time = match start_time_unix_nano {
    Some(value) => value
    None => unix_nano_now()
  }
  if self.provider.disabled || self.provider.is_shutdown() {
    let context = match valid_parent {
      Some(ctx) => ctx.copy()
      None => @api.invalid_span_context()
    }
    return self.build_span(
      name,
      context,
      no_parent_span_id,
      None,
      span_kind,
      start_time,
      false,
      None,
    )
  }
  // A custom IdGenerator is expected to return a 16-byte nonzero trace ID and
  // an 8-byte nonzero span ID. If it returns anything else, the SDK falls back
  // to its random generator for that ID instead of creating an invalid
  // SpanContext that processors and exporters must drop.
  let (trace_id, trace_id_random, parent_span_id, tracestate) = match
    valid_parent {
    Some(ctx) =>
      (
        ctx.trace_id(),
        (ctx.trace_flags() & @api.TRACE_FLAGS_RANDOM) != 0,
        ctx.span_id(),
        ctx.tracestate(),
      )
    None => {
      let generated = self.provider.id_generator.generate_trace_id()
      if generated_id_is_valid(generated, 16) {
        (
          generated.copy(),
          self.provider.id_generator.generates_random_trace_ids(),
          no_parent_span_id,
          "",
        )
      } else {
        (
          fallback_id_generator().generate_trace_id(),
          true,
          no_parent_span_id,
          "",
        )
      }
    }
  }
  let generated_span_id = self.provider.id_generator.generate_span_id()
  let span_id = if generated_id_is_valid(generated_span_id, 8) {
    generated_span_id.copy()
  } else {
    fallback_id_generator().generate_span_id()
  }
  let span_attributes : Map[String, AttributeValue]? = match attributes {
    Some(values) => Some(copy_attribute_map(values))
    None => None
  }
  let sampler_attributes : Map[String, AttributeValue] = match span_attributes {
    Some(values) => copy_attribute_map(values)
    None => Map([])
  }
  let span_links : Array[SpanLink]? = match links {
    Some(values) => Some(copy_links(values))
    None => None
  }
  let sampler_links : Array[SpanLink] = match span_links {
    Some(values) => copy_links(values)
    None => []
  }
  let sampler_parent : @api.SpanContext? = match valid_parent {
    Some(ctx) => Some(ctx.copy())
    None => None
  }
  let sampling_result = self.provider.sampler.should_sample_result_parameters({
    parent: sampler_parent,
    trace_id: trace_id.copy(),
    name,
    kind: span_kind,
    attributes: sampler_attributes,
    links: sampler_links,
  })
  let decision = sampling_result.decision
  // The W3C random-trace-id flag describes the trace ID. Continuing a parent
  // preserves its flag; a root span sets it when the trace ID came from a
  // generator that meets the Level 2 randomness requirements. A fallback
  // trace ID always comes from the SDK's random generator.
  let random_flag = if trace_id_random { @api.TRACE_FLAGS_RANDOM } else { 0 }
  let flags = random_flag |
    (if decision.is_sampled && decision.is_recorded {
      @api.TRACE_FLAGS_SAMPLED
    } else {
      0
    })
  // A sampler may replace or clear the parent's tracestate. When it does not
  // return one, keep the parent's tracestate as the specification expects.
  let span_tracestate = match sampling_result.tracestate {
    Some(value) => value
    None => tracestate
  }
  let span_context = @api.span_context(
    trace_id,
    span_id,
    flags,
    tracestate=span_tracestate,
  )
  // Non-recording spans (DROP) keep no links, matching the SDK spec;
  // `create_span` ignores links for non-recording spans. Links whose
  // SpanContext is invalid are dropped unless they carry attributes or a
  // non-empty tracestate, and the link count/attribute limits are enforced,
  // as specified.
  let recorded_links : Array[SpanLink]? = if decision.is_recorded {
    span_links
  } else {
    None
  }
  let span = self.build_span(
    name,
    span_context,
    parent_span_id,
    parent_is_remote,
    span_kind,
    start_time,
    decision.is_recorded,
    recorded_links,
  )
  // Explicit span attributes are recorded first; sampling annotations only
  // fill keys that are still absent. An explicit attribute therefore wins on
  // a duplicate key and is never displaced by annotations when the span
  // attribute count limit is reached.
  match span_attributes {
    Some(attrs) => span.set_attributes(attrs)
    None => ()
  }
  if sampling_result.attributes.length() > 0 {
    span.set_attributes_if_absent(sampling_result.attributes)
  }
  if span.recording {
    let seen : Array[&SpanProcessor] = []
    for processor in self.provider.processors {
      // A processor may shut the provider down from inside `on_start`; the
      // remaining processors must not receive the callback afterwards.
      if self.provider.is_shutdown() {
        break
      }
      if !processor_in_array(seen, processor) {
        seen.push(processor)
        processor.on_start(span)
      }
    }
  }
  span
}

// Start a span whose parent is taken from a Context. When no context is
// passed, the current context (as installed via `@context.attach` or
// `@context.with_context`) is used.

///|
pub fn Tracer::start_span_with_context(
  self : Tracer,
  name : String,
  context? : @context.Context,
  kind? : @api.SpanKind,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> SpanSdk {
  let parent : @api.SpanContext? = match context {
    Some(ctx) => ctx.span_context()
    None => @context.current_span_context()
  }
  self.start_span(
    name,
    kind?,
    parent?,
    attributes?,
    links?,
    start_time_unix_nano?,
  )
}

// Start the span used by `with_span` and `with_span_async`: an explicit
// parent wins, otherwise the span is parented through the base context.

///|
fn Tracer::start_scoped_span(
  self : Tracer,
  name : String,
  context? : @context.Context,
  kind? : @api.SpanKind,
  parent? : @api.SpanContext,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> SpanSdk {
  match parent {
    Some(_) =>
      self.start_span(
        name,
        kind?,
        parent?,
        attributes?,
        links?,
        start_time_unix_nano?,
      )
    None =>
      self.start_span_with_context(
        name,
        context?,
        kind?,
        attributes?,
        links?,
        start_time_unix_nano?,
      )
  }
}

// The ambient base context for a scoped span: the explicit context when one
// was supplied, otherwise the current context.

///|
fn scoped_base_context(context? : @context.Context) -> @context.Context {
  match context {
    Some(value) => value
    None => @context.current_context()
  }
}

// Start a scoped span and derive the context that installs it as the current
// span. The caller scopes that context with `@context.with_context` or
// `@context.with_context_async` so leaked attachments inside the callback are
// discarded together with the scope.

///|
fn Tracer::start_scoped_span_and_context(
  self : Tracer,
  name : String,
  context? : @context.Context,
  kind? : @api.SpanKind,
  parent? : @api.SpanContext,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> (SpanSdk, @context.Context) {
  let span = self.start_scoped_span(
    name,
    context?,
    kind?,
    parent?,
    attributes?,
    links?,
    start_time_unix_nano?,
  )
  let base = scoped_base_context(context?)
  (span, base.with_span(span.context()))
}

// Run `f` with a new span that becomes the current span for the duration of
// the call, so spans started inside `f` link to it automatically. When
// `parent` is omitted the span is a child of the current context's span (or a
// root span); an explicit `context` supplies the ambient base context
// (including baggage) while an explicit `parent` overrides the span parent.
// The span is ended and the previous context restored when `f` returns or
// raises. An error raised by `f` is recorded on the span (following the
// exception semantic conventions: an `exception` event with
// `exception.escaped=true`, an `error.type` attribute and an `Error` status)
// before being re-raised; the span status is only overwritten when it has not
// already been set to `Ok`.

///|
pub fn[X] Tracer::with_span(
  self : Tracer,
  name : String,
  f : (SpanSdk) -> X raise,
  context? : @context.Context,
  kind? : @api.SpanKind,
  parent? : @api.SpanContext,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> X raise {
  let (span, scoped_context) = self.start_scoped_span_and_context(
    name,
    context?,
    kind?,
    parent?,
    attributes?,
    links?,
    start_time_unix_nano?,
  )
  @context.with_context(scoped_context, () => {
    defer span.end()
    f(span) catch {
      (error : Error) => {
        record_raised_error(span, error)
        raise error
      }
    }
  })
}

// Record an error raised by a scoped callback. The HTTP instrumentation
// records the same triple for failures: an `error.type` attribute, an `Error`
// status and the `exception` event. The SDK honors the `Ok` status being final,
// so a span the callback already marked `Ok` keeps it. Following the
// recording-errors convention, the status description is the exception message
// rather than a duplicate of `error.type`.

///|
fn record_raised_error(span : SpanSdk, error : Error) -> Unit {
  let type_name = error.to_string()
  let message = exception_message(error)
  span.set_attribute(ERROR_TYPE, StringValue(type_name))
  span.set_status(@api.StatusCode::Error, description=message)
  span.record_exception(error, escaped=true)
}

// Async counterpart of `with_span`: run the async `f` with a new span that
// becomes the current span until `f` returns or raises, so spans started
// inside `f` (including ones started after an await) link to it
// automatically. The span is ended and the previous context restored
// afterwards. An error raised by `f` is recorded on the span exactly like
// `with_span` (exception event, `error.type`, `Error` status unless `Ok` was
// already set) before being re-raised.

///|
pub async fn[X] Tracer::with_span_async(
  self : Tracer,
  name : String,
  f : async (SpanSdk) -> X,
  context? : @context.Context,
  kind? : @api.SpanKind,
  parent? : @api.SpanContext,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> X {
  let (span, scoped_context) = self.start_scoped_span_and_context(
    name,
    context?,
    kind?,
    parent?,
    attributes?,
    links?,
    start_time_unix_nano?,
  )
  @context.with_context_async(scoped_context, async fn() {
    defer span.end()
    f(span) catch {
      (error : Error) => {
        record_raised_error(span, error)
        raise error
      }
    }
  })
}

// Start a new root span with no parent.

///|
pub fn Tracer::start_root_span(
  self : Tracer,
  name : String,
  kind? : @api.SpanKind,
  attributes? : Map[String, AttributeValue],
  links? : Array[SpanLink],
  start_time_unix_nano? : Int64,
) -> SpanSdk {
  self.start_span(name, kind?, attributes?, links?, start_time_unix_nano?)
}
