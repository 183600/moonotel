// TextMapCarrier is a simple in-memory carrier for text-based propagation
// formats such as W3C Trace Context. Header names are stored verbatim.
//
// A carrier can also view external storage through the callbacks installed by
// `from_getter`, `from_setter` and `from_getter_setter`. Instrumentations use
// this to propagate through an existing header map without copying it: single
// value reads fall back to the getter, `get_all` reports both locally stored
// and external values, writes are forwarded to the setter and (when an
// external `remove` callback is supplied) deletions are forwarded as well.
// Without an external setter, `set` stores values in the carrier itself;
// `length` and `to_map` always operate on the carrier's own entries only.

///|
pub struct TextMapCarrier {
  entries : Map[String, String]
  // Set when `from_entries` received more than one `traceparent` field. The
  // repeated values are combined for ordinary header access, but a duplicated
  // `traceparent` is ambiguous and must make extraction restart the trace even
  // when the first combined value happens to parse as a future-version header.
  mut duplicate_traceparent : Bool
  // External read view, consulted when a key is not stored locally.
  getter : ((String) -> String?)?
  // External write target. When present, `set` forwards to it.
  setter : ((String, String) -> Unit)?
  // External delete target. When present, `remove` forwards to it so that a
  // propagator can clear headers stored outside the carrier (for example an
  // HTTP request's header map).
  remover : ((String) -> Unit)?
}

// Create an empty carrier

///|
pub fn TextMapCarrier::new() -> TextMapCarrier {
  {
    entries: Map([]),
    duplicate_traceparent: false,
    getter: None,
    setter: None,
    remover: None,
  }
}

// Create a carrier backed by an existing map (values are shared, not copied)

///|
pub fn TextMapCarrier::from_map(
  entries : Map[String, String],
) -> TextMapCarrier {
  {
    entries,
    duplicate_traceparent: false,
    getter: None,
    setter: None,
    remover: None,
  }
}

// Create a carrier from an array of key/value pairs. A repeated key is
// combined into one comma-separated value, as required for HTTP headers by
// RFC 7230 section 3.2.2.

///|
pub fn TextMapCarrier::from_entries(
  entries : Array[(String, String)],
) -> TextMapCarrier {
  let map : Map[String, String] = Map([])
  let mut duplicate_traceparent = false
  for entry in entries {
    match find_entry_case_insensitive(map, entry.0) {
      Some((candidate, existing)) => {
        if ascii_case_insensitive_equal(candidate, traceparent_header_name()) {
          duplicate_traceparent = true
        }
        map.set(candidate, existing + ", " + entry.1)
      }
      None => map.set(entry.0, entry.1)
    }
  }
  {
    entries: map,
    duplicate_traceparent,
    getter: None,
    setter: None,
    remover: None,
  }
}

// Create a read-only carrier that looks up keys through `get` when they are
// not stored locally. The keys are passed to `get` unchanged, so an external
// store with its own case rules (for example HTTP headers) keeps them.

///|
pub fn TextMapCarrier::from_getter(get : (String) -> String?) -> TextMapCarrier {
  {
    entries: Map([]),
    duplicate_traceparent: false,
    getter: Some(get),
    setter: None,
    remover: None,
  }
}

// Create a write-through carrier: `set` forwards every write to `set`.
// Reads only see values stored locally.

///|
pub fn TextMapCarrier::from_setter(
  set : (String, String) -> Unit,
) -> TextMapCarrier {
  {
    entries: Map([]),
    duplicate_traceparent: false,
    getter: None,
    setter: Some(set),
    remover: None,
  }
}

// Create a carrier that both reads through `get` and writes through `set`.
// When `remove` is supplied it is called by `remove`, so propagators can also
// delete headers stored outside the carrier.

///|
pub fn TextMapCarrier::from_getter_setter(
  get : (String) -> String?,
  set : (String, String) -> Unit,
  remove? : (String) -> Unit,
) -> TextMapCarrier {
  {
    entries: Map([]),
    duplicate_traceparent: false,
    getter: Some(get),
    setter: Some(set),
    remover: remove,
  }
}

// Smallest power-of-two map capacity that holds `entries` entries without a
// rehash, accounting for the map's 13/16 grow threshold.

///|
fn map_capacity_for_entries(entries : Int32) -> Int32 {
  let capacity = entries.next_power_of_two()
  if entries > capacity * 13 / 16 {
    capacity * 2
  } else {
    capacity
  }
}

// ASCII-case-insensitive equality. Equivalent to `a.to_lower() == b.to_lower()`
// because `to_lower` only maps `A`-`Z`.

///|
fn ascii_case_insensitive_equal(a : String, b : String) -> Bool {
  let len = a.length()
  if len != b.length() {
    return false
  }
  let mut i = 0
  while i < len {
    let ca = a.unsafe_get(i).to_int()
    let cb = b.unsafe_get(i).to_int()
    if ca != cb {
      let na = if ca >= 65 && ca <= 90 { ca + 32 } else { ca }
      let nb = if cb >= 65 && cb <= 90 { cb + 32 } else { cb }
      if na != nb {
        return false
      }
    }
    i = i + 1
  }
  true
}

// Find the locally stored entry for `key`. An exact match is preferred,
// otherwise the first case-insensitive match wins. The stored spelling is
// returned so callers can replace the existing field instead of adding a
// differently-cased duplicate.

