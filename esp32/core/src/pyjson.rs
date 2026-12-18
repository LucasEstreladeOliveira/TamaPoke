//! JSON as Python's `json` module writes it, and the bits of Python's value
//! semantics the server's rules rely on (truthiness, ==, int(), str()), so
//! answers match `link/server.py` byte for byte.

use serde_json::{Map, Number, Value};

/// `json.dumps(v, ensure_ascii=False)`: ", " and ": " separators, Python's float repr.
pub fn dumps(v: &Value) -> String {
    let mut out = String::new();
    write(&mut out, v);
    out
}

fn write(out: &mut String, v: &Value) {
    match v {
        Value::Null => out.push_str("null"),
        Value::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Number(n) => out.push_str(&number(n)),
        Value::String(s) => string(out, s),
        Value::Array(a) => {
            out.push('[');
            for (i, x) in a.iter().enumerate() {
                if i > 0 {
                    out.push_str(", ");
                }
                write(out, x);
            }
            out.push(']');
        }
        Value::Object(m) => {
            out.push('{');
            for (i, (k, x)) in m.iter().enumerate() {
                if i > 0 {
                    out.push_str(", ");
                }
                string(out, k);
                out.push_str(": ");
                write(out, x);
            }
            out.push('}');
        }
    }
}

fn string(out: &mut String, s: &str) {
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}

fn number(n: &Number) -> String {
    if let Some(i) = n.as_i64() {
        i.to_string()
    } else if let Some(u) = n.as_u64() {
        u.to_string()
    } else {
        float_repr(n.as_f64().unwrap_or(f64::NAN))
    }
}

/// Python's `repr(float)` (and what json writes): the shortest digits that
/// round-trip, fixed notation from 1e-4 up to 1e16, else d.ddde+XX.
pub fn float_repr(x: f64) -> String {
    if x.is_nan() {
        return "NaN".into();
    }
    if x.is_infinite() {
        return if x > 0.0 { "Infinity" } else { "-Infinity" }.into();
    }
    let e = format!("{:e}", x.abs()); // shortest round-trip digits: "1.2345e3"
    let (mant, exp) = e.split_once('e').unwrap();
    let exp: i32 = exp.parse().unwrap();
    let digits: String = mant.chars().filter(|c| c.is_ascii_digit()).collect();
    let decpt = exp + 1; // digits are 0.ddd x 10^decpt
    let sign = if x.is_sign_negative() { "-" } else { "" };
    if !(-4..16).contains(&(decpt - 1)) {
        let rest = &digits[1..];
        let m = if rest.is_empty() { digits[..1].to_string() } else { format!("{}.{}", &digits[..1], rest) };
        return format!("{sign}{m}e{}{:02}", if exp < 0 { '-' } else { '+' }, exp.abs());
    }
    let s = if decpt <= 0 {
        format!("0.{}{}", "0".repeat((-decpt) as usize), digits)
    } else if decpt as usize >= digits.len() {
        format!("{}{}.0", digits, "0".repeat(decpt as usize - digits.len()))
    } else {
        format!("{}.{}", &digits[..decpt as usize], &digits[decpt as usize..])
    };
    format!("{sign}{s}")
}

/// A float as JSON stores it (Python's time.time() values).
pub fn float(x: f64) -> Value {
    Number::from_f64(x).map(Value::Number).unwrap_or(Value::Null)
}

/// Python truthiness.
pub fn truthy(v: Option<&Value>) -> bool {
    match v {
        None | Some(Value::Null) => false,
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_f64().map(|f| f != 0.0).unwrap_or(false),
        Some(Value::String(s)) => !s.is_empty(),
        Some(Value::Array(a)) => !a.is_empty(),
        Some(Value::Object(m)) => !m.is_empty(),
    }
}

fn as_num(v: &Value) -> Option<f64> {
    match v {
        Value::Bool(b) => Some(*b as i64 as f64),
        Value::Number(n) => n.as_f64(),
        _ => None,
    }
}

/// Python `==` between values read from JSON (True == 1 == 1.0).
pub fn eq(a: Option<&Value>, b: Option<&Value>) -> bool {
    let null = Value::Null;
    let (a, b) = (a.unwrap_or(&null), b.unwrap_or(&null));
    match (a, b) {
        (Value::Null, Value::Null) => true,
        (Value::String(x), Value::String(y)) => x == y,
        (Value::Array(x), Value::Array(y)) => x.len() == y.len() && x.iter().zip(y).all(|(p, q)| eq(Some(p), Some(q))),
        (Value::Object(x), Value::Object(y)) => {
            x.len() == y.len() && x.iter().all(|(k, p)| y.get(k).is_some_and(|q| eq(Some(p), Some(q))))
        }
        _ => match (as_num(a), as_num(b)) {
            (Some(x), Some(y)) => match (int_of(a), int_of(b)) {
                (Some(i), Some(j)) => i == j,
                _ => x == y,
            },
            _ => false,
        },
    }
}

fn int_of(v: &Value) -> Option<i128> {
    match v {
        Value::Bool(b) => Some(*b as i128),
        Value::Number(n) => n.as_i64().map(|i| i as i128).or(n.as_u64().map(|u| u as i128)),
        _ => None,
    }
}

/// An error Python would raise: its message (as `str(e)` gives it).
#[derive(Debug, Clone, PartialEq)]
pub struct PyError(pub String);

