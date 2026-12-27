// White-box regression test: a batch that `flush`/`drain_until` pulls from the
// queue but does not own must be put back into the queue. Keeping it only in
// `deferred_batch` strands it when the background sender is already blocked in
// `queue.get()`, because nothing wakes that wait until another enqueue or
// shutdown.

///|
async test "drain_until puts a later batch back into the queue" {
  let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
    kind=@aqueue.DiscardOldest(4),
  )
  let exporter : OtlpHttpAsyncSpanExporter = {
    exporter: @otlp_async.OtlpHttpAsyncExporter::new(
      @otlp.OtlpHttpConfig::new(endpoint="http://127.0.0.1:1"),
    ),
    queue,
    shutdown_called: false,
    dropped: 0,
    failures: 0,
    active_sends: 0,
    accepted_batches: 3,
    completed_batches: 0,
    completed_prefix: 0,
    outstanding_batches: Map([(1UL, ()), (2UL, ())]),
    deferred_batch: None,
    send_finished: @cond_var.Cond(),
  }
  let _ = queue.try_put((2UL, [split_probe_span("later")])) catch { _ => false }
  exporter.drain_until(1UL)
  match exporter.deferred_batch {
    Some(_) => fail("a requeued batch must not stay in deferred_batch")
    None => ()
  }
  match queue.try_get() {
    Some((sequence, batch)) => {
      assert_eq(sequence, 2UL)
      assert_eq(batch.length(), 1)
      assert_eq(batch[0].name, "later")
    }
    None => fail("the later batch must be put back into the queue")
  }
}

// A later batch pulled by `drain_until` cannot be requeued once the queue is
// closed. It must be parked in `deferred_batch` so the shutdown drain still
// exports it; the flush that does not own it must not consume it.

///|
async test "drain_until defers a later batch when the queue is closed" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let received : Ref[Int32] = Ref(0)
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        received.val = received.val + 1
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(endpoint="http://127.0.0.1:\{port}")
    let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
      kind=@aqueue.DiscardOldest(4),
    )
    let exporter : OtlpHttpAsyncSpanExporter = {
      exporter: @otlp_async.OtlpHttpAsyncExporter::new(config),
      queue,
      shutdown_called: false,
      dropped: 0,
      failures: 0,
      active_sends: 0,
      accepted_batches: 2,
      completed_batches: 0,
      completed_prefix: 0,
      outstanding_batches: Map([(0UL, ()), (1UL, ())]),
      deferred_batch: None,
      send_finished: @cond_var.Cond(),
    }
    let _ = queue.try_put((1UL, [split_probe_span("later")])) catch {
      _ => false
    }
    queue.close()
    exporter.drain_until(1UL)
    match exporter.deferred_batch {
      Some((sequence, batch)) => {
        assert_eq(sequence, 1UL)
        assert_eq(batch.length(), 1)
      }
      None => fail("a closed queue must defer the later batch")
    }
    assert_eq(exporter.completed_batches, 0)
    // The shutdown drain takes the deferred batch first, even though the
    // flush watermark is still waiting for sequence 0.
    exporter.drain()
    assert_true(received.val >= 1)
    assert_eq(exporter.completed_batches, 1)
    assert_eq(exporter.completed_prefix, 0UL)
    match exporter.deferred_batch {
      Some(_) => fail("the deferred batch must be consumed once")
      None => ()
    }
    exporter.finish_batch(0UL)
    assert_eq(exporter.completed_prefix, 2UL)
  }
}

///|
async test "background sender exports a deferred batch after close" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let received : Ref[Int32] = Ref(0)
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        received.val = received.val + 1
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(endpoint="http://127.0.0.1:\{port}")
    let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
      kind=@aqueue.DiscardOldest(4),
    )
    let exporter : OtlpHttpAsyncSpanExporter = {
      exporter: @otlp_async.OtlpHttpAsyncExporter::new(config),
      queue,
      shutdown_called: false,
      dropped: 0,
      failures: 0,
      active_sends: 0,
      accepted_batches: 1,
      completed_batches: 0,
      completed_prefix: 0,
      outstanding_batches: Map([(0UL, ())]),
      deferred_batch: Some((0UL, [split_probe_span("deferred")])),
      send_finished: @cond_var.Cond(),
    }
    queue.close()
    exporter.run()
    assert_true(received.val >= 1)
    assert_eq(exporter.completed_batches, 1)
    assert_eq(exporter.completed_prefix, 1UL)
    match exporter.deferred_batch {
      Some(_) => fail("the deferred batch must be consumed once")
      None => ()
    }
  }
}

///|
async test "requeue_batch delivers directly to a blocked reader" {
  @async.with_task_group() <| group => {
    let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
      kind=@aqueue.DiscardOldest(4),
    )
    let exporter : OtlpHttpAsyncSpanExporter = {
      exporter: @otlp_async.OtlpHttpAsyncExporter::new(
        @otlp.OtlpHttpConfig::new(endpoint="http://127.0.0.1:1"),
      ),
      queue,
      shutdown_called: false,
      dropped: 0,
      failures: 0,
      active_sends: 0,
      accepted_batches: 1,
      completed_batches: 0,
      completed_prefix: 0,
      outstanding_batches: Map([(0UL, ())]),
      deferred_batch: None,
      send_finished: @cond_var.Cond(),
    }
    let received : Ref[(UInt64, Array[@sdk.SpanData])?] = Ref(None)
    group.spawn_bg(no_wait=true) <| () => {
      let item = queue.get() catch { _ => (0UL, []) }
      received.val = Some(item)
    }
    @async.sleep(10)
    exporter.requeue_batch(0UL, [split_probe_span("direct")])
    @async.sleep(10)
    match received.val {
      Some((sequence, batch)) => {
        assert_eq(sequence, 0UL)
        assert_eq(batch.length(), 1)
        assert_eq(batch[0].name, "direct")
      }
      None => fail("blocked reader must receive the requeued batch")
    }
    let remaining : (UInt64, Array[@sdk.SpanData])? = queue.try_get() catch {
      _ => None
    }
    match remaining {
      Some(_) => fail("requeued batch must not also remain queued")
      None => ()
    }
    match exporter.deferred_batch {
      Some(_) => fail("requeued batch must not be deferred")
      None => ()
    }
  }
}
