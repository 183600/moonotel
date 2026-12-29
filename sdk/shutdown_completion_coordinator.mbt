///|
let shutdown_completion_depth : Ref[Int32] = Ref(0)

///|
let deferred_processor_shutdowns : Ref[Array[&SpanProcessor]] = Ref([])

///|
fn begin_shutdown_completion_round() -> Unit {
  shutdown_completion_depth.val = shutdown_completion_depth.val + 1
}

///|
fn defer_processor_shutdown(processor : &SpanProcessor) -> Bool {
  if shutdown_completion_depth.val == 0 {
    return false
  }
  deferred_processor_shutdowns.val.push(processor)
  true
}

///|
fn end_shutdown_completion_round() -> Unit {
  if shutdown_completion_depth.val == 0 {
    return
  }
  shutdown_completion_depth.val = shutdown_completion_depth.val - 1
  if shutdown_completion_depth.val == 0 {
    let deferred = deferred_processor_shutdowns.val
    deferred_processor_shutdowns.val = []
    for processor in deferred {
      processor.shutdown()
    }
  }
}
