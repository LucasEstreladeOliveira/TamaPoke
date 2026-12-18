//! The link's persistent state, as `State` in `link/server.py`: one JSON object
//! (outbox, inbox, watch, recalls, deposited, log, dsPending, ds), kept as the
//! same JSON values Python keeps so answers come out in the same key order.

use crate::pyjson;
use serde_json::{json, Map, Value};

pub struct State {
    pub d: Map<String, Value>,
}

impl Default for State {
    fn default() -> Self {
        let Value::Object(d) = json!({
            "outbox": [], "inbox": [], "watch": null, "recalls": [], "deposited": [], "log": [], "dsPending": []
        }) else { unreachable!() };
        State { d }
    }
}

impl State {
    /// The saved state over the defaults (a damaged file gives the defaults).
    pub fn load(bytes: &[u8]) -> State {
        let mut s = State::default();
        if let Ok(Value::Object(m)) = serde_json::from_slice::<Value>(bytes) {
            for (k, v) in m {
                s.d.insert(k, v);
            }
        }
        s
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        pyjson::dumps(&Value::Object(self.d.clone())).into_bytes()
    }

    pub fn list(&mut self, k: &str) -> &mut Vec<Value> {
        if !self.d.get(k).is_some_and(Value::is_array) {
            self.d.insert(k.into(), Value::Array(vec![]));
        }
        self.d.get_mut(k).and_then(Value::as_array_mut).unwrap()
    }

    pub fn items(&self, k: &str) -> &[Value] {
        self.d.get(k).and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[])
    }

    /// A log line, newest first, the last 40 kept.
    pub fn note(&mut self, text: String, now: f64) {
        let log = self.list("log");
        log.insert(0, json!({"at": pyjson::float(now), "text": text}));
        log.truncate(40);
    }
}
