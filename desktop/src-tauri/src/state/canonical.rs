use super::StateError;
use serde_json::{Map, Number, Value};
use sha2::{Digest, Sha256};
use std::cmp::Ordering;
use std::collections::BTreeMap;

/// ECMAScript `Number.MAX_SAFE_INTEGER` (`2^53 - 1`).
pub const JS_MAX_SAFE_INTEGER: i64 = 9_007_199_254_740_991;
/// ECMAScript `Number.MIN_SAFE_INTEGER` (`-(2^53 - 1)`).
pub const JS_MIN_SAFE_INTEGER: i64 = -9_007_199_254_740_991;

const ROW_KEYS: [&str; 3] = ["items", "episodes", "releases"];
const HEADER_KEYS: [&str; 6] = [
    "protocol",
    "schemaVersion",
    "hashAlgorithm",
    "stateId",
    "revision",
    "updatedAt",
];

#[derive(Debug, Clone, PartialEq, Eq)]
struct Utf16Key(String);

impl Ord for Utf16Key {
    fn cmp(&self, other: &Self) -> Ordering {
        utf16_cmp(&self.0, &other.0)
    }
}

impl PartialOrd for Utf16Key {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Debug, Clone)]
enum Fragment {
    Value(Vec<u8>),
    Rows(Vec<Vec<u8>>),
}

/// Incremental canonical payload cache matching `CanonicalJSON.StatePayload` in Swift.
#[derive(Debug, Clone)]
pub struct StatePayload {
    fragments: BTreeMap<Utf16Key, Fragment>,
}

impl StatePayload {
    pub fn from_map(state: &Map<String, Value>) -> Self {
        let mut fragments = BTreeMap::new();
        for (key, value) in state {
            if key == "coreMeta" {
                continue;
            }
            if ROW_KEYS.contains(&key.as_str()) {
                if let Value::Array(rows) = value {
                    if rows.iter().all(|row| row.is_object()) {
                        let encoded_rows = rows.iter().map(CanonicalJson::encode).collect();
                        fragments.insert(Utf16Key(key.clone()), Fragment::Rows(encoded_rows));
                        continue;
                    }
                }
            }
            fragments.insert(
                Utf16Key(key.clone()),
                Fragment::Value(CanonicalJson::encode(value)),
            );
        }
        Self { fragments }
    }

    pub fn replace_rows(&mut self, key: &str, rows: &[Value], changed_indices: &[usize]) {
        if !ROW_KEYS.contains(&key) || !rows.iter().all(|row| row.is_object()) {
            self.fragments.insert(
                Utf16Key(key.to_string()),
                Fragment::Value(CanonicalJson::encode(&Value::Array(rows.to_vec()))),
            );
            return;
        }

        let k = Utf16Key(key.to_string());
        let Some(Fragment::Rows(mut encoded)) = self.fragments.remove(&k) else {
            let encoded = rows.iter().map(CanonicalJson::encode).collect();
            self.fragments.insert(k, Fragment::Rows(encoded));
            return;
        };

        if encoded.len() > rows.len() {
            let encoded = rows.iter().map(CanonicalJson::encode).collect();
            self.fragments.insert(k, Fragment::Rows(encoded));
            return;
        }

        for &idx in changed_indices {
            if idx < encoded.len() {
                encoded[idx] = CanonicalJson::encode(&rows[idx]);
            }
        }
        for row in rows.iter().skip(encoded.len()) {
            encoded.push(CanonicalJson::encode(row));
        }
        self.fragments.insert(k, Fragment::Rows(encoded));
    }

    pub fn update_header(&mut self, state: &Map<String, Value>) {
        for key in HEADER_KEYS {
            let k = Utf16Key(key.to_string());
            match state.get(key) {
                Some(val) => {
                    self.fragments
                        .insert(k, Fragment::Value(CanonicalJson::encode(val)));
                }
                None => {
                    self.fragments.remove(&k);
                }
            }
        }
    }

