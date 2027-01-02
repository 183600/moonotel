# 183600/moonotel

An OpenTelemetry **tracing MVP for MoonBit**. The library focuses on correct
trace semantics, a compact implementation, and straightforward integration with
`moonbitlang/async`. It is a library, not a collector: applications create
spans locally and ship them to any OTLP/HTTP backend.

- **Trace API and SDK** – `SpanContext`, `TracerProvider`, `Tracer`, recording
  spans, attributes, events, links, status, samplers and span processors.
- **W3C Trace Context and Baggage** – `traceparent` / `tracestate` and
  `baggage` injection and extraction, plus an in-memory `TextMapCarrier`.
- **OTLP/HTTP exporter** – encodes spans as an `ExportTraceServiceRequest`
  (protobuf or JSON), POSTs it to `<endpoint>/v1/traces`, and handles
  `partial_success` and retries.
- **`moonbitlang/async/http` instrumentation** – a one-call server wrapper and
  traced client helpers that create spans and propagate context automatically.
- **Facade package** – `183600/moonotel` re-exports the stable surface and
  provides a one-call `setup`.

The repository and MoonBit module are both `183600/moonotel`; the entry package
is the module root and is imported as `@moonotel`. The API, context,
propagation, SDK and synchronous OTLP encoder compile on every MoonBit target.
The async runtime, real HTTP transport and HTTP instrumentation require
`native` or `wasm` (not `wasm-gc`).

## Documentation map

| Document | Audience | Use it for |
| --- | --- | --- |
| `README.md` | Application developers | Installation, runnable examples, configuration and behavior guarantees |
| `PLAN.md` | Maintainers | Architecture, design decisions, test strategy and acceptance criteria |
| `examples/` | Everyone | End-to-end demos that can be run with `moon run` |

