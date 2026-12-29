// Scoped "current context" storage.
//
// The storage keeps the context of the current execution flow.
// `with_context` scopes a context to a function call; `attach`/`detach` allow
// manual scoping. The default storage is a single process-global slot, which
// is correct for synchronous, single-flow programs. Inside concurrent tasks,
// hoist contexts into function parameters (the instrumentation does this)
// instead of relying on the ambient context. Runtime integrations that can
// scope the current context to a logical flow (for example an event loop with
// scheduler hooks) can swap in their own backend via `set_context_storage`.

// Pluggable storage backend for the current context.

///|
pub(all) struct ContextStorage {
  current : () -> Context
  set : (Context) -> Unit
}

///|
let global_slot : Ref[Context] = Ref(Context::root())

///|
fn global_current() -> Context {
  global_slot.val
}

///|
fn global_set(context : Context) -> Unit {
  global_slot.val = context
}

///|
let storage : Ref[ContextStorage] = Ref({
  current: global_current,
  set: global_set,
})

// Attach tokens that still need to be detached, paired with the previous
// context, the backend that served the matching `attach`, and the copy that
// was installed into that backend, plus whether that backend preserves the
// installed context's object identity and the active context scope that
// created the attachment. Each token is a distinct copy of the previous
// `Context` value marked as an attach token, and the installed copy is
// likewise distinct, so two attaches that started from equal values still
// have distinguishable tokens and installed contexts. Remembering the backend
// here lets `detach` restore through that backend even if
// `set_context_storage` swapped the process-wide backend in between (the same
// hazard `with_context` guards against).

///|
priv struct PendingAttachment {
  entry_id : UInt64
  token : Context
  previous : Context
  backend : ContextStorage
  installed : Context
  preserves_identity : Bool
  scope_id : UInt64
  ancestors : Array[UInt64]
}

///|
priv struct ActiveContextScope {
  backend : ContextStorage
  scope_id : UInt64
  context : Context
  preserves_identity : Bool
  ancestors : Array[UInt64]
}

///|
let pending_attachments : Array[PendingAttachment] = []

///|
let active_context_scopes : Array[ActiveContextScope] = []

///|
let scope_counter : Ref[UInt64] = Ref(0)

///|
fn next_scope_id() -> UInt64 {
  scope_counter.val = scope_counter.val + 1
  scope_counter.val
}

///|
let attachment_counter : Ref[UInt64] = Ref(0)

///|
fn next_attachment_id() -> UInt64 {
  attachment_counter.val = attachment_counter.val + 1
  attachment_counter.val
}

///|
fn scope_context_matches(
  current : Context,
  scope_context : Context,
  preserves_identity : Bool,
) -> Bool {
  if preserves_identity {
    physical_equal(current, scope_context)
  } else {
    contexts_equivalent(current, scope_context)
  }
}

///|
fn active_scope_id(backend : ContextStorage, previous : Context) -> UInt64 {
  let mut i = active_context_scopes.length() - 1
  while i >= 0 {
    let scope = active_context_scopes.unsafe_get(i)
    if physical_equal(scope.backend, backend) {
      if scope_context_matches(
          previous,
          scope.context,
          scope.preserves_identity,
        ) {
        return scope.scope_id
      }
      let mut j = pending_attachments.length() - 1
      while j >= 0 {
        let entry = pending_attachments.unsafe_get(j)
        if physical_equal(entry.backend, backend) &&
          entry.scope_id == scope.scope_id &&
          installed_matches(previous, entry.installed, entry.preserves_identity) {
          return scope.scope_id
        }
        j = j - 1
      }
    }
    i = i - 1
  }
  0
}

///|
fn deactivate_scope(scope_id : UInt64) -> Unit {
  let mut i = active_context_scopes.length() - 1
  while i >= 0 {
    if active_context_scopes.unsafe_get(i).scope_id == scope_id {
      let _ = active_context_scopes.remove(i)
      return
    }
    i = i - 1
  }
}

///|
fn pending_attachment_contains(
  entries : Array[PendingAttachment],
  token : Context,
) -> Bool {
  for entry in entries {
    if physical_equal(entry.token, token) {
      return true
    }
  }
  false
}

// Compares the observable content of two contexts. A reconstructing backend
// may return an equivalent copy instead of the exact installed Context, so
// value matching is used when object identity is not preserved.