///|
fn find_entry_case_insensitive(
  entries : Map[String, String],
  key : String,
) -> (String, String)? {
  match entries.get(key) {
    Some(value) => Some((key, value))
    None => {
      for candidate, value in entries {
        if ascii_case_insensitive_equal(candidate, key) {
          return Some((candidate, value))
        }
      }
      None
    }
  }
}

// Look up a single header value. HTTP header names are case-insensitive: an
// exact match is preferred, otherwise the first case-insensitive match wins.

///|
pub fn TextMapCarrier::get(self : TextMapCarrier, key : String) -> String? {
  match find_entry_case_insensitive(self.entries, key) {
    Some((_, value)) => Some(value)
    None =>
      match self.getter {
        Some(get) => get(key)
        None => None
      }
  }
}

// Look up every header value for `key`, matching names case-insensitively. A
// repeated header is represented by one element per stored value, in insertion
// order. The external getter (when present) contributes one additional value
// after the locally stored ones, so a carrier that combines local writes with a
// read-through view still reports both fields. An empty array means the header
// is absent. This is the accessor propagators use to combine repeated fields,
// as required by RFC 7230, and to reject a duplicated `traceparent`.

///|
pub fn TextMapCarrier::get_all(
  self : TextMapCarrier,
  key : String,
) -> Array[String] {
  let values : Array[String] = []
  if self.entries.length() > 0 {
    for candidate, value in self.entries {
      if ascii_case_insensitive_equal(candidate, key) {
        values.push(value)
      }
    }
  }
  match self.getter {
    Some(get) =>
      match get(key) {
        Some(value) => values.push(value)
        None => ()
      }
    None => ()
  }
  values
}

// Whether this carrier was built from repeated `traceparent` fields whose
// values were combined for ordinary header access. Such a field is ambiguous:
// a future-version first value can otherwise swallow the comma and the second
// field as an opaque extension.

///|
fn TextMapCarrier::has_duplicate_traceparent(self : TextMapCarrier) -> Bool {
  if self.duplicate_traceparent {
    return true
  }
  let mut count = 0
  if self.entries.length() > 0 {
    for candidate, _ in self.entries {
      if ascii_case_insensitive_equal(candidate, traceparent_header_name()) {
        count += 1
        if count > 1 {
          return true
        }
      }
    }
  }
  false
}

// Look up a header and combine repeated values into one comma-separated field
// value, as required by RFC 7230 section 3.2.2. Returns `None` when the header
// is absent.

///|
pub fn TextMapCarrier::get_combined(
  self : TextMapCarrier,
  key : String,
) -> String? {
  let values = self.get_all(key)
  match values.length() {
    0 => None
    1 => Some(values[0])
    _ => {
      let sb = StringBuilder()
      for i, value in values {
        if i > 0 {
          sb.write_string(", ")
        }
        sb.write_string(value)
      }
      Some(sb.to_string())
    }
  }
}

// Set a single header value. Write-through carriers forward the value to their
// external store instead of keeping it locally.

///|
pub fn TextMapCarrier::set(
  self : TextMapCarrier,
  key : String,
  value : String,
) -> Unit {
  // A single write makes the field unambiguous again, even when the carrier
  // was built from repeated `traceparent` entries. Those entries may have been
  // combined under a differently cased spelling, so drop every existing
  // `traceparent` value first instead of adding a second field next to it.
  if ascii_case_insensitive_equal(key, traceparent_header_name()) {
    if self.has_duplicate_traceparent() {
      self.remove(key)
    }
    self.duplicate_traceparent = false
  }
  match self.setter {
    Some(set) => set(key, value)
    None => self.entries.set(key, value)
  }
}

// Remove a single header value. Like `get`, the local lookup is
// case-insensitive. A carrier created with an external `remove` callback also
// forwards the deletion to that store, so `inject` can clear stale headers.

///|
pub fn TextMapCarrier::remove(self : TextMapCarrier, key : String) -> Unit {
  if ascii_case_insensitive_equal(key, traceparent_header_name()) {
    self.duplicate_traceparent = false
  }
  // Collect the keys that match `key` case-insensitively, then remove them.
  let mut matches : Array[String]? = None
  if self.entries.length() > 0 {
    for candidate, _value in self.entries {
      if ascii_case_insensitive_equal(candidate, key) {
        match matches {
          Some(list) => list.push(candidate)
          None => matches = Some([candidate])
        }
      }
    }
  }
  match matches {
    Some(list) =>
      for candidate in list {
        self.entries.remove(candidate)
      }
    None => ()
  }
  match self.remover {
    Some(remove) => remove(key)
    None => ()
  }
}

// Number of headers stored in the carrier

///|
pub fn TextMapCarrier::length(self : TextMapCarrier) -> Int32 {
  self.entries.length()
}

// Export the headers as a plain map. The returned map is a shallow copy, so
// modifying it does not change the carrier; for a write-through carrier it
// only holds the entries stored locally (external headers read through the
// getter are not included).

///|
pub fn TextMapCarrier::to_map(self : TextMapCarrier) -> Map[String, String] {
  let out : Map[String, String] = Map(
    [],
    capacity=map_capacity_for_entries(self.entries.length()),
  )
  for key, value in self.entries {
    out.set(key, value)
  }
  out
}