If you are new to the project, read [Quick start](#quick-start) for the shortest
working examples, then [Integration paths](#integration-paths) to pick the API
that fits your application. Configuration details are collected in the
[Configuration reference](#configuration-reference).

## Scope

Moonotel implements the OpenTelemetry **tracing** signal: the Trace API and
SDK, W3C Trace Context and Baggage, OTLP/HTTP export, and
`moonbitlang/async/http` instrumentation. Metrics, logs, a collector, and gRPC
export are intentionally out of scope. The split between target-independent
and native/wasm-only packages mirrors that scope: tracing data structures and
encoding stay portable, while networking and async scheduling live in the
platform-specific packages listed under [Packages](#packages).

## Integration paths

| Path | Best for | Entry point | What you configure |
| --- | --- | --- | --- |
| Direct SDK | Tests, custom processors, or a provider wired by hand | `@sdk.TracerProviderSdk` | Provider, processors and exporter |
| Facade setup | A process-wide provider with environment-based defaults | `@moonotel.setup` | Transport, exporter selection and batching |
| Async runtime | Native/wasm code that should export from a background task | `@async_runtime.setup` | Task group, exporter queue and batching |
| HTTP instrumentation | Automatic client/server spans around `moonbitlang/async/http` | `@server.run_server` / `@client.request` | Tracer, handlers and captured headers |

All paths share the same trace API, context, propagators, samplers and exporter
configuration. They differ only in who owns the provider, who drives batching,
and whether network I/O happens synchronously or in a background task. Start
with facade setup for a typical application; choose direct SDK wiring when a
test or library needs full control over processors and exporters, the async
runtime when a long-lived process should export from a background task, and the
HTTP helpers when spans should track `moonbitlang/async/http` requests. You can
pass the same provider to the HTTP helpers and build other spans with its
tracers.

## Quick start

The fastest way to see a span is the facade with the console exporter:

```moonbit
fn main raise {
  let provider = @moonotel.setup(service_name="demo", exporters=["console"])
  provider.get_tracer("demo").with_span("hello", fn(span) {
    span.set_string_attribute("greeting", "hello")
  })
  provider.shutdown()
}
```

For OTLP/HTTP, use `@async_runtime.setup` inside a task group. It owns the
background exporter and drains pending spans when the group exits:

```moonbit
async fn main raise {
  @async.with_task_group(group => {
    let provider = @async_runtime.setup(
      group,
      service_name="checkout",
      endpoint="http://localhost:4318",
    )
    provider.get_tracer("checkout").with_span("charge-card", fn(span) {
      span.set_string_attribute("payment.provider", "acme")
    })
  })
}
```

Both snippets assume the dependency is set up as described in
[Install](#install) and the imports shown in
[Getting started](#getting-started). `@moonotel.setup` installs the provider
process-wide by default; pass `install_global=false` when another component
owns the global provider. The async snippet has no explicit shutdown step
because leaving the task group flushes the exporter and shuts the provider
down.

For tests or custom wiring, skip the facade and build the provider directly:

```moonbit
let exporter = @sdk.InMemorySpanExporter::new()
let provider = @sdk.TracerProviderSdk::new(service_name="test")
  .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
provider.get_tracer("test").with_span("check", fn(span) {
  span.set_string_attribute("case", "direct-sdk")
})
assert_eq(exporter.exported_spans().length(), 1)
provider.shutdown()
```

The direct SDK path, custom processors, and the full configuration surface are
described below.

## Contents

**Overview**

- [Documentation map](#documentation-map)
- [Scope](#scope)
- [Integration paths](#integration-paths)
- [Quick start](#quick-start)
- [Request lifecycle](#request-lifecycle)

**Using moonotel**

- [Install](#install)
- [Getting started](#getting-started)
  - [Record a span](#record-a-span)
  - [Resources and detectors](#resources-and-detectors)
  - [Install a global provider](#install-a-global-provider)
  - [Use the async runtime](#use-the-async-runtime)
- [Examples](#examples)
- [Packages](#packages)

**Concepts and guides**

- [Spans, sampling, and processing](#spans-sampling-and-processing)
  - [Samplers](#samplers)
  - [Processors and batching](#processors-and-batching)
- [Context and baggage](#context-and-baggage)
- [Common patterns](#common-patterns)
  - [Parent and child spans](#parent-and-child-spans)
  - [A custom sampler](#a-custom-sampler)
  - [Inspect spans in tests](#inspect-spans-in-tests)
- [HTTP instrumentation](#http-instrumentation)
  - [Server](#server)
  - [Client](#client)
- [OTLP/HTTP export](#otlphttp-export)
  - [Endpoints](#endpoints)
  - [Environment variables](#environment-variables)
  - [Configuration precedence](#configuration-precedence)
  - [Headers](#headers)
  - [Retries, timeouts, and compression](#retries-timeouts-and-compression)
  - [Message size limits](#message-size-limits)
  - [Configuration and lifecycle](#configuration-and-lifecycle)
- [W3C propagation](#w3c-propagation)

**Reference**

- [Configuration reference](#configuration-reference)
  - [Defaults at a glance](#defaults-at-a-glance)
- [Troubleshooting](#troubleshooting)
- [Testing and CI](#testing-and-ci)
- [Development](#development)
- [License](#license)

## Request lifecycle

A request usually crosses four layers. The context is the hand-off point
between them: extraction creates it, span creation reads it, instrumentation
injects it, and the exporter only sees finished snapshots.

```text
incoming request
      │  extract traceparent / tracestate / baggage
      ▼
Context ──► Tracer ──► Span ──► SpanProcessor ──► SpanExporter
      ▲                 │                              │
      └── inject        └── attributes, events, status └── OTLP/HTTP
          outgoing request
```

The API, Context and propagation packages never perform I/O. The SDK records
and processes spans, while exporters own encoding and transport. This keeps the
core usable on every MoonBit target and makes the network boundary explicit.

## Install

The module is not yet published to the mooncakes registry, so
`moon add 183600/moonotel` does not work at the moment. Until it is published,
consume the module from a git checkout through a MoonBit workspace:

1. Declare the dependency in your application's `moon.mod` (the version must
   match the module's `moon.mod`):

   ```toml
   import {
     "183600/moonotel@0.1.0",
   }
   ```

2. Clone the repository next to your project and register both modules as
   workspace members:

   ```bash
   git clone https://github.com/183600/moonotel.git
   moon work init                # creates moon.work; skip if it exists
   moon work use ./moonotel
   moon work use ./path/to/your-app
   moon update
   ```

3. Import the packages you need in your own `moon.pkg`. For example, the root
   facade plus the SDK:

   ```text
   import {
     "183600/moonotel",
     "183600/moonotel/sdk",
   }
   ```

A facade-only application needs just the root package; it re-exports the stable
API, context, propagation, SDK and OTLP configuration surface:

```text
import {
  "183600/moonotel",
}
```

If a package from this repository is not listed in your `moon.pkg`, its types
and functions are not in scope, even when another moonotel package is already
imported.

## Getting started

The snippets use short package aliases. A `moon.pkg` import block covering the
packages shown in this README looks like this:

```text
import {
  "183600/moonotel" @moonotel,
  "183600/moonotel/api" @api,
  "183600/moonotel/context" @context,
  "183600/moonotel/sdk" @sdk,
  "183600/moonotel/propagation" @propagation,
  "183600/moonotel/exporter/otlp" @otlp,
}
```

The async runtime and HTTP instrumentation examples use these additional
packages:

```text
import {
  "moonbitlang/async",
  "moonbitlang/async/socket",
  "183600/moonotel/async_runtime" @async_runtime,
  "183600/moonotel/exporter/otlp_async" @otlp_async,
  "183600/moonotel/instrumentation/async_http_client" @client,
  "183600/moonotel/instrumentation/async_http_server" @server,
}
```

`moonbitlang/async` and `moonbitlang/async/socket` come from the async
library. Add `moonbitlang/async/http` when you name its types directly. The
async runtime, real OTLP transport and HTTP instrumentation packages target
native and wasm.

### Record a span

```moonbit
let exporter = @sdk.InMemorySpanExporter::new()
let provider = @sdk.TracerProviderSdk::new(service_name="checkout")
  .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
let tracer = provider.get_tracer("checkout", version="1.0.0")

let span = tracer.start_root_span("charge-card", kind=@api.SpanKind::Client)
span.set_attribute("payment.provider", @sdk.StringValue("acme"))
span.add_event("retry", attributes={ "attempt": @sdk.IntValue(1) })
span.set_status(@api.StatusCode::Ok)
span.end()
```

`start_root_span` always starts a new trace. To join an existing trace, pass a
parent `SpanContext` to `start_span`, or use `start_span_with_context` to read
it from a `Context`.

`get_tracer` also accepts `schema_url` and `attributes` to describe the
instrumentation scope. `Tracer::scope_schema_url` and `Tracer::scope_attributes`
expose them, and exporters emit them as the OTLP `InstrumentationScope`
attributes and `ScopeSpans.schema_url`; spans with a different scope identity
(schema URL or attributes) are grouped separately. A resource configured with
`Resource::with_schema_url` (or `schema_url=` on `Resource::new`) is exported as
`ResourceSpans.schema_url`, and resources with different schema URLs form
separate `ResourceSpans` groups. `Resource::merge` preserves the schema URL
when one side is empty or both sides match; conflicting non-empty schema URLs
clear the merged schema URL.

Attribute keys must be non-empty, as required by the OpenTelemetry data model.
An empty key passed to a span, event, link or resource setter is ignored: it is
not recorded, exported, or counted as dropped by a limit. Samplers likewise
never see empty keys in `SamplingParameters` attributes or link attributes.

`SimpleSpanProcessor` exports when a span ends. With a batch processor, call
`provider.force_flush()` before the process exits, then `provider.shutdown()`;
see [Configuration and lifecycle](#configuration-and-lifecycle).

### Resources and detectors

`TracerProviderSdk::new` starts from the resource built by
`Resource::from_env`: it reads `OTEL_RESOURCE_ATTRIBUTES` and
`OTEL_SERVICE_NAME` and adds the `telemetry.sdk.*` identity attributes.
`@moonotel.setup` exposes the provider's resource options:

- `resource=` replaces the environment-built resource.
- `resource_attributes=` merges individual attributes into it.
- `resource_detectors=` runs last and merges the detected resources in order;
  a later detector, and any detected value, overrides earlier and explicit
  values.

Implement the `ResourceDetector` trait to contribute attributes from a dynamic
source:

```moonbit
struct HostDetector {
  host : String
}

pub fn HostDetector::new(host : String) -> HostDetector {
  { host, }
}

pub impl @sdk.ResourceDetector for HostDetector with fn detect(self) {
  @sdk.Resource::new(
    attributes=Map([("host.name", @sdk.StringValue(self.host))]),
  )
}

pub extend HostDetector with @sdk.ResourceDetector::{detect}

let provider = @moonotel.setup(
  service_name="checkout",
  resource_detectors=[HostDetector::new("checkout-1")],
  exporters=["console"],
)
```

`setup` also accepts `sampler=`, `span_limits=` and `id_generator=` provider
overrides. Pass an `IdGenerator` built with `IdGenerator::new(...)` when trace
and span IDs must come from a custom source; the optional
`trace_id_is_random=true` argument makes root spans advertise the W3C random
trace ID flag when the generator really produces random IDs. The installed
generator is available to SDK embedders through `provider.id_generator()`.

For manual provider construction, `Resource::detect([...])` merges an ordered
detector list, and `TracerProviderSdk::with_resource_detectors` merges it into
an existing provider. Every finished `SpanData` carries a `ResourceAttributes`
snapshot in `data.resource`, including the resource schema URL. Snapshot
mutators such as `set`, `remove`, and `clear` are copy-on-write and never
change the provider's resource.

### Install a global provider

`@moonotel.setup` installs the provider process-wide and returns it. A
console-exporting setup is the shortest end-to-end path:

```moonbit
fn main raise {
  let provider = @moonotel.setup(
    service_name="checkout",
    exporters=["console"],
  )
  let tracer = provider.get_tracer("checkout")
  tracer.with_span("charge-card", fn(span) {
    span.set_string_attribute("payment.provider", "acme")
  })
  provider.force_flush()
  provider.shutdown()
}
```

Code that does not have the provider at hand can use
`@sdk.global_tracer("checkout")` or `@moonotel.global_tracer(...)` after
installation. Pass `install_global=false` to build and return a provider
without replacing the process-wide one, for example when several providers
coexist or a test must not disturb global state.

`setup` needs a transport to send OTLP. When OTLP is selected without one, it
installs a console exporter instead (unless `console` is already selected), so
finished spans remain visible instead of being silently dropped. Selecting
`none` installs no exporter.

### Use the async runtime

Applications targeting native or wasm that want the OTLP exporter to send from
a background task can call `@async_runtime.setup(group, ...)` inside a
`moonbitlang/async` task group. It accepts the same `service_name`, resource,
resource-detector, sampler, span-limit, ID-generator, endpoint, header,
exporter-selection and batch overrides, uses the same environment variables,
and drains pending spans when the group exits.

```moonbit
async fn main raise {
  @async.with_task_group(group => {
    let provider = @async_runtime.setup(
      group,
      service_name="checkout",
      endpoint="http://localhost:4318",
    )
    let tracer = provider.get_tracer("checkout")
    // Run traced work while the group is alive.
    tracer.with_span("charge-card", fn(span) {
      span.set_attribute("payment.provider", @sdk.StringValue("acme"))
    })
  })
  // The group exit flushed pending spans and shut the provider down.
}
```

The async setup uses the exporter's own queue by default. Pass `use_batch=true`
or an explicit `batch` configuration to put a `BatchSpanProcessor` and its
flush loop in front of it. `endpoint` overrides the OTLP URL, and `headers`
is merged into the environment headers; otherwise the standard
`OTEL_EXPORTER_OTLP_*` variables apply. The wire format defaults to
`http/protobuf`; set `OTEL_EXPORTER_OTLP_PROTOCOL=http/json` for JSON and
`OTEL_EXPORTER_OTLP_COMPRESSION=gzip` for compressed request bodies. Pass
`install_global=false` when several providers coexist in one process, or when
a test must not disturb the process-wide provider.

The async exporter's queue holds batches, not individual spans. `max_queue_size`
sets its capacity (default 256; values below 1 are treated as 1). When the
queue is full the oldest queued batch is discarded and counted by
`dropped_batches()`, while failed sends are counted by `export_failures()`.
This queue is separate from the `BatchSpanProcessor` queue configured through
`batch` or the `OTEL_BSP_*` variables, which is used only when
`use_batch=true`.

## Examples

The `examples/` directory contains runnable end-to-end demos:

| Example | Shows | Prerequisites | Run |
| --- | --- | --- | --- |
| `demo_server` | A traced server that prints finished spans | None; listens on `127.0.0.1:8080` | `moon run examples/demo_server --target native` |
| `demo_client` | A traced client that injects W3C context and baggage | `demo_server` running | `moon run examples/demo_client --target native` |
| `demo_otlp` | Server plus client exporting over OTLP/HTTP from a background task | An OTLP/HTTP collector, by default on `http://localhost:4318` | `moon run examples/demo_otlp --target native` |

`demo_otlp` honors `OTEL_EXPORTER_OTLP_*` when the collector is elsewhere. Start
an OTLP/HTTP receiver before running it; the OpenTelemetry Collector with an
`otlphttp` receiver on port 4318 is one option. Each example's `main.mbt`
documents its exact prerequisites.

## Packages

The `Targets` column reflects each package's `supported_targets`. The async
transport, async runtime, and HTTP instrumentation packages enable `native` and
`wasm`; they are not available on `wasm-gc`.

| Package | Purpose | Targets |
| --- | --- | --- |
| `183600/moonotel/api` | Trace API data types (`SpanContext`, `SpanKind`, `StatusCode`) | all |
| `183600/moonotel/context` | Immutable `Context` (current span and baggage) and current-context storage | all |
| `183600/moonotel/propagation` | W3C Trace Context and Baggage propagators | all |
| `183600/moonotel/sdk` | Tracer provider, spans, samplers, processors, semantic-convention keys | all |
| `183600/moonotel/exporter/otlp` | OTLP/HTTP encoder and exporter with an injectable transport | all |
| `183600/moonotel/exporter/otlp_async` | OTLP/HTTP exporter over the real async HTTP client | native+wasm |
| `183600/moonotel/async_runtime` | Async setup, batching exporter and context-aware task helpers built on `moonbitlang/async` | native+wasm |
| `183600/moonotel/instrumentation/async_http_client` | Traced `request` plus `get` / `post` / `put` / `delete` / `head` / `patch` / `options` / `trace` / `connect` helpers | native+wasm |
| `183600/moonotel/instrumentation/async_http_server` | `run_server` wrapper that traces every request | native+wasm |
| `183600/moonotel/instrumentation/http_header_capture` | Request and response header capture into span attributes | native+wasm |
| `183600/moonotel` | Re-exports, `setup`, global provider helpers | all |

Two implementation-only packages, `internal/http_common` and `internal/text`,
hold validation and text helpers shared by the exporters and HTTP
instrumentation. They are internal to this module and are not supported entry
points; import the public packages listed above instead.

## Spans, sampling, and processing

A recording span keeps its data readable after `end()`: the accessors return a
snapshot of the recorded attributes, events and links, including when the
provider has no processors registered.

`SpanSdk::wrap_context(ctx)` wraps an existing `SpanContext` in a
non-recording span, as required by the Trace API. The returned span reports the
original context (including its remote flag, sampling flags and tracestate),
discards name, attribute, event, link and status changes, never notifies span
processors, and is never exported. Wrapping an invalid context yields an empty
non-recording span.

A span also records whether its parent came from a remote peer.
`SpanSdk::parent_is_remote()` and `SpanData.parent_is_remote` return
`Some(false)` for a root span or a locally created parent, `Some(true)` for a
parent received through a propagator, and `None` when a manually constructed
`SpanData` leaves the origin unknown. OTLP exporters encode this state in
`Span.flags` bits 8-9; link flags use the same encoding for each link's
`SpanContext`.

`Tracer::with_span` and its async counterpart `Tracer::with_span_async` record
an error raised by their callback before re-raising it. They use the same triple
as the HTTP instrumentation: an `exception` event with `exception.type` /
`exception.message` and `exception.escaped=true` (the exception escapes the
span's scope), an `error.type` attribute, and an `Error` status. The
status description carries the exception message, following the recording-errors
convention, while `error.type` carries the exception type. The status is left
alone when the callback already set it to `Ok`, because `Ok` is final under the
OpenTelemetry status rules. The deferred `end()` and context restore still run
afterwards. OTLP encoders also follow the Trace API rule that a description is
meaningful only for `Error`: descriptions attached to `Ok` or `Unset` are
ignored, and an `Unset` status is omitted from the wire format.

A `SpanContext` snapshots its validity when it is constructed. The ID views are
read-only by contract. If an aliased ID array is shortened or zeroed anyway, the
context is treated as invalid wherever it is consumed:

- starting a child creates a new root trace;
- an attribute-less link is dropped, while a link carrying attributes or
  tracestate is kept;
- no all-zero `traceparent` is written.

The copying `trace_id()` / `span_id()` accessors and the `*_hex()` accessors
keep their canonical 16/8-byte and 32/16-character shapes by reporting a
shortened or grown ID as the all-zero ID. An invalid context is never reported
as remote.

### Samplers

The SDK provides `always_on`, `always_off`, `record_only`, `trace_id_ratio_based`
and `parent_based(root)`. The default is `parent_based(always_on)`.

The ratio sampler uses the rightmost 8 bytes of the trace ID with a
deterministic threshold. A timestamp or other structured prefix therefore does
not bias the decision, a given trace ID always gets the same decision, and a
higher ratio samples every trace that a lower ratio would. The exact
`TraceIdRatioBased` algorithm is not standardized; the OpenTelemetry
specification explicitly warns that different SDKs may disagree. Most SDKs use
the rightmost 8 bytes, so decisions usually agree, but do not assume
bit-for-bit compatibility with another language's SDK.

`always_record(root)` wraps a sampler so spans it would drop are still recorded
locally (`RECORD_ONLY`) without being exported. This lets processors see every
span.

`Sampler::with_shutdown` attaches a cleanup callback to a sampler. If the
sampler is already shut down, the callback runs immediately; otherwise
`TracerProviderSdk::shutdown` invokes it once for the provider's sampler.
`parent_based` and `always_record` forward the call to their delegates. A
shut-down sampler drops further sampling decisions, as required by the
OpenTelemetry SDK specification.

### Processors and batching

- `SimpleSpanProcessor` exports when a span ends.
- `BatchSpanProcessor` uses a bounded queue and exports in batches.
- `MultiSpanProcessor` forwards each lifecycle event to its distinct child
  processors. `with_processor` returns a copy that shares per-child
  shutdown/drain state with the original, and `processor_count` reports the
  number of registered entries. It coordinates reentrant flush and shutdown
  across copies, as described under
  [Configuration and lifecycle](#configuration-and-lifecycle).

`SpanProcessor` also supports the (development-status) OpenTelemetry
`OnEnding` hook. It runs synchronously inside `SpanSdk::end` after the end
timestamp is set but before the span is frozen, so a processor may still add
attributes, events or links, rename the span or change its status. Every
`OnEnding` callback runs before any `OnEnd` callback, reentrant `end` calls
from a callback are ignored, and the hook has a no-op default.

Both implement `SpanProcessor::force_flush`: they complete their own pending
exports and then call `SpanExporter::force_flush`, so a custom exporter can
flush internal buffers. The exporter method has a no-op default for exporters
that send synchronously and keep no state of their own.

`BatchSpanProcessor` keeps span completion cheap in the common case: `on_end`
only enqueues, and export failures are counted separately in
`export_failures()`. The effective export batch size is capped at the queue
size, so the synchronous processor normally flushes as soon as a batch is full.
The queue-overflow path is defensive: if the queue ever fills, the oldest
buffered span is overwritten and counted by `dropped_spans()`.

Export itself runs synchronously: once the live queue reaches
`max_export_batch_size`, the batch is exported on the thread that ended the
span, and `tick()` likewise exports on its caller. The async exporter in
`183600/moonotel/exporter/otlp_async`, wired up by `@async_runtime.setup`, moves
this work off the hot path. Queue size, batch size, and flush interval are
configurable through `BatchConfig` and the `OTEL_BSP_*` variables. Timed flushes
are driven by `tick()` or by span completion, so a quiet application should call
`tick()` from its own loop or use the async runtime helper.

## Context and baggage

`Context` is an immutable chain carrying the current span and baggage entries
(a string value plus optional W3C properties).
`@context.with_context(ctx, fn() { ... })` and its async counterpart
`@context.with_context_async(ctx, async fn() { ... })`, `attach` / `detach`, and
`with_span_context` scope it. `Tracer::start_span_with_context` picks up the
current context automatically. `attach` returns the previous context and
`detach` restores it; treat the returned value as an opaque restore token and
do not inspect or modify it. Detaching a token that has already been detached
is a no-op (including after a newer `attach`), so a stale token cannot
overwrite the newer context.

The default ambient storage is a single process-global slot, which is correct
for synchronous single-flow code. It is not coroutine-local. Concurrent tasks
that interleave `attach` / `detach` must pass an explicit `Context` to the code
they run (the HTTP instrumentation does this) or install a task-aware backend
with `@context.set_context_storage`.

```moonbit
let ctx = @context.Context::root().with_baggage(Map([("tenant", "acme")]))
@context.with_context(ctx, fn() {
  // Spans created here inherit `ctx` as their ambient base context.
  tracer.with_span("work", fn(span) {
    span.set_string_attribute("tenant", "acme")
  })
})
```

An empty baggage update (`with_baggage(Map([]))`, or `without_baggage()`) hides
every value stored in outer contexts while keeping values added afterwards.
Baggage names must be non-empty, as required by the OpenTelemetry Baggage API;
setters and removals silently ignore an empty name, and a non-empty update whose
names are all invalid leaves the context unchanged.

`Context::with_baggage_entries` and `Context::baggage_entries` use
`@moonotel.ContextBaggageEntry` (an alias of `@context.BaggageEntry`), which
carries W3C baggage properties. It is distinct from the propagation
`BaggageEntry` used by the `baggage` header helpers. Members keep their input
order; when a key repeats, its last value wins and replaces the earlier
occurrence.

## Common patterns

### Parent and child spans

`with_span` installs the new span as the current span for the duration of the
callback, so nested calls form a trace without passing the parent explicitly.
The callback form also ends the span and restores the previous context even
when the callback raises.

```moonbit
tracer.with_span("checkout", fn(_parent) {
  tracer.with_span("charge-card", fn(child) {
    child.set_string_attribute("payment.provider", "acme")
  })
})
```

For work that interleaves with other tasks, pass an explicit `Context` instead
of relying on the default ambient slot. The `@async_runtime` spawn helpers
install the captured context when a task starts, but they do not make the
default slot coroutine-local; interleaved tasks still need explicit contexts or
a task-aware backend.

To continue a trace received from another service, pass the extracted context
explicitly:

```moonbit
let parent = @propagation.extract(carrier) // SpanContext?
let span = match parent {
  Some(ctx) => tracer.start_span("handle-request", parent=ctx)
  None => tracer.start_root_span("handle-request")
}
```

### A custom sampler

A sampler sees the parent, trace ID, name, kind, attributes and links of every
new span. Return one of the three shared decisions; returning a decision that
records but does not sample keeps the span local while excluding it from
export.

```moonbit
let sampler = @sdk.Sampler::new("DropHealthChecks", fn(parameters) {
  if parameters.name == "health-check" {
    @sdk.sampling_decision_drop()
  } else {
    @sdk.sampling_decision_record_and_sample()
  }
})
let provider = @sdk.TracerProviderSdk::new(service_name="checkout")
  .with_sampler(sampler)
```

A sampler can also attach annotations to the span it samples. Build it with
`Sampler::new_result` and return a `SamplingResult`:

```moonbit
let sampler = @sdk.Sampler::new_result("Annotating", fn(parameters) {
  @sdk.sampling_result(
    @sdk.sampling_decision_record_and_sample(),
    attributes=Map([
      ("sampling.reason", @sdk.StringValue("route")),
    ]),
    tracestate="vendor=route",
  )
})
```

The result's attributes supplement the attributes passed to span creation:
explicit span attributes are recorded first, win on a duplicate key, and are
never displaced by sampler annotations when the span attribute count limit is
reached. Omitting `tracestate` preserves the parent's tracestate; pass an empty
string to clear it. `parent_based` and `always_record` forward annotations from
their delegates. `Sampler::new` remains the decision-only constructor.

### Inspect spans in tests

`InMemorySpanExporter` stores deep copies, so tests can inspect spans without a
collector and without sharing mutable data with the SDK.

```moonbit
let exporter = @sdk.InMemorySpanExporter::new()
let provider = @sdk.TracerProviderSdk::new(service_name="test")
  .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))

provider.get_tracer("test").with_span("unit", fn(span) {
  span.set_status(@api.StatusCode::Ok)
})
assert_eq(exporter.exported_spans().length(), 1)
```

## HTTP instrumentation

The instrumentation packages target native and wasm, matching the async HTTP
stack; the wasm-gc backend does not support these packages. They degrade
gracefully: when no tracer is available, the wrappers simply forward the
request.

Spans created by both wrappers receive the request method and URL/server
attributes known before the request, so a custom sampler sees them in
`SamplingParameters::attributes`.

URL attributes replace userinfo with the semantic-conventions
`REDACTED:REDACTED@` marker and redact the values of the well-known sensitive
query parameters listed by the HTTP semantic conventions (`X-Amz-Signature`,
`X-Amz-Credential`, `X-Amz-Security-Token`, `AWSAccessKeyId`, `Signature`,
`sig`, and `X-Goog-Signature`). Matching is case-sensitive, as recommended by
the semantic conventions. Because the async transport cannot use URI
userinfo, the client also removes it entirely before connecting; credentials
embedded in the URL are not converted into an `Authorization` header. Captured
header values and `user_agent.original`
have surrounding HTTP optional whitespace removed. The server records the
received `User-Agent`; the client records the `User-Agent` it actually sent,
including one supplied by the HTTP client when the caller did not set it.

Both wrappers record `http.request.body.size` and `http.response.body.size`
when the size is known and non-zero. The server records the declared
`Content-Length` of a request (unless a `Transfer-Encoding` makes it
unreliable) and the UTF-8 length of the response body it writes. The client
records the size of the in-memory request body it sends and the response size
implied by the response framing; an automatically decompressed response
without a trustworthy `Content-Length` keeps its size unknown. A response that
carries no payload (`1xx`, `204`, `205`, `304`, or a successful `CONNECT`)
omits the response body size even when a server sends a stray `Content-Length`.
For a `HEAD` response, which carries no payload, both wrappers use a valid
`Content-Length` header as the size of the representation, as recommended by
the semantic conventions, unless the response status (such as `1xx` or `204`)
forbids that header.

### Server

```moonbit
async fn main raise {
  let provider = @sdk.TracerProviderSdk::new(service_name="greeter")
    .with_span_processor(
      @sdk.SimpleSpanProcessor::new(@sdk.ConsoleSpanExporter::new()),
    )
  let tracer = provider.get_tracer("greeter")
  let addr = @socket.Addr::parse("127.0.0.1:8080")
  @server.run_server(addr, call => {
    // `call.start_span("db.query")` creates children parented to the request.
    ignore(call.set_route("/hello"))
    call.respond(200, body="hello")
  }, tracer~)
}
```

The server runs until it is cancelled or its accept loop fails; the example
prints each finished span through the console exporter. Replace the exporter
with the OTLP setup from [OTLP/HTTP export](#otlphttp-export) to ship the spans
to a collector.

`run_server` extracts the W3C context (`traceparent`, `tracestate` and
`baggage`) from each request, starts a `Server` span with the standard HTTP
attributes (`http.request.method`, `url.path`, `url.query`, `server.address`,
`client.address`, `network.transport`, `network.peer.address`, …), installs the
context while the handler runs, and ends the span afterwards.

#### Forwarded headers

When a reverse proxy supplies forwarding headers, the server resolves the
original request metadata as follows:

- **Host and scheme.** `server.address` / `server.port` prefer
  `Forwarded#host` / `X-Forwarded-Host`; `url.scheme` prefers
  `Forwarded#proto` / `X-Forwarded-Proto`, falls back to the scheme of an
  absolute-form request target, and otherwise uses `http`.
- **Client.** `client.address` / `client.port` prefer the original client in
  `Forwarded#for` / `X-Forwarded-For` when it contains an IP literal, while
  `network.peer.address` / `network.peer.port` always describe the immediate
  TCP peer. The standardized `Forwarded#for` requires bracketed IPv6 literals;
  the de-facto `X-Forwarded-For` also accepts bare IPv6. An RFC 7239 obfuscated
  port still contributes the address but leaves `client.port` unset.
- **Malformed and missing values.** A `Forwarded` header without `for` falls
  through to `X-Forwarded-For`, but a malformed `Forwarded#for` is
  authoritative: it suppresses `X-Forwarded-For` and the client attributes fall
  back to the immediate peer, so a client-supplied `X-Forwarded-For` cannot
  override a proxy's standardized header. Malformed `Forwarded#host` and
  `Forwarded#proto` values are ignored in favor of their `X-Forwarded-*`
  counterparts or the request target.
- **Ports.** An authority without an explicit port uses the default for `http`
  (80) or `https` (443); an unknown request-target scheme leaves
  `server.port` unset instead of assuming 80.

Deployments should strip these headers from untrusted clients if the proxy does
not overwrite them.

- `set_route` records `http.route` and renames the span to `METHOD route`; an
  empty or blank route is ignored because no route was matched.
- `respond` records `http.response.status_code` and marks 5xx spans as `Error`.
  A request has exactly one final response, so calls after the first successful
  `respond` are ignored. A negative or malformed response `Content-Length` is
  dropped so the transport can add valid chunked or zero-length framing
  instead of aborting the connection task. A `Content-Length` supplied for a
  1xx, 204, or successful
  (2xx) CONNECT response is also dropped because RFC 9110 forbids it on those
  statuses.
- Handler exceptions are recorded as `exception` events and re-raised.
- `http_method()`, `header(name)` and `span_context()` expose the request
  method, a header lookup and the server span context to the handler.
- `start_span` creates a child span explicitly parented to the request, even
  when several connections run concurrently.
- `run_server_on` serves on an existing `@http.Server` (for example one bound
  to port 0) and records the direct TCP peer as `client.*` and
  `network.peer.*`, like `run_server`. The server is closed when the accept
  loop stops.

### Client

```moonbit
let exporter = @sdk.InMemorySpanExporter::new()
let provider = @sdk.TracerProviderSdk::new(service_name="checkout")
  .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
let tracer = provider.get_tracer("checkout")

let (response, body) = @client.get(
  "http://127.0.0.1:8080/hello",
  tracer~,
)
println("status: \{response.code}, body: \{body.text()}")
provider.shutdown()
assert_eq(exporter.exported_spans().length(), 1)
```

The `get` / `post` / `put` / `delete` / `head` / `patch` / `options` / `trace` /
`connect` helpers all accept the same `tracer` argument; use `request` when the
method or body framing must be controlled explicitly.

Each call starts a `Client` span, injects the current trace context and baggage
through the global propagator, and records the method, URL, resolved server
address/port, `network.transport` (`tcp`, since the `moonbitlang/async` HTTP
client connects over TCP) and response status. It marks 4xx/5xx responses as
`Error`.

- **Server address and port.** Only URLs with an explicit scheme and authority
  record `server.address` / `server.port`; a relative reference cannot
  contribute those attributes. The default port is inferred only for `http`
  (80) and `https` (443): an unknown scheme without an explicit port records
  the address but omits `server.port` instead of assuming 80.
- **URL fields and userinfo.** `url.full` redacts credentials in both absolute
  URLs and network-path references (`//user:pass@host/path`) as
  `REDACTED:REDACTED`, and the client passes the URL to the transport without
  userinfo so the credentials do not become part of the host name. A non-empty
  `url.fragment` is recorded separately; an empty fragment is omitted.
- **User-Agent and request framing.** `user_agent.original` records the
  request's `User-Agent` value. A usable caller-supplied `Content-Length`
  selects fixed-length body framing, while a malformed or negative value is
  ignored and the body is sent with chunked encoding; `Transfer-Encoding`
  remains transport-managed.

## OTLP/HTTP export

`exporter/otlp` is transport-agnostic: provide a
`(url, headers, body) -> TransportResponse` function (a test double, a custom
client, …) and the exporter handles encoding, headers, status handling and
retries. Wire the exporter into the SDK with a processor:

```moonbit
let transport : @otlp.Transport = fn(url, headers, body) {
  // Send `body` to `url` with `headers` using your HTTP client, then return
  // the status and response body.
  { status_code: 200, body: b"" }
}

let exporter = @otlp.OtlpHttpExporter::new(
  @otlp.OtlpHttpConfig::new(endpoint="http://localhost:4318"),
  transport,
)
let provider = @sdk.TracerProviderSdk::new(service_name="checkout")
  .with_span_processor(@sdk.BatchSpanProcessor::from_env(exporter))
```

The transport callback runs synchronously from `export_spans_http` (and from
the `SpanExporter::export_spans` method it implements). Keep it fast, or use
`exporter/otlp_async` when the HTTP client is asynchronous.

`exporter/otlp_async` provides the production transport. `export_spans` is
async, so call it from an async function or task:

```moonbit
let config = @otlp.OtlpHttpConfig::from_env() // reads OTEL_EXPORTER_OTLP_*
let result = @otlp_async.export_spans(config, finished_spans)
```

### Endpoints

- `OTEL_EXPORTER_OTLP_ENDPOINT` (default `http://localhost:4318`) is a **base
  URL**; `/v1/traces` is appended. If the value already ends in `/v1/traces`
  (or `/v1/traces/`), it is used as-is instead of being doubled.
- `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` is used **verbatim**: a URL with no path
  part is sent to the root path `/`, and it takes precedence over the generic
  endpoint. Do not append `/v1/traces` yourself.

### Environment variables

| Variable | Meaning |
| --- | --- |
| `OTEL_EXPORTER_OTLP_HEADERS` | `key=value,key2=value2`; values are percent-decoded |
| `OTEL_EXPORTER_OTLP_COMPRESSION` | `none` or `gzip`; unrecognized values are ignored and fall back to the generic variable or default |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` (default) or `http/json`; unrecognized values are ignored, while the recognized but unsupported `grpc` is rejected at export |
| `OTEL_EXPORTER_OTLP_TIMEOUT` | Milliseconds; the async exporter treats it as one overall export budget |
| `OTEL_SERVICE_NAME` | Default `service.name` resource attribute |

`gzip` is implemented by the async exporter. The synchronous `exporter/otlp`
exporter rejects it rather than sending an uncompressed body under a
`Content-Encoding: gzip` header. The async timeout covers every request attempt
and every wait between retries. The synchronous exporter runs whatever
`Transport` you inject, so the transport is expected to enforce any deadline.

The signal-specific variables take precedence over their generic counterparts:

| Trace-specific variable | Generic fallback |
| --- | --- |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | `OTEL_EXPORTER_OTLP_ENDPOINT` (base URL; `/v1/traces` is appended) |
| `OTEL_EXPORTER_OTLP_TRACES_HEADERS` | `OTEL_EXPORTER_OTLP_HEADERS` |
| `OTEL_EXPORTER_OTLP_TRACES_COMPRESSION` | `OTEL_EXPORTER_OTLP_COMPRESSION` |
| `OTEL_EXPORTER_OTLP_TRACES_PROTOCOL` | `OTEL_EXPORTER_OTLP_PROTOCOL` |
| `OTEL_EXPORTER_OTLP_TRACES_TIMEOUT` | `OTEL_EXPORTER_OTLP_TIMEOUT` |

An environment-first deployment can keep the application code free of
collector details:

```sh
export OTEL_SERVICE_NAME=checkout
export OTEL_EXPORTER_OTLP_ENDPOINT=http://collector:4318
export OTEL_EXPORTER_OTLP_HEADERS='Authorization=Bearer%20example'
export OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
export OTEL_TRACES_SAMPLER=parentbased_traceidratio
export OTEL_TRACES_SAMPLER_ARG=0.25
```

```moonbit
async fn main raise {
  @async.with_task_group(group => {
    let provider = @async_runtime.setup(group)
    provider.get_tracer("checkout").with_span("charge-card", fn(span) {
      span.set_string_attribute("payment.provider", "acme")
    })
  })
}
```

The variables are read when `setup` runs, so configure them before the process
starts (or before the task group is created in tests). Header values use
percent-encoding for characters such as spaces, commas and `=`.

### Configuration precedence

Values are resolved from highest to lowest priority:

| Priority | Source | Example | Notes |
| --- | --- | --- | --- |
| 1 | Explicit arguments | `setup(endpoint=..., headers=...)` | A blank endpoint is treated as unset |
| 2 | Trace-specific environment | `OTEL_EXPORTER_OTLP_TRACES_*` | Overrides the matching generic variable |
| 3 | Generic environment | `OTEL_EXPORTER_OTLP_*` | Supplies endpoint, headers, protocol, compression and timeout |
| 4 | Built-in defaults | `http://localhost:4318`, `http/protobuf`, `none`, 10s | Used only when no higher source supplies a valid value |

Explicit headers are merged into the environment headers rather than replacing
them: same-named entries are replaced case-insensitively, while unrelated
environment headers remain. A non-blank explicit endpoint also clears the
signal-specific `traces_endpoint`, so the request goes to the supplied base URL.

The same rules apply whether the configuration comes from the environment,
from `OtlpHttpConfig::new`, or from a struct assembled directly from its public
fields. For example:

```moonbit
let config = @otlp.OtlpHttpConfig::new(
  endpoint="https://collector.example.com:4318",
  headers=Map([("Authorization", "Bearer example")]),
  timeout_millis=5000,
  max_retries=2,
)
```

Pass the result to `OtlpHttpExporter::new` or `@otlp_async.export_spans`.

### Headers

The facade and async `setup` functions merge their explicit `headers` argument
into the headers read from the environment: same-named entries are replaced
case-insensitively, while unrelated environment headers are still sent.

Configured headers are validated before they are sent. A name must be a
non-empty HTTP token, and a value must not contain CR, LF, NUL, any control
character other than HTAB, or an unpaired UTF-16 surrogate. Malformed entries
are dropped both when the `OTEL_EXPORTER_OTLP_*_HEADERS` variables are parsed
and when request headers are built from a directly assembled `OtlpHttpConfig`.

Transport-managed headers (`Content-Length`, `Transfer-Encoding` and
`Accept-Encoding`) are not forwarded, so a configured value cannot contradict
the bytes actually sent or request a response compression the exporter cannot
decode. `Content-Type`, `Accept` and `Content-Encoding` are likewise set by the
exporter.

Requests announce `Content-Type` and `Accept` for the configured protocol and
carry a default `User-Agent` identifying the exporter and SDK version
(`OTel-OTLP-Exporter-MoonBit/<version>`). A `User-Agent` supplied through
`OTEL_EXPORTER_OTLP_HEADERS` or `OTEL_EXPORTER_OTLP_TRACES_HEADERS` is kept
instead.

### Retries, timeouts, and compression

Any 2xx response is treated as a successful export and is never retried; only
HTTP 200 carries the OTLP response body, which is decoded for
`partial_success`. A `partial_success` payload that rejects spans is surfaced
as an export failure (`ExportFailure("partial success: …")`) rather than as a
success. A `partial_success` that only carries a warning (zero rejected spans
plus a message) is a successful export, as required by the OTLP specification.

The retryable statuses are exactly the OTLP transient set: 408/429/502/503/504.
All other 4xx/5xx responses are permanent. Transport failures and retryable
statuses are retried up to `max_retries`.

The async exporter honors a `Retry-After` header (delta-seconds or an HTTP-date,
including the obsolete RFC 850 and asctime forms that RFC 9110 requires
recipients to accept, capped at 60s) ahead of an exponential backoff with
jitter (100ms, doubling up to a 5s cap). RFC 850's two-digit year is expanded
relative to the current UTC year using the RFC 9110 "more than 50 years in the
future" rule.

The synchronous exporter's `TransportResponse` does not expose response headers,
so its waits are supplied through the injected `RetryWait` function instead. A
non-positive `status_code` reports a transport failure that never received an
HTTP response and is retried. Other 4xx/5xx responses, including 500, are
terminal and returned as an export failure.

### Message size limits

Encoded OTLP request bodies are limited to 64 MiB and response bodies to 4 MiB
by default, matching the OTLP exporter specification. `OtlpHttpExporter::new`,
`OtlpHttpAsyncExporter::new`, `@otlp_async.export_spans` and
`@otlp_async.post_trace_request` accept `max_request_size` /
`max_response_size` named arguments to override those limits; a non-positive
value selects the default. The request limit applies to the encoded message
before gzip compression. The async transport enforces the response limit while
reading, after gzip decompression, so an oversized response is not buffered in
full. Both exporters apply the limit to error responses too: an oversized
4xx/5xx body fails as a size-limit error instead of being retried as a
transient HTTP status. Non-200 2xx responses succeed without a body, so they
are neither read nor checked against the response limit. `decode_export_response`
and `decode_export_response_json` accept the same optional `max_size` argument.

### Configuration and lifecycle

`OtlpHttpConfig::new` applies the same defaults to programmatic values as
`from_env`:

- a negative timeout (0 means "no timeout") falls back to 10s;
- blank protocol or compression values fall back to `http/protobuf` and `none`;
- a negative `max_retries` means no retries.

A config assembled directly from the public fields is normalized the same way
when it is used: a negative timeout falls back to 10s, blank
protocol/compression values select `http/protobuf` / `none`, blank or
whitespace-only endpoints are treated as unset, and surrounding whitespace is
stripped before the export URL is built.

`OtlpHttpConfig::with_endpoint_override` applies a blank-aware endpoint
override and returns a new config; a non-blank value also clears the
signal-specific `traces_endpoint` so the request goes to the supplied base URL.
`OtlpHttpConfig::with_headers` merges headers case-insensitively and likewise
returns a new config, leaving the original unchanged.

Exporters are single-use sinks. `OtlpHttpExporter` rejects every batch after
`shutdown()` — including an empty one — with
`ExportFailure("OTLP exporter is shut down")`; the async span exporter closes
its queue on shutdown. A provider shutdown follows this order:

1. Every batch processor is drained, so spans that were already accepted are
   exported before any exporter is closed.
2. Processors are shut down and close their exporters.
3. Once shutdown starts, no further `on_start` / `on_ending` / `on_end`
   callbacks are delivered, even when a processor triggers the shutdown from
   inside one of those callbacks.

A shutdown requested reentrantly while a processor is already draining is
deferred until that drain ends, so a callback cannot close an exporter while
another processor is still using it. The async exporter additionally drains
its queue when its task group exits.

The OTLP encoders validate live IDs at export time. A span whose trace ID is no
longer exactly 16 nonzero bytes, or whose span ID is no longer exactly 8
nonzero bytes, is skipped instead of being serialized with a malformed
`traceId` / `spanId`. A link with such an ID loses only its ID fields; its
attributes and tracestate are still exported.

## W3C propagation

```moonbit
let carrier = @propagation.TextMapCarrier::new()
@propagation.inject(span.context(), carrier)      // writes traceparent
let parent = @propagation.extract(carrier)        // SpanContext?
```

`extract_context_with(context, carrier)` extracts into an existing context, as
required by the OpenTelemetry propagator API: a valid carrier value overrides
the existing one, while a missing or invalid value leaves it untouched. The
composite propagator exposes the same `extract_with_context` method and folds
every member from the supplied context.

Every propagator exposes `fields()`, the header names it may read or write.
The trace context propagator reports `traceparent` and `tracestate`, the baggage
propagator reports `baggage`, and a composite returns the union in member order
with duplicates removed case-insensitively. Clear these fields before injecting
into a reused carrier; custom propagators that do not override `fields()` report
an empty list. The global propagator exposes the same method:

```moonbit
let headers = @propagation.global_propagator().fields()
```

Header names are matched case-insensitively. Repeated `tracestate` and
`baggage` fields are combined into one comma-separated value before parsing, as
required for HTTP fields. A duplicated `traceparent` (under any casing) is
ambiguous, so `extract` ignores the header and restarts the trace.

The first-class `Tracestate` type exposes the tracing API's tracestate
operations over the same validated grammar:

```moonbit
let state = @propagation.Tracestate::parse("vendor=value").unwrap()
let updated = state.add("other", "1").update("vendor", "2").remove("gone")
assert_eq(updated.to_header(), "vendor=2,other=1")
```

`get` and `entries` read members without rebuilding the header, while
`parse_or_empty` returns the empty state for a malformed header. Mutators
reject invalid keys or values and return the unchanged state; a modified
member moves to the front, adding to a full list drops the right-most member,
and `to_header` keeps the 512-character limit by dropping whole entries (long
entries first).

Parsing is strict about the specification (version `ff`, all-zero IDs, field
lengths, version-00 extra fields). The two-character version is always
lowercase hex (`HEXDIGLC`). Version `00` headers must also spell the IDs and
flags in lowercase hex; for future versions (`>= 01`) the ID and flag fields
accept either case. A root span created from the SDK's random trace-ID
generator sets the W3C Level 2 random-trace-id flag, and a child span preserves
the parent's flag; a custom generator opts in with
`IdGenerator::new(..., trace_id_is_random=true)`. For a future version, the two
flag characters must be followed by the end of the value or by a dash; any
extension after that dash is ignored (it may be empty).

Empty and whitespace-only `tracestate` headers are accepted as carrying no
state. Optional whitespace is allowed around whole list-members but not
between a key and `=`; a blank after `=` belongs to the value. `inject` never
writes an empty `tracestate`.
`inject_with_tracestate` validates and normalizes its explicit `tracestate`
override, dropping a malformed value instead of writing an invalid header.
`inject` removes a `tracestate` left in the carrier by an earlier injection when
the context carries no valid state, so a stale value is never paired with a new
`traceparent`.

Parsing and formatting keep a combined `tracestate` header at or below the
W3C-recommended 512 characters. When it would be longer, whole entries are
dropped, with entries longer than 128 characters removed first and then entries
from the right, never splitting an entry.

At the context level, `inject_context` and `TraceContextPropagator::inject` also
remove both trace headers from a reused carrier when the context has no valid
span, so an old trace parent cannot leak into an outgoing request that only
carries baggage. The same rule applies to baggage: `inject_baggage` (and the
baggage propagator) removes a stale `baggage` header from a reused carrier when
the context carries no visible member. When a context is injected, its members
are emitted in lexicographic key order so the header is deterministic;
properties stay attached to their member, and duplicate property keys keep
their original order. Baggage parsing and formatting enforce the W3C limits of
64 members and 8192 bytes; excess members are dropped whole.

## Configuration reference

### Defaults at a glance

| Setting | Default |
| --- | --- |
| `service.name` | `unknown_service` when no name is configured |
| OTLP base endpoint | `http://localhost:4318` |
| OTLP protocol / compression | `http/protobuf` / `none` |
| OTLP timeout / retries | 10s / 3; a zero timeout disables the timeout |
| OTLP request / response limit | 64 MiB / 4 MiB |
| Batch queue / batch / interval | 2048 spans / 512 spans / 5000 ms |
| Async exporter queue | 256 batches |
| Sampler | `parentbased_always_on` |
| Propagators | `tracecontext,baggage` |
| Attribute, event and link count limits | 128 each (`-1` = no limit); string values unlimited |

Besides the OTLP variables above, the SDK reads the standard OpenTelemetry
environment configuration:

| Variable | Effect |
| --- | --- |
| `OTEL_SDK_DISABLED=true` | Makes tracers no-op; nothing is recorded or exported |
| `OTEL_TRACES_EXPORTER` | Comma-separated `otlp`, `console`, `none`; defaults to `otlp`; recognized-but-unimplemented `zipkin`, `logging`, `otlp/stdout` select no exporter |
| `OTEL_TRACES_SAMPLER` | `always_on`, `always_off`, `traceidratio`, `parentbased_always_on` (default), `parentbased_always_off`, `parentbased_traceidratio` |
| `OTEL_TRACES_SAMPLER_ARG` | Ratio for the ratio-based samplers |
| `OTEL_BSP_MAX_QUEUE_SIZE` | `BatchSpanProcessor` queue size |
| `OTEL_BSP_MAX_EXPORT_BATCH_SIZE` | `BatchSpanProcessor` export batch size |
| `OTEL_BSP_SCHEDULE_DELAY` | `BatchSpanProcessor` flush interval in milliseconds; `0` disables timed flushes (the queue is still exported when full or on shutdown) |
| `OTEL_BSP_EXPORT_TIMEOUT` | Not read; `BatchSpanProcessor` export is synchronous, so an in-flight export cannot be interrupted. Bound OTLP HTTP requests with `OTEL_EXPORTER_OTLP_TIMEOUT` instead |
| `OTEL_SPAN_ATTRIBUTE_COUNT_LIMIT` | Span attribute limit |
| `OTEL_SPAN_EVENT_COUNT_LIMIT` | Span event limit |
| `OTEL_SPAN_LINK_COUNT_LIMIT` | Span link limit |
| `OTEL_EVENT_ATTRIBUTE_COUNT_LIMIT` | Event attribute limit |
| `OTEL_LINK_ATTRIBUTE_COUNT_LIMIT` | Link attribute limit |
| `OTEL_SPAN_ATTRIBUTE_VALUE_LENGTH_LIMIT` | String attribute value length limit |
| `OTEL_ATTRIBUTE_COUNT_LIMIT` | Fallback attribute limit for spans, events and links |
| `OTEL_ATTRIBUTE_VALUE_LENGTH_LIMIT` | Fallback string attribute value length limit |
| `OTEL_RESOURCE_ATTRIBUTES` | `key=value,key2=value2`; keys and values are percent-decoded |
| `OTEL_PROPAGATORS` | Global propagators; default `tracecontext,baggage`, `none` disables propagation |
| `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_SERVER_REQUEST` | Server request headers to capture |
| `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_SERVER_RESPONSE` | Server response headers to capture |
| `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_CLIENT_REQUEST` | Client request headers to capture |
| `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_CLIENT_RESPONSE` | Client response headers to capture |
| `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_SANITIZE_FIELDS` | Captured headers replaced with `[REDACTED]` |

The span collection limits fall back to the generic `OTEL_ATTRIBUTE_*`
variables. For every limit, `-1` means no limit; other negative or malformed
values are invalid and fall back like an unset variable. The facade `setup` and
the async `setup` use `OTEL_TRACES_EXPORTER`
unless an explicit `exporters` argument is given. `none` anywhere in the
exporter list disables every exporter. Unknown exporter names are ignored. An
explicit `exporters` list is authoritative: a list containing no recognized
name selects no exporter. For `OTEL_TRACES_EXPORTER`, a list containing no
recognized name is treated like an unset variable and selects the default
`otlp` exporter. Names the SDK recognizes but does not implement (`zipkin`,
`logging`, and the in-development `otlp/stdout`) are accepted as valid
requests; they install no exporter and do not fall back to `otlp`. When
`OTEL_SDK_DISABLED=true`, both setup helpers skip exporter and processor
creation because the provider never records a span.

Header-capture values are comma-separated lists of header names matched
case-insensitively; `*` captures every header. The same name matching applies to
the sanitize-fields list (`*` sanitizes every captured header), so
credential-bearing headers can be captured without leaking their values. Prefer
explicit names: a wildcard also captures headers such as `Authorization` and
`Cookie`, so only enable it when those values are safe to record or sanitized.

## Troubleshooting

Start with these checks; they cover most missing-span reports:

1. Is the span recording? `OTEL_SDK_DISABLED=true` turns tracers into no-ops,
   and an ended span is no longer recording.
2. Is the span sampled? `always_off` drops root spans, while `record_only`
   keeps them local without export.
3. Is a processor installed? A provider without processors can still record a
   readable local span, but nothing is exported.
4. Was the provider flushed? Batch processors export on a full batch, the
   scheduled interval, `tick()`, `force_flush()`, or `shutdown()`.

Then match the symptom below:

- **A recording span is not exported.** With the direct SDK, a provider needs a
  processor before spans are exported; without one the span is still readable
  after `end()` but stays local. `SimpleSpanProcessor` exports immediately and
  `BatchSpanProcessor` buffers until a batch, flush interval or `tick()` fires.
- **No spans are recorded at all.** Check `OTEL_SDK_DISABLED`: when it is
  `true`, tracers are no-ops. Also check `OTEL_TRACES_SAMPLER`; `always_off`
  drops every root span. A programmatic `record_only` sampler instead keeps
  spans local without export.
- **Headers or endpoints are ignored.** Signal-specific
  `OTEL_EXPORTER_OTLP_TRACES_*` variables take precedence over the generic
  `OTEL_EXPORTER_OTLP_*` variables. Blank values are treated as unset.
- **`setup` installed a console exporter instead of OTLP.** The facade
  `@moonotel.setup` needs a transport for OTLP. When OTLP is selected without
  one, it intentionally falls back to the console exporter unless `none` is
  selected. `@async_runtime.setup` uses the built-in async HTTP transport and
  does not need a transport argument or fall back to console.
- **A carrier has an old trace header.** Reuse is handled: `inject` removes a
  stale `traceparent`/`tracestate` when the context has no valid span, and
  baggage injection removes a stale `baggage` header when no members are
  visible.
- **OTLP export reports an unsupported compression.** The synchronous
  `exporter/otlp` exporter supports only `none`; use `exporter/otlp_async` for
  gzip or set the compression variable to `none`.
- **OTLP export times out while retrying.** The async timeout is one budget for
  every attempt and wait, not a per-attempt deadline. Raise
  `OTEL_EXPORTER_OTLP_TIMEOUT` (or the traces-specific variable), lower the
  retry count, or check the collector's `Retry-After` response.
- **A trace unexpectedly restarts.** Extraction ignores a duplicated
  `traceparent` and any header with invalid or all-zero IDs. Check that proxies
  do not append a second `traceparent` and that span IDs are not mutated after
  creation.
- **Captured headers are missing.** Header capture reads the direction-specific
  `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_*` variable when the
  instrumentation is configured. A header selected for sanitization is still
  recorded, with its value replaced by `[REDACTED]`.

## Testing and CI

```sh
moon update
moon fmt --check
moon check
moon test
moon check --target native
moon test --target native
bash scripts/check-hygiene.sh
```

The async runtime, OTLP transport, and HTTP instrumentation packages declare
`native+wasm` as their supported targets. The default `wasm` target compiles
and tests them, and `moon check --target native` / `moon test --target native`
cover the native backend; `wasm-gc` does not support these packages.

The push/PR workflow `.github/workflows/ci.yml` runs both the default and native
checks and the hygiene script, which includes `moon fmt --check`. A green CI
therefore means both backends were compiled and tested, formatting is clean,
and the repository hygiene checks passed.

## Development

The repository also contains `PLAN.md` with design notes and maintenance
context. The test suite lives next to each package; `sdk/readme_usage_test.mbt`
compiles the Getting started example, and `readme_documented_usage_test.mbt`
covers the resource-detector and annotating-sampler snippets. Add a regression
test when changing behavior, keep this README and `PLAN.md` in sync when
changing public APIs or defaults, and run both the default and native checks
before committing.

## License

MIT
