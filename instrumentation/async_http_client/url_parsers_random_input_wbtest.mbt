///|
struct UrlFuzzRng {
  state : Ref[Int64]
}

///|
fn UrlFuzzRng::new(seed : Int64) -> UrlFuzzRng {
  { state: Ref(seed), }
}

///|
fn UrlFuzzRng::next(self : UrlFuzzRng) -> Int64 {
  let mut x = self.state.val
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.state.val = x
  x
}

///|
fn UrlFuzzRng::below(self : UrlFuzzRng, bound : Int32) -> Int32 {
  let value = self.next() & 0x7FFFFFFFFFFFFFFFL
  (value % bound.to_int64()).to_int()
}

///|
let url_fuzz_fragments : Array[String] = [
  "a", "Z", "0", "9", ":", "/", "//", "?", "#", "@", "[", "]", "%", "%25", "%zz",
  ".", "-", "_", "+", "~", "!", "$", "&", "'", "(", ")", "*", ",", ";", "=", " ",
  "\t", "\r", "\n", "é", "🤣", "\u{0}", "\\", "\"", "<", ">", "|",
]

///|
fn url_fuzz_text(rng : UrlFuzzRng, max : Int32) -> String {
  let sb = StringBuilder()
  let count = rng.below(max + 1)
  let mut i = 0
  while i < count {
    sb.write_view(url_fuzz_fragments[rng.below(url_fuzz_fragments.length())][:])
    i = i + 1
  }
  sb.to_string()
}

///|
fn url_fuzz_contains_char(text : String, needle : Char) -> Bool {
  let mut i = 0
  while i < text.length() {
    if text.unsafe_get(i).unsafe_to_char() == needle {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn url_fuzz_scheme_is_valid(scheme : String) -> Bool {
  if scheme.length() == 0 {
    return true
  }
  if !is_alpha(scheme.unsafe_get(0).unsafe_to_char()) {
    return false
  }
  let mut i = 0
  while i < scheme.length() {
    let c = scheme.unsafe_get(i).unsafe_to_char()
    let code = c.to_int()
    if (code >= 65 && code <= 90) || !is_scheme_char(c) {
      return false
    }
    i = i + 1
  }
  true
}

///|
test "url_parsers_do_not_panic_on_random_input" {
  let rng = UrlFuzzRng::new(0x1357_9BDF_2468_ACE0L)
  let mut i = 0
  while i < 20000 {
    let text = url_fuzz_text(rng, 24)
    let (scheme, host, port) = split_url_parts(text)
    assert_true(url_fuzz_scheme_is_valid(scheme))
    assert_false(has_invalid_authority_char(host[:]))
    assert_false(url_fuzz_contains_char(host, '/'))
    assert_false(url_fuzz_contains_char(host, '?'))
    assert_false(url_fuzz_contains_char(host, '#'))
    assert_false(url_fuzz_contains_char(host, '@'))
    assert_true(port >= -1 && port <= 65535)
    assert_eq(split_scheme(text), scheme)
    assert_eq(split_url(text), (host, port))
    let (path, query) = split_url_path_query(text)
    assert_false(url_fuzz_contains_char(path, '#'))
    assert_false(url_fuzz_contains_char(query, '#'))
    let _ = url_fragment(text)
    let redacted = redact_url(text)
    assert_eq(redact_url(redacted), redacted)
    let normalized = normalize_url_for_transport(text)
    assert_eq(normalize_url_for_transport(normalized), normalized)
    let (_, target) = split_url_for_transport(normalized)
    assert_true(target.length() > 0)
    assert_eq(target.unsafe_get(0).unsafe_to_char(), '/')
    assert_false(url_fuzz_contains_char(target, '#'))
    match connect_authority_target(text) {
      Some(target) => {
        assert_false(url_fuzz_contains_char(target, '/'))
        assert_false(url_fuzz_contains_char(target, '?'))
        assert_false(url_fuzz_contains_char(target, '#'))
        assert_false(url_fuzz_contains_char(target, '@'))
      }
      None => ()
    }
    i = i + 1
  }
}