    pub fn canonical_bytes(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(256);
        out.push(b'{');
        for (idx, (key, fragment)) in self.fragments.iter().enumerate() {
            if idx > 0 {
                out.push(b',');
            }
            append_escaped_bytes(&key.0, &mut out);
            out.push(b':');
            match fragment {
                Fragment::Value(bytes) => out.extend_from_slice(bytes),
                Fragment::Rows(rows) => {
                    out.push(b'[');
                    for (row_idx, row) in rows.iter().enumerate() {
                        if row_idx > 0 {
                            out.push(b',');
                        }
                        out.extend_from_slice(row);
                    }
                    out.push(b']');
                }
            }
        }
        out.push(b'}');
        out
    }

    pub fn hash(&self) -> String {
        let mut hasher = Sha256::new();
        hasher.update(b"{");
        let mut key_buf = Vec::new();
        for (idx, (key, fragment)) in self.fragments.iter().enumerate() {
            if idx > 0 {
                hasher.update(b",");
            }
            key_buf.clear();
            append_escaped_bytes(&key.0, &mut key_buf);
            hasher.update(&key_buf);
            hasher.update(b":");
            match fragment {
                Fragment::Value(bytes) => hasher.update(bytes),
                Fragment::Rows(rows) => {
                    hasher.update(b"[");
                    for (row_idx, row) in rows.iter().enumerate() {
                        if row_idx > 0 {
                            hasher.update(b",");
                        }
                        hasher.update(row);
                    }
                    hasher.update(b"]");
                }
            }
        }
        hasher.update(b"}");
        format!("sha256:{}", hex_lower(&hasher.finalize()))
    }
}

pub struct CanonicalJson;

impl CanonicalJson {
    /// Encodes any JSON value to canonical bytes (does NOT strip `coreMeta`).
    pub fn encode(value: &Value) -> Vec<u8> {
        let mut out = Vec::with_capacity(128);
        append_value(value, &mut out);
        out
    }

    /// Encodes a root state object to canonical bytes, stripping ONLY the top-level `"coreMeta"` key.
    pub fn canonical_state_bytes(state: &Map<String, Value>) -> Vec<u8> {
        let mut keys: Vec<&str> = state
            .keys()
            .filter(|k| k.as_str() != "coreMeta")
            .map(String::as_str)
            .collect();
        keys.sort_by(|a, b| utf16_cmp(a, b));

        let mut out = Vec::with_capacity(512);
        out.push(b'{');
        for (idx, key) in keys.into_iter().enumerate() {
            if idx > 0 {
                out.push(b',');
            }
            append_escaped_bytes(key, &mut out);
            out.push(b':');
            if let Some(val) = state.get(key) {
                append_value(val, &mut out);
            } else {
                out.extend_from_slice(b"null");
            }
        }
        out.push(b'}');
        out
    }

    /// Computes `"sha256:" + 64-char lowercase hex` for a state object, stripping ONLY top-level `"coreMeta"`.
    pub fn state_hash(state: &Map<String, Value>) -> String {
        let bytes = Self::canonical_state_bytes(state);
        let digest = Sha256::digest(&bytes);
        format!("sha256:{}", hex_lower(&digest))
    }

    /// Computes `"sha256:" + 64-char lowercase hex` for a `Value::Object`.
    pub fn state_hash_value(value: &Value) -> Result<String, StateError> {
        let map = value.as_object().ok_or_else(|| {
            StateError::CorruptState("state payload root must be a JSON object".into())
        })?;
        Ok(Self::state_hash(map))
    }

    /// Computes raw 64-char lowercase SHA-256 hex (without `"sha256:"` prefix) for arbitrary UTF-8 text.
    pub fn hash_text(value: &str) -> String {
        let digest = Sha256::digest(value.as_bytes());
        hex_lower(&digest)
    }

    /// Formats a `f64` identically to Swift `CanonicalJSON.number(_:)` / ECMAScript `Number.prototype.toString`.
    pub fn format_f64(value: f64) -> String {
        format_ecmascript_f64(value)
    }
}

/// Compares two UTF-8 strings by UTF-16 code units (`u16`) lexicographically.
pub fn utf16_cmp(lhs: &str, rhs: &str) -> Ordering {
    let mut left = lhs.encode_utf16();
    let mut right = rhs.encode_utf16();
    loop {
        match (left.next(), right.next()) {
            (Some(a), Some(b)) => {
                if a != b {
                    return a.cmp(&b);
                }
            }
            (None, Some(_)) => return Ordering::Less,
            (Some(_), None) => return Ordering::Greater,
            (None, None) => return Ordering::Equal,
        }
    }
}

