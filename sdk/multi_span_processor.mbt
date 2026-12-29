///|
pub struct MultiSpanProcessor {
  processors : Array[&SpanProcessor]
  // Per-child shutdown state, shared with copies that contain the same child.
  // A processor added to a copy starts out unshut-down even when the copy
  // itself already is, so `shutdown` can release it exactly once.
  shutdowns : Array[Ref[Bool]]
  // Per-child drain state, shared with copies that contain the same child.
  // The provider drains a multi-processor before shutting it down, and
  // `shutdown` also drains; remembering that a child was already drained keeps
  // each child's `drain_before_shutdown` called at most once. A drain that
  // triggers a reentrant shutdown therefore cannot call `drain_before_shutdown`
  // on a child that `shutdown` has already closed.
  drained : Array[Ref[Bool]]
  // Shared with copies, so shutting down any copy also stops the others.
  shutdown_called : Ref[Bool]
  // Incremented on every shutdown request. An in-flight force_flush snapshots
  // this value and stops before touching later children when a reentrant
  // shutdown request arrives, even if that shutdown is deferred until an
  // exporter callback returns.
  shutdown_epoch : Ref[UInt64]
  // Guards the drain/shutdown sequence against reentry from a child processor
  // or an exporter it calls.
  draining : Ref[Bool]
  // Set while deferred provider shutdown completions are running. Providers
  // observe this through `is_draining` and drain all their processors before
  // any provider closes a shared exporter.
  completing_shutdowns : Ref[Bool]
  finishing_shutdown_completions : Ref[Bool]
  // Whether the active drain was requested by a provider shutdown. Shared with
  // copies because copies share the drain guard. A provider-owned drain leaves
  // deferred shutdowns to the provider's later shutdown pass; a direct drain
  // completes them when the drain ends.
  provider_owned_drain : Ref[Bool]
  // Guards `force_flush` against reentry from a child processor. A nested
  // request on the same child set is a no-op; a copy only flushes children the
  // outer passes do not own.
  flushing : Ref[Bool]
  // Union of children owned by every active `force_flush` pass. Shared with
  // copies; a nested flush skips all of them and still reaches children added
  // to the nested copy.
  flushing_owner : Ref[Array[&SpanProcessor]?]
  // Shutdown requests made by a copy while another copy is already draining.
  // They run after the outer shutdown has finished.
  shutdown_waiters : Ref[Array[() -> Unit]]
  // Set by provider shutdowns that arrived while this processor was already
  // draining directly; run once the outer drain has finished. Shared with
  // copies, because the copy that owns the drain must run every completion
  // registered through another copy.
  shutdown_completions : Ref[Array[() -> Unit]]
}

///|
pub fn MultiSpanProcessor::new(
  processors? : Array[&SpanProcessor],
) -> MultiSpanProcessor {
  let processors = match processors {
    Some(values) => values.copy()
    None => []
  }
  let shutdowns : Array[Ref[Bool]] = Array(capacity=processors.length())
  let drained : Array[Ref[Bool]] = Array(capacity=processors.length())
  let seen : Array[&SpanProcessor] = Array(capacity=processors.length())
  for processor in processors {
    match processor_index(seen, processor) {
      Some(index) => {
        shutdowns.push(shutdowns[index])
        drained.push(drained[index])
      }
      None => {
        shutdowns.push(Ref(false))
        drained.push(Ref(false))
      }
    }
    seen.push(processor)
  }
  {
    processors,
    shutdowns,
    drained,
    shutdown_called: Ref(false),
    shutdown_epoch: Ref(0),
    draining: Ref(false),
    completing_shutdowns: Ref(false),
    finishing_shutdown_completions: Ref(false),
    provider_owned_drain: Ref(false),
    flushing: Ref(false),
    flushing_owner: Ref(None),
    shutdown_waiters: Ref([]),
    shutdown_completions: Ref([]),
  }
}