///|
fn contains_string(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

// Baggage state that is not visible in `baggage_entries` but still affects
// how the context merges with an outer context via `with_baggage_from`.
// Nodes beyond a clear marker are hidden and are not copied by the merge.

///|
fn hidden_baggage_state(
  context : Context,
  visible : Array[BaggageEntry],
) -> (Bool, Array[String]) {
  let deleted : Array[String] = []
  let mut clear = false
  let mut cursor : Context? = Some(context)
  while true {
    match cursor {
      Some(node) =>
        if node.clear_baggage {
          clear = true
          break
        } else {
          match node.key {
            Some(key) =>
              if node.value is None &&
                !contains_baggage_key(visible, key) &&
                !contains_string(deleted, key) {
                deleted.push(key)
              }
            None => ()
          }
          cursor = node.parent
        }
      None => break
    }
  }
  (clear, deleted)
}

///|
fn contexts_equivalent(left : Context, right : Context) -> Bool {
  let left_entries = left.baggage_entries()
  let right_entries = right.baggage_entries()
  if left_entries.length() != right_entries.length() {
    return false
  }
  for i = 0; i < left_entries.length(); i = i + 1 {
    let a = left_entries[i]
    let b = right_entries[i]
    if a.key != b.key ||
      a.value != b.value ||
      a.properties.length() != b.properties.length() {
      return false
    }
    for j = 0; j < a.properties.length(); j = j + 1 {
      if a.properties[j] != b.properties[j] {
        return false
      }
    }
  }
  let (left_clear, left_deleted) = hidden_baggage_state(left, left_entries)
  let (right_clear, right_deleted) = hidden_baggage_state(right, right_entries)
  if left_clear != right_clear ||
    left_deleted.length() != right_deleted.length() {
    return false
  }
  for key in left_deleted {
    if !contains_string(right_deleted, key) {
      return false
    }
  }
  match (left.span_context(), right.span_context()) {
    (None, None) => true
    (Some(a), Some(b)) =>
      a.is_valid() == b.is_valid() &&
      a.is_remote() == b.is_remote() &&
      a.trace_flags() == b.trace_flags() &&
      a.tracestate() == b.tracestate() &&
      a.trace_id() == b.trace_id() &&
      a.span_id() == b.span_id()
    _ => false
  }
}

///|
fn installed_matches(
  current : Context,
  installed : Context,
  preserves_identity : Bool,
) -> Bool {
  if preserves_identity {
    physical_equal(current, installed)
  } else {
    contexts_equivalent(current, installed)
  }
}

// Attachment ancestors in the same logical flow, identified by attachment id.
// When a backend reconstructs values, equal content in another flow can look
// like the previous context; ancestry still distinguishes an attachment made
// from this context from an unrelated attachment that switched to equal data.

///|
fn append_unique_ids(target : Array[UInt64], ids : Array[UInt64]) -> Unit {
  for id in ids {
    if !target.contains(id) {
      target.push(id)
    }
  }
}

///|
fn attachment_ancestors(
  backend : ContextStorage,
  previous : Context,
) -> Array[UInt64] {
  let ancestors : Array[UInt64] = []
  let mut i = pending_attachments.length() - 1
  while i >= 0 {
    let entry = pending_attachments.unsafe_get(i)
    if physical_equal(entry.backend, backend) &&
      installed_matches(previous, entry.installed, entry.preserves_identity) {
      append_unique_ids(ancestors, entry.ancestors)
      if !ancestors.contains(entry.entry_id) {
        ancestors.push(entry.entry_id)
      }
    }
    i = i - 1
  }
  let mut j = active_context_scopes.length() - 1
  while j >= 0 {
    let scope = active_context_scopes.unsafe_get(j)
    if physical_equal(scope.backend, backend) &&
      scope_context_matches(previous, scope.context, scope.preserves_identity) {
      append_unique_ids(ancestors, scope.ancestors)
    }
    j = j - 1
  }
  ancestors
}

// Replace the storage backend and return the previous one (pass it back to
// restore the default behavior). Intended for runtime integrations that can
// scope the current context to a logical flow.

///|
pub fn set_context_storage(new_storage : ContextStorage) -> ContextStorage {
  let previous = storage.val
  storage.val = new_storage
  previous
}

// The context of the current execution flow, or an empty root context.

///|
pub fn current_context() -> Context {
  (storage.val.current)()
}

// Install `context` as the current context and return the context that was
// current before; pass the result to `detach` to restore it.

///|
pub fn attach(context : Context) -> Context {
  let backend = storage.val
  let previous = (backend.current)()
  let scope_id = active_scope_id(backend, previous)
  let ancestors = attachment_ancestors(backend, previous)
  let entry_id = next_attachment_id()
  // Install a distinct identity while preserving the exact Context value.
  // `detach` compares the backend's current context with this copy to tell a
  // newer attachment in another task-aware flow from a newer attachment in
  // the same flow.
  let installed = snapshot_context(context)
  (backend.set)(installed)
  let preserves_identity = physical_equal((backend.current)(), installed)
  // The token is a distinct copy of the previous context marked as an attach
  // token. Several logical flows can attach from the same context value (for
  // example two backends that both currently hold `Context::root()`), so
  // matching on the value alone would route `detach` through the wrong
  // backend. `physical_equal` identifies the exact attachment returned by this
  // call, and the marker lets `detach` ignore a stale token after a newer
  // attach.
  let token = { ..previous, is_attach_token: true, }
  pending_attachments.push({
    entry_id,
    token,
    previous,
    backend,
    installed,
    preserves_identity,
    scope_id,
    ancestors,
  })
  token
}

// Make a distinct Context value with the same fields, keeping the object
// identity separate from the caller's context.

///|
fn snapshot_context(context : Context) -> Context {
  {
    span_ctx: context.span_ctx,
    key: context.key,
    value: context.value,
    properties: context.properties,
    baggage_map: context.baggage_map,
    baggage_list: context.baggage_list,
    clear_baggage: context.clear_baggage,
    is_attach_token: context.is_attach_token,
    parent: context.parent,
  }
}

// Restore the context that was current before the matching `attach`. The
// restore is routed through the backend that served `attach`, so a scoped
// context cannot remain installed in that backend when the process-wide
// backend was swapped in between. A token with no outstanding attachment (for
// example because `detach` was already called, or a newer attach happened in
// between) is a no-op so a stale token cannot clobber newer context. A context
// that was not returned by `attach` still restores through the current
// backend.

///|
pub fn detach(previous : Context) -> Unit {
  let mut found = pending_attachments.length() - 1
  while found >= 0 {
    if physical_equal(pending_attachments.unsafe_get(found).token, previous) {
      break
    }
    found = found - 1
  }
  if found >= 0 {
    let entry = pending_attachments.unsafe_get(found)
    let backend = entry.backend
    let installed = entry.installed
    let preserves_identity = entry.preserves_identity
    let scope_id = entry.scope_id
    let current = (backend.current)()
    // A different `with_context` scope is currently active on this backend.
    // When the current context is that scope's context, detaching an older
    // token must not restore over it even if the scope content equals the
    // installed value. An unrelated scope in another flow leaves this flow's
    // installed context current and does not block detach.
    let mut scope_owns_current = false
    let mut scope_index = 0
    while scope_index < active_context_scopes.length() {
      let scope = active_context_scopes.unsafe_get(scope_index)
      if physical_equal(scope.backend, backend) &&
        scope.scope_id > scope_id &&
        scope.ancestors.contains(entry.entry_id) {
        let matches = scope_context_matches(
          current,
          scope.context,
          scope.preserves_identity,
        )
        if matches {
          scope_owns_current = true
          break
        }
      }
      scope_index = scope_index + 1
    }
    if scope_owns_current {
      return
    }
    // The token's attachment is no longer the current context of this flow
    // (for example a `with_context` scope overwrote it or a newer attachment
    // replaced it). Restoring its previous context here would clobber that
    // newer context and consume the token; keep the entry so an in-order
    // detach can still restore it later. Identity-preserving backends can
    // compare the installed object. Reconstructing backends also use
    // observable context content, which lets an attachment survive after a
    // concurrent flow's scope ends while still rejecting stale detaches.
    let active_matches = installed_matches(
      current, installed, preserves_identity,
    )
    // A backend that does not preserve or reconstruct the installed object may
    // still report the previous context (see the backend-routing tests). That
    // state is safe to restore, but a different replacement context is stale.
    let previous_context = entry.previous
    if preserves_identity {
      if !active_matches {
        return
      }
    } else if !active_matches &&
      !installed_matches(current, previous_context, preserves_identity) {
      return
    }
    // A newer attachment on the same backend in this execution flow is still
    // active. Detaching this older token out of order must not restore its
    // previous context over the newer one; keep the entry so a later in-order
    // detach can still restore it. A task-aware backend can have newer
    // attachments in other flows while this flow still holds `installed`.
    let mut newer = found + 1
    while newer < pending_attachments.length() {
      let pending = pending_attachments.unsafe_get(newer)
      if physical_equal(pending.backend, backend) &&
        pending.ancestors.contains(entry.entry_id) &&
        (
          !active_matches ||
          installed_matches(
            current,
            pending.installed,
            pending.preserves_identity,
          )
        ) {
        return
      }
      newer = newer + 1
    }
    let removed = pending_attachments.remove(found)
    (removed.backend.set)(removed.previous)
  } else if !previous.is_attach_token {
    (storage.val.set)(previous)
  }
}

// Discard pending attachments created by this scope. Attachments are tagged
// with the scope that created them, so concurrent flows using equal contexts
// on a reconstructing backend keep their tokens.

///|
fn discard_scope_attachments(
  backend : ContextStorage,
  scope_id : UInt64,
  active : Context,
  existing : Array[PendingAttachment],
) -> Unit {
  // Only discard attachments that are actually on the active chain of this
  // scope's flow. Another flow may share an equal previous context and have
  // been tagged with this scope id on a reconstructing backend; its pending
  // token must survive until that flow detaches it.
  let mut current = active
  while true {
    let mut found = -1
    let mut i = pending_attachments.length() - 1
    while i >= 0 {
      let entry = pending_attachments.unsafe_get(i)
      if physical_equal(entry.backend, backend) &&
        entry.scope_id == scope_id &&
        installed_matches(current, entry.installed, entry.preserves_identity) &&
        !pending_attachment_contains(existing, entry.token) {
        found = i
        break
      }
      i = i - 1
    }
    if found < 0 {
      break
    }
    let removed = pending_attachments.remove(found)
    current = removed.previous
  }
}

// Restore a scoped context and discard attachments leaked inside the scope.

///|
fn restore_context_scope(
  backend : ContextStorage,
  scope_id : UInt64,
  previous : Context,
  existing : Array[PendingAttachment],
) -> Unit {
  let active = (backend.current)()
  (backend.set)(previous)
  discard_scope_attachments(backend, scope_id, active, existing)
}

///|
fn begin_context_scope(
  context : Context,
) -> (ContextStorage, UInt64, Context, Array[PendingAttachment]) {
  let backend = storage.val
  let scope_id = next_scope_id()
  let previous = (backend.current)()
  let ancestors = attachment_ancestors(backend, previous)
  let existing = pending_attachments.copy()
  (backend.set)(context)
  let preserves_identity = physical_equal((backend.current)(), context)
  active_context_scopes.push({
    backend,
    scope_id,
    context,
    preserves_identity,
    ancestors,
  })
  (backend, scope_id, previous, existing)
}

///|
fn end_context_scope(
  backend : ContextStorage,
  scope_id : UInt64,
  previous : Context,
  existing : Array[PendingAttachment],
) -> Unit {
  restore_context_scope(backend, scope_id, previous, existing)
  deactivate_scope(scope_id)
}

// Run `f` with `context` as the current context and restore the previous
// context afterwards, even if `f` raises.

///|
pub fn[X] with_context(context : Context, f : () -> X raise?) -> X raise? {
  // Capture the backend that receives the scoped context. If `f` installs a
  // different backend, restoring through the *current* backend would leave the
  // captured backend holding the scoped context forever.
  let (backend, scope_id, previous, existing) = begin_context_scope(context)
  defer end_context_scope(backend, scope_id, previous, existing)
  f()
}

// Async counterpart of `with_context`.

///|
pub async fn[X] with_context_async(context : Context, f : async () -> X) -> X {
  let (backend, scope_id, previous, existing) = begin_context_scope(context)
  defer end_context_scope(backend, scope_id, previous, existing)
  f()
}

// The current span context, if the current context carries one.

///|
pub fn current_span_context() -> @api.SpanContext? {
  current_context().span_context()
}

// Run `f` with `sc` attached as the current span context. The rest of the
// current context (for example baggage values) stays visible inside `f`.

///|
pub fn[X] with_span_context(
  sc : @api.SpanContext,
  f : () -> X raise?,
) -> X raise? {
  with_context(current_context().with_span(sc), f)
}
