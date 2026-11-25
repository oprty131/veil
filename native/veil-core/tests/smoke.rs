use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use veil_core::{command, Core};

fn call(core: &Arc<Core>, cmd: &str, args: Value) -> Value {
    let raw = json!({ "id": "test", "cmd": cmd, "args": args }).to_string();
    let raw = command(core, &raw);
    let value: Value = serde_json::from_str(&raw).expect("json response");
    assert_eq!(value["ok"], true, "{} failed: {}", cmd, value);
    value["data"].clone()
}

#[test]
fn login_list_open_send_delete() {
    let base = std::env::var("VEIL_BASE_URL").unwrap_or_else(|_| "https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech".into());
    let username = std::env::var("VEIL_USERNAME").unwrap_or_else(|_| "ui_alice_0cq9".into());
    let password = std::env::var("VEIL_PASSWORD").unwrap_or_else(|_| "password-123".into());
    let dir = std::env::temp_dir().join(format!("veil-core-test-{}", std::process::id()));
    let events: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));
    let captured = Arc::clone(&events);
    let sink: veil_core::EventSink = Arc::new(move |event: &str, data: Value| {
        captured.lock().unwrap().push(json!({ "event": event, "data": data }));
    });
    let core = Core::new(dir.clone(), sink).expect("core");
    let login = call(&core, "auth.login", json!({
        "baseUrl": base,
        "username": username,
        "password": password,
        "device": { "id": uuid::Uuid::new_v4().to_string(), "name": "Rust smoke test", "platform": "unknown" }
    }));
    assert_eq!(login["session"]["user"]["username"], username);
    let conversations = call(&core, "chat.list", json!({}));
    let list = conversations.as_array().expect("conversation array");
    assert!(!list.is_empty(), "expected at least one conversation");
    let convo = list.iter().find(|c| c["kind"] == "direct").expect("direct conversation");
    let id = convo["id"].as_str().unwrap();
    let opened = call(&core, "chat.open", json!({ "conversationId": id, "limit": 10 }));
    assert!(opened["messages"].is_array());
    let body = format!("core smoke {}", uuid::Uuid::new_v4().simple());
    let message = call(&core, "message.send", json!({
        "clientId": uuid::Uuid::new_v4().to_string(),
        "conversationId": id,
        "type": "text",
        "body": { "text": body }
    }));
    let message_id = message["id"].as_str().unwrap();
    assert_eq!(message["body"]["text"], body);
    let deleted = call(&core, "message.delete", json!({ "id": message_id }));
    assert_eq!(deleted["deletedAt"].is_null(), false);
    let deadline = Instant::now() + Duration::from_secs(12);
    while Instant::now() < deadline {
        if events.lock().unwrap().iter().any(|e| e["event"] == "realtime.connected") { break; }
        std::thread::sleep(Duration::from_millis(150));
    }
    let captured = events.lock().unwrap();
    assert!(captured.iter().any(|e| e["event"] == "realtime.connected"), "websocket did not connect: {:?}", *captured);
    call(&core, "auth.logout", json!({}));
    let _ = std::fs::remove_dir_all(dir);
}