/// Python `int(x)` on a value read from JSON or a query string.
pub fn int(v: Option<&Value>) -> Result<i64, PyError> {
    match v {
        Some(Value::Bool(b)) => Ok(*b as i64),
        Some(Value::Number(n)) => {
            if let Some(i) = n.as_i64() {
                Ok(i)
            } else if let Some(u) = n.as_u64() {
                Ok(u as i64)
            } else {
                let f = n.as_f64().unwrap_or(f64::NAN);
                if f.is_nan() {
                    Err(PyError("cannot convert float NaN to integer".into()))
                } else if f.is_infinite() {
                    Err(PyError("cannot convert float infinity to integer".into()))
                } else {
                    Ok(f.trunc() as i64)
                }
            }
        }
        Some(Value::String(s)) => int_str(s),
        Some(other) => Err(PyError(format!(
            "int() argument must be a string, a bytes-like object or a real number, not '{}'",
            type_name(other)
        ))),
        None => Err(PyError(
            "int() argument must be a string, a bytes-like object or a real number, not 'NoneType'".into(),
        )),
    }
}

/// Python `int(s)` for a string, base 10.
pub fn int_str(s: &str) -> Result<i64, PyError> {
    let bad = || PyError(format!("invalid literal for int() with base 10: {}", repr_str(s)));
    let t = s.trim_matches(|c: char| c.is_whitespace());
    let (neg, digits) = match t.as_bytes().first() {
        Some(b'-') => (true, &t[1..]),
        Some(b'+') => (false, &t[1..]),
        _ => (false, t),
    };
    if digits.is_empty() || digits.starts_with('_') || digits.ends_with('_') || digits.contains("__") {
        return Err(bad());
    }
    let mut v: i64 = 0;
    for c in digits.chars() {
        if c == '_' {
            continue;
        }
        let d = c.to_digit(10).ok_or_else(bad)? as i64;
        v = v.checked_mul(10).and_then(|x| x.checked_add(d)).ok_or_else(bad)?;
    }
    Ok(if neg { -v } else { v })
}

/// str.isdigit() (ASCII and the other Unicode digits).
pub fn isdigit(s: &str) -> bool {
    !s.is_empty() && s.chars().all(|c| c.is_ascii_digit() || (!c.is_ascii() && c.is_numeric() && c.to_digit(10).is_some()))
}

pub fn type_name(v: &Value) -> &'static str {
    match v {
        Value::Null => "NoneType",
        Value::Bool(_) => "bool",
        Value::Number(n) if n.is_f64() => "float",
        Value::Number(_) => "int",
        Value::String(_) => "str",
        Value::Array(_) => "list",
        Value::Object(_) => "dict",
    }
}

/// Python `repr(str)`.
pub fn repr_str(s: &str) -> String {
    let q = if s.contains('\'') && !s.contains('"') { '"' } else { '\'' };
    let mut out = String::new();
    out.push(q);
    for c in s.chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c == q => {
                out.push('\\');
                out.push(c);
            }
            c if (c as u32) < 0x20 || c as u32 == 0x7f => out.push_str(&format!("\\x{:02x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push(q);
    out
}

/// Python `str(x)` for a value read from JSON (None is "None").
pub fn to_str(v: &Value) -> String {
    match v {
        Value::Null => "None".into(),
        Value::Bool(b) => if *b { "True" } else { "False" }.into(),
        Value::Number(n) => number(n),
        Value::String(s) => s.clone(),
        other => repr(other),
    }
}

fn repr(v: &Value) -> String {
    match v {
        Value::String(s) => repr_str(s),
        Value::Array(a) => format!("[{}]", a.iter().map(repr).collect::<Vec<_>>().join(", ")),
        Value::Object(m) => format!(
            "{{{}}}",
            m.iter().map(|(k, x)| format!("{}: {}", repr_str(k), repr(x))).collect::<Vec<_>>().join(", ")
        ),
        other => to_str(other),
    }
}

/// `ds_text(x)` takes None as "" (and anything else through str()).
pub fn text_of(v: Option<&Value>) -> String {
    match v {
        None | Some(Value::Null) => String::new(),
        Some(x) => to_str(x),
    }
}

/// An object, or an empty one.
pub fn obj(v: Option<&Value>) -> Map<String, Value> {
    match v {
        Some(Value::Object(m)) => m.clone(),
        _ => Map::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn floats_like_python() {
        for (x, s) in [
            (1765900000.0, "1765900000.0"),
            (1765900000.123456, "1765900000.123456"),
            (0.1, "0.1"),
            (1e16, "1e+16"),
            (1e15, "1000000000000000.0"),
            (1.5e16, "1.5e+16"),
            (0.0001, "0.0001"),
            (0.00001, "1e-05"),
            (-2.5, "-2.5"),
            (0.0, "0.0"),
            (-0.0, "-0.0"),
            (123.0, "123.0"),
            (1e-300, "1e-300"),
        ] {
            assert_eq!(float_repr(x), s, "{x}");
        }
    }

    #[test]
    fn dumps_like_python() {
        let v: Value = serde_json::from_str(r#"{"a": [1, 2.5, "é\n\u0001"], "b": {}, "c": [], "d": null, "e": true}"#).unwrap();
        assert_eq!(dumps(&v), "{\"a\": [1, 2.5, \"é\\n\\u0001\"], \"b\": {}, \"c\": [], \"d\": null, \"e\": true}");
    }

    #[test]
    fn python_values() {
        assert!(eq(Some(&Value::Bool(true)), Some(&serde_json::json!(1))));
        assert!(eq(Some(&serde_json::json!(2)), Some(&serde_json::json!(2.0))));
        assert!(!eq(Some(&serde_json::json!("2")), Some(&serde_json::json!(2))));
        assert_eq!(int(Some(&serde_json::json!(" -12 "))), Ok(-12));
        assert_eq!(int(Some(&serde_json::json!("1_000"))), Ok(1000));
        assert_eq!(int(Some(&serde_json::json!(25.9))), Ok(25));
        assert_eq!(int(Some(&serde_json::json!("x"))).unwrap_err().0, "invalid literal for int() with base 10: 'x'");
    }
}