///|
pub fn MultiSpanProcessor::with_processor(
  self : MultiSpanProcessor,
  processor : &SpanProcessor,
) -> MultiSpanProcessor {
  let processors = self.processors.copy()
  let shutdowns = self.shutdowns.copy()
  let drained = self.drained.copy()
  match processor_index(processors, processor) {
    Some(index) => {
      shutdowns.push(shutdowns[index])
      drained.push(drained[index])
    }
    None => {
      shutdowns.push(Ref(false))
      drained.push(Ref(false))
    }
  }
  processors.push(processor)
  { ..self, processors, shutdowns, drained, }
}

///|
pub fn MultiSpanProcessor::processor_count(self : MultiSpanProcessor) -> Int32 {
  self.processors.length()
}

///|
fn MultiSpanProcessor::shutdown_started(self : MultiSpanProcessor) -> Bool {
  self.shutdown_called.val || self.shutdown_waiters.val.length() > 0
}

///|
pub fn MultiSpanProcessor::is_shutdown(self : MultiSpanProcessor) -> Bool {
  self.shutdown_started()
}

// Deliver a lifecycle notification to each distinct child exactly once. A
// child may shut this processor down while handling the notification; the
// remaining children are shut down by `shutdown` and must not receive span
// events afterwards.

///|
fn MultiSpanProcessor::for_each_child(
  self : MultiSpanProcessor,
  f : (&SpanProcessor) -> Unit,
) -> Unit {
  if self.shutdown_started() {
    return
  }
  let seen : Array[&SpanProcessor] = []
  for processor in self.processors {
    if self.shutdown_started() {
      break
    }
    if !processor_in_array(seen, processor) {
      seen.push(processor)
      f(processor)
    }
  }
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn on_start(self, span) {
  self.for_each_child(fn(processor) { processor.on_start(span) })
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn on_ending(self, span) {
  self.for_each_child(fn(processor) { processor.on_ending(span) })
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn on_end(self, data) {
  // `SpanData` is immutable by contract. Give each child its own snapshot so
  // a processor that mutates its copy cannot change what a later child (or the
  // ended span's accessors) observes.
  self.for_each_child(fn(processor) { processor.on_end(data.copy()) })
}

///|
fn MultiSpanProcessor::force_flush_children(
  self : MultiSpanProcessor,
  skip : Array[&SpanProcessor]?,
  epoch : UInt64,
) -> Unit {
  let flushed : Array[&SpanProcessor] = []
  for i, processor in self.processors {
    // A child's flush may shut this processor down reentrantly; the outer
    // `shutdown` has already drained and closed the remaining children, or is
    // waiting to do so after an exporter callback returns.
    if self.draining.val || self.shutdown_epoch.val != epoch {
      break
    }
    // A child added to a copy starts out unshut-down even when the shared
    // shutdown marker was set by another copy, so it can still be flushed.
    if !self.shutdowns[i].val &&
      !processor_in_array(flushed, processor) &&
      !(match skip {
        Some(owner) => processor_in_array(owner, processor)
        None => false
      }) {
      flushed.push(processor)
      processor.force_flush()
    }
  }
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn force_flush(self) {
  // A shutdown in progress owns the children, including one whose own drain
  // is still pending while a deferred shutdown waits for it.
  if self.draining.val ||
    self.completing_shutdowns.val ||
    self.finishing_shutdown_completions.val ||
    self.is_draining() {
    return
  }
  // An exporter callback is still on the stack. Flushing a sibling child that
  // shares its exporter would reenter the exporter from `export_spans`.
  if self.is_exporting() {
    return
  }
  // A flush on the same child set is a no-op. A flush on a copy only owns
  // children the outer passes do not own, so run those instead of dropping the
  // request.
  if self.flushing.val {
    match self.flushing_owner.val {
      Some(owner) => {
        // Keep children reached by this nested pass in the shared owner set
        // for the rest of the outer pass, so a later nested copy flush does
        // not flush a shared child a second time.
        self.flushing_owner.val = Some(
          merge_processors_unique(owner, self.processors),
        )
        self.force_flush_children(Some(owner), self.shutdown_epoch.val)
      }
      None => ()
    }
    return
  }
  self.flushing.val = true
  let previous = self.flushing_owner.val
  self.flushing_owner.val = Some(self.processors.copy())
  defer {
    self.flushing_owner.val = previous
    self.flushing.val = false
  }
  let epoch = self.shutdown_epoch.val
  self.force_flush_children(None, epoch)
}

///|
fn MultiSpanProcessor::run_shutdown_completions(
  self : MultiSpanProcessor,
) -> Unit {
  if self.shutdown_completions.val.length() == 0 {
    return
  }
  // Keep the processor marked as draining while the first round of deferred
  // provider shutdowns runs. Each provider drains its own processors and then
  // re-registers its shutdown instead of closing a shared exporter while
  // another provider still has processors to drain.
  let completions = self.shutdown_completions.val
  self.shutdown_completions.val = []
  let completing = self.completing_shutdowns.val
  self.completing_shutdowns.val = true
  for completion in completions {
    completion()
  }
  self.completing_shutdowns.val = completing
  // Copies that requested shutdown while the completion round was active own
  // children that must drain before this copy's deferred shutdowns can close
  // an exporter they share.
  let waiters = self.shutdown_waiters.val
  self.shutdown_waiters.val = []
  for waiter in waiters {
    waiter()
  }
  let mut finishing_round = false
  if self.shutdown_completions.val.length() > 0 {
    let deferred = self.shutdown_completions.val
    self.shutdown_completions.val = []
    let finishing = self.finishing_shutdown_completions.val
    begin_shutdown_completion_round()
    finishing_round = true
    let mut i = 0
    while i < deferred.length() {
      self.finishing_shutdown_completions.val = finishing ||
        i + 1 < deferred.length()
      deferred[i]()
      i = i + 1
    }
    self.finishing_shutdown_completions.val = finishing
  }
  let late_waiters = self.shutdown_waiters.val
  self.shutdown_waiters.val = []
  for waiter in late_waiters {
    waiter()
  }
  if finishing_round {
    end_shutdown_completion_round()
  }
}

///|
fn MultiSpanProcessor::drain_before_shutdown_impl(
  self : MultiSpanProcessor,
  provider_owned : Bool,
) -> Unit {
  // A child's drain may call `shutdown` reentrantly. Let the outer drain finish
  // first: shutting a child down while its own drain is still on the stack (and
  // before the provider has drained the remaining processors) can close an
  // exporter that another processor still needs to drain. `shutdown` is still
  // responsible for closing every child once the drain has completed.
  if self.draining.val {
    if provider_owned && !self.shutdown_called.val {
      self.provider_owned_drain.val = true
    }
    return
  }
  if self.is_exporting() || self.is_draining() {
    return
  }
  let started_by_provider = provider_owned
  self.draining.val = true
  self.provider_owned_drain.val = provider_owned
  // A copy may share the shutdown marker while still owning a child added
  // after the source was shut down. Such a child has not been drained yet, so
  // base the decision on the per-child state instead of the shared marker.
  for i, processor in self.processors {
    if !self.shutdowns[i].val && !self.drained[i].val {
      self.drained[i].val = true
      if provider_owned {
        processor.drain_before_shutdown_from_provider()
      } else {
        processor.drain_before_shutdown()
      }
    }
  }
  // See `BatchSpanProcessor::drain_before_shutdown_impl`: provider shutdowns
  // that arrived during this direct drain left completion callbacks behind.
  // Run deferred shutdown requests and completions after clearing the drain
  // guard so that shutdown can finish. A provider-owned drain leaves them for
  // the provider's shutdown pass after its remaining processors are drained,
  // so no completion can close an exporter they still need.
  self.draining.val = false
  let provider_owned_now = self.provider_owned_drain.val
  self.provider_owned_drain.val = false
  if self.completing_shutdowns.val || started_by_provider {
    return
  }
  if !provider_owned_now {
    let waiters = self.shutdown_waiters.val
    self.shutdown_waiters.val = []
    for waiter in waiters {
      waiter()
    }
  }
  self.run_shutdown_completions()
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn drain_before_shutdown(
  self,
) {
  self.drain_before_shutdown_impl(false)
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn drain_before_shutdown_from_provider(
  self,
) {
  self.drain_before_shutdown_impl(true)
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn is_draining(self) {
  if self.draining.val || self.completing_shutdowns.val {
    return true
  }
  for processor in self.processors {
    if processor.is_draining() {
      return true
    }
  }
  false
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn is_exporting(self) {
  for processor in self.processors {
    if processor.is_exporting() {
      return true
    }
  }
  false
}

///|
fn MultiSpanProcessor::arm_busy_child_completion(
  self : MultiSpanProcessor,
  on_complete : () -> Unit,
) -> Bool {
  for i, processor in self.processors {
    if processor.is_exporting() || processor.is_draining() {
      if processor.is_draining() {
        self.drained[i].val = true
      }
      processor.set_shutdown_completion(on_complete)
      return true
    }
  }
  false
}

///|
fn MultiSpanProcessor::arm_shutdown_completion(
  self : MultiSpanProcessor,
) -> Unit {
  let _ = self.arm_busy_child_completion(() => self.finish_deferred_shutdown())
}

///|
fn MultiSpanProcessor::finish_deferred_shutdown(
  self : MultiSpanProcessor,
) -> Unit {
  if !self.arm_busy_child_completion(() => self.finish_deferred_shutdown()) {
    self.run_shutdown_completions()
  }
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn set_shutdown_completion(
  self,
  completion,
) {
  self.shutdown_completions.val.push(completion)
  self.arm_shutdown_completion()
}

///|
pub impl SpanProcessor for MultiSpanProcessor with fn shutdown(self) {
  self.shutdown_epoch.val = self.shutdown_epoch.val + 1
  // A child processor or exporter may call back into `shutdown`; let the outer
  // call finish the drain and shutdown sequence. A copy may own children the
  // outer call does not, so queue its shutdown until the outer one finishes.
  if self.draining.val ||
    self.completing_shutdowns.val ||
    self.finishing_shutdown_completions.val {
    self.shutdown_waiters.val.push(() => self.shutdown())
    return
  }
  // If a child is still exporting or draining its own queue, wait for it to
  // finish before draining or closing any child. Draining a sibling or closing
  // a shared exporter here would race the outer child operation.
  if self.is_exporting() || self.is_draining() {
    self.shutdown_called.val = true
    let _ = self.arm_busy_child_completion(() => self.shutdown())
    return
  }
  self.draining.val = true
  defer {
    self.draining.val = false
  }
  self.shutdown_called.val = true
  // Drain all not-yet-drained children before shutting any of them down,
  // matching the provider's shutdown order when children share an exporter.
  // The provider may already have called `drain_before_shutdown`; a child is
  // drained at most once so its exporter cannot be used after it is closed.
  for i, processor in self.processors {
    if !self.shutdowns[i].val && !self.drained[i].val {
      self.drained[i].val = true
      processor.drain_before_shutdown()
    }
  }
  // Claim this copy's children before running deferred copy shutdowns. Copies
  // share these markers, so a copy only handles children it added itself. The
  // actual shutdown calls happen after deferred copies have drained, allowing
  // a copy's new child to export through an exporter shared with these
  // children.
  let to_shutdown : Array[&SpanProcessor] = Array(
    capacity=self.processors.length(),
  )
  let mut i = 0
  while i < self.processors.length() {
    if !self.shutdowns[i].val {
      self.shutdowns[i].val = true
      to_shutdown.push(self.processors[i])
    }
    i = i + 1
  }
  self.draining.val = false
  let waiters = self.shutdown_waiters.val
  self.shutdown_waiters.val = []
  // Deferred copies may own children that still need to export through an
  // exporter shared with this copy's children.
  for waiter in waiters {
    waiter()
  }
  self.run_shutdown_completions()
  for processor in to_shutdown {
    if processor.is_draining() {
      let child = processor
      child.set_shutdown_completion(() => child.shutdown())
    } else {
      processor.shutdown()
    }
  }
  self.run_shutdown_completions()
}

///|
pub extend MultiSpanProcessor with SpanProcessor::{
  on_end,
  on_ending,
  on_start,
  force_flush,
  drain_before_shutdown,
  drain_before_shutdown_from_provider,
  is_draining,
  is_exporting,
  set_shutdown_completion,
  shutdown,
}