fn hex_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

fn append_value(value: &Value, out: &mut Vec<u8>) {
    match value {
        Value::Null => out.extend_from_slice(b"null"),
        Value::Bool(true) => out.extend_from_slice(b"true"),
        Value::Bool(false) => out.extend_from_slice(b"false"),
        Value::Number(num) => append_number(num, out),
        Value::String(s) => append_escaped_bytes(s, out),
        Value::Array(items) => {
            out.push(b'[');
            for (idx, item) in items.iter().enumerate() {
                if idx > 0 {
                    out.push(b',');
                }
                append_value(item, out);
            }
            out.push(b']');
        }
        Value::Object(map) => {
            let mut keys: Vec<&str> = map.keys().map(String::as_str).collect();
            keys.sort_by(|a, b| utf16_cmp(a, b));
            out.push(b'{');
            for (idx, key) in keys.into_iter().enumerate() {
                if idx > 0 {
                    out.push(b',');
                }
                append_escaped_bytes(key, out);
                out.push(b':');
                if let Some(val) = map.get(key) {
                    append_value(val, out);
                } else {
                    out.extend_from_slice(b"null");
                }
            }
            out.push(b'}');
        }
    }
}

fn append_number(num: &Number, out: &mut Vec<u8>) {
    if let Some(i) = num.as_i64() {
        if (JS_MIN_SAFE_INTEGER..=JS_MAX_SAFE_INTEGER).contains(&i) {
            out.extend_from_slice(i.to_string().as_bytes());
        } else {
            out.extend_from_slice(format_ecmascript_f64(i as f64).as_bytes());
        }
    } else if let Some(u) = num.as_u64() {
        if u <= JS_MAX_SAFE_INTEGER as u64 {
            out.extend_from_slice(u.to_string().as_bytes());
        } else {
            out.extend_from_slice(format_ecmascript_f64(u as f64).as_bytes());
        }
    } else if let Some(f) = num.as_f64() {
        out.extend_from_slice(format_ecmascript_f64(f).as_bytes());
    } else {
        out.extend_from_slice(b"null");
    }
}

fn format_ecmascript_f64(value: f64) -> String {
    if !value.is_finite() {
        return "null".to_string();
    }
    if value == 0.0 {
        return "0".to_string();
    }

    let abs_val = value.abs();
    // `serde_json` uses `zmij` for shortest round-trip IEEE-754 decimal formatting.
    let raw = serde_json::to_string(&abs_val).unwrap_or_else(|_| abs_val.to_string());
    let (sig_str, exp) = match raw.split_once(['e', 'E']) {
        Some((s, e)) => (s, e.parse::<i32>().unwrap_or(0)),
        None => (raw.as_str(), 0),
    };
    let (int_part, frac_part) = match sig_str.split_once('.') {
        Some((i, f)) => (i, f),
        None => (sig_str, ""),
    };

    let digits_with_zeros = format!("{int_part}{frac_part}");
    let leading = digits_with_zeros
        .bytes()
        .take_while(|&b| b == b'0')
        .count();
    let trailing = digits_with_zeros
        .bytes()
        .rev()
        .take_while(|&b| b == b'0')
        .count();

    if leading + trailing >= digits_with_zeros.len() {
        return "0".to_string();
    }
    let digits = &digits_with_zeros[leading..digits_with_zeros.len() - trailing];
    let point = (int_part.len() as i32) + exp - (leading as i32);
    let sign = if value < 0.0 { "-" } else { "" };

    if point > 0 && point <= 21 {
        let p = point as usize;
        if p >= digits.len() {
            format!("{sign}{digits}{}", "0".repeat(p - digits.len()))
        } else {
            format!("{sign}{}.{}", &digits[..p], &digits[p..])
        }
    } else if point <= 0 && point > -6 {
        format!("{sign}0.{}{digits}", "0".repeat((-point) as usize))
    } else {
        let mantissa = if digits.len() == 1 {
            digits.to_string()
        } else {
            format!("{}.{}", &digits[..1], &digits[1..])
        };
        let exp_sign = if point > 0 { "+" } else { "" };
        format!("{sign}{mantissa}e{exp_sign}{}", point - 1)
    }
}

