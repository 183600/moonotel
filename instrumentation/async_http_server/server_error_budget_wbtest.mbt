// A handler can respond and then fail. The required error.type attribute must
// still have a slot reserved ahead of optional captured headers.

///|
#derive(@debug.Debug)
suberror PostRespondBoom {
  PostRespondBoom(String)
}

///|
struct ErrorBudgetExporter {
  spans : Ref[Array[@sdk.SpanData]]
}

///|
pub impl @sdk.SpanExporter for ErrorBudgetExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.spans.val.push(data)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ErrorBudgetExporter with fn shutdown(self) {
  let _ = self
}

///|
fn error_budget_tracer(
  attribute_count_limit : Int32,
) -> (@sdk.Tracer, ErrorBudgetExporter) {
  let exporter : ErrorBudgetExporter = { spans: Ref([]), }
  let processor : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(exporter)
  let provider = @sdk.TracerProviderSdk::new(service_name="error-budget-test").with_span_processor(
    processor,
  )
  let provider = provider.with_span_limits(
    @sdk.SpanLimits::new(attribute_count_limit~),
  )
  (provider.get_tracer("error-budget-test"), exporter)
}

///|
async test "server error.type survives optional header capture after respond" {
  let (tracer, exporter) = error_budget_tracer(16)
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      run_server_on_with_captures(
        server,
        call => {
          call.respond(200, body="ok", headers={ "X-Reply": "captured" })
          raise PostRespondBoom("boom")
        },
        Some(tracer),
        true,
        None,
        Some(@http_header_capture.HeaderCapture::parse("X-Custom")),
        Some(@http_header_capture.HeaderCapture::parse("X-Reply")),
      )
    }
    let _ = try {
      let _ = @http.get("http://127.0.0.1:\{port}/post-respond", headers={
        "X-Custom": "request-value",
      })
      ()
    } catch {
      _ => ()
    }
    @async.sleep(50)
  }
  assert_eq(exporter.spans.val.length(), 1)
  let data = exporter.spans.val[0]
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
    Some(@sdk.IntValue(200)),
  )
  assert_true(data.attributes.contains(@sdk.ERROR_TYPE))
  assert_eq(data.attributes.get("http.request.header.x-custom"), None)
  assert_eq(data.attributes.get("http.response.header.x-reply"), None)
}