fn append_escaped_bytes(value: &str, out: &mut Vec<u8>) {
    out.push(b'"');
    let bytes = value.as_bytes();
    if !bytes.iter().any(|&b| b < 32 || b == b'"' || b == b'\\') {
        out.extend_from_slice(bytes);
        out.push(b'"');
        return;
    }

    for ch in value.chars() {
        match ch {
            '\u{0008}' => out.extend_from_slice(br"\b"),
            '\t' => out.extend_from_slice(br"\t"),
            '\n' => out.extend_from_slice(br"\n"),
            '\u{000C}' => out.extend_from_slice(br"\f"),
            '\r' => out.extend_from_slice(br"\r"),
            '"' => out.extend_from_slice(br#"\""#),
            '\\' => out.extend_from_slice(br"\\"),
            c if (c as u32) <= 0x1F => {
                let code = format!("\\u{:04x}", c as u32);
                out.extend_from_slice(code.as_bytes());
            }
            c => {
                let mut buf = [0u8; 4];
                let s = c.encode_utf8(&mut buf);
                out.extend_from_slice(s.as_bytes());
            }
        }
    }
    out.push(b'"');
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn canonical_json_handles_coremeta_utf16_escaping_and_numbers() {
        let val = json!({
            "protocol": "media-workbench/core",
            "schemaVersion": 2,
            "hashAlgorithm": "canonical-json-v1",
            "stateId": "00000000-0000-4000-8000-000000000001",
            "revision": 1,
            "updatedAt": "2026-11-26T00:00:00Z",
            "coreMeta": { "stateHash": "sha256:ignored", "revision": 1 },
            "utf16Edge": { "\u{E000}": 1, "🚀": 2, "a": 3 },
            "numbers": [0, -0.0, 0.1, 1e-7, 1e-6, 1e20, 1e21, 9_007_199_254_740_991_i64, 9_007_199_254_740_993_i64],
            "strings": "a/b\"\\\u{0008}\t\n\u{000C}\r\u{0001}中文"
        });

        let hash = CanonicalJson::state_hash_value(&val).unwrap();
        assert_eq!(
            hash,
            "sha256:01dc5e396a617e56de024756ebc57cc161fb3d6ababbd3c3c46d513612a490d6"
        );

        let payload = StatePayload::from_map(val.as_object().unwrap());
        assert_eq!(payload.hash(), hash);
        assert_eq!(
            payload.canonical_bytes(),
            CanonicalJson::canonical_state_bytes(val.as_object().unwrap())
        );

        assert_eq!(
            CanonicalJson::hash_text("hello"),
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        );
    }

    #[test]
    fn state_payload_incremental_updates_match_full_hash() {
        let mut map = json!({
            "protocol": "media-workbench/core",
            "schemaVersion": 2,
            "hashAlgorithm": "canonical-json-v1",
            "stateId": "s1",
            "revision": 1,
            "updatedAt": "2026-11-26T00:00:00Z",
            "episodes": [
                {"id": "e1", "title": "one"},
                {"id": "e2", "title": "two"}
            ],
            "coreMeta": {"stateHash": "old"}
        })
        .as_object()
        .unwrap()
        .clone();

        let mut payload = StatePayload::from_map(&map);
        assert_eq!(payload.hash(), CanonicalJson::state_hash(&map));

        map.insert("revision".to_string(), json!(2));
        map.get_mut("episodes").unwrap().as_array_mut().unwrap()[1] =
            json!({"id": "e2", "title": "two-edited"});
        map.get_mut("episodes")
            .unwrap()
            .as_array_mut()
            .unwrap()
            .push(json!({"id": "e3", "title": "three"}));

        let rows = map["episodes"].as_array().unwrap().clone();
        payload.replace_rows("episodes", &rows, &[1]);
        payload.update_header(&map);

        assert_eq!(payload.hash(), CanonicalJson::state_hash(&map));
    }
}
