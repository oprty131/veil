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
    let peer_calls = call(&core, "call.presence", json!({}));
    assert!(peer_calls.is_array(), "peer call presence is exposed to the core");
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

#[test]
fn upload_many_creates_one_message_with_all_attachments() {
    let base = std::env::var("VEIL_BASE_URL").unwrap_or_else(|_| "https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech".into());
    let username = std::env::var("VEIL_USERNAME").unwrap_or_else(|_| "ui_alice_0cq9".into());
    let password = std::env::var("VEIL_PASSWORD").unwrap_or_else(|_| "password-123".into());
    let dir = std::env::temp_dir().join(format!("veil-upload-many-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("temp dir");
    let sink: veil_core::EventSink = Arc::new(|_: &str, _: Value| {});
    let core = Core::new(dir.clone(), sink).expect("core");
    call(&core, "auth.login", json!({
        "baseUrl": base,
        "username": username,
        "password": password,
        "device": { "id": uuid::Uuid::new_v4().to_string(), "name": "Rust batch test", "platform": "unknown" }
    }));
    let conversations = call(&core, "chat.list", json!({}));
    let convo = conversations.as_array().expect("conversation array")
        .iter().find(|c| c["kind"] == "direct").expect("direct conversation");
    let id = convo["id"].as_str().unwrap().to_string();

    let png = dir.join("pixel.png");
    // 1x1 transparent PNG.
    std::fs::write(&png, base64_png()).expect("png");
    let second = dir.join("pixel-2.png");
    std::fs::write(&second, base64_png()).expect("png");
    let note = dir.join("note.txt");
    std::fs::write(&note, b"batch upload attachment\n").expect("txt");

    let message = call(&core, "message.uploadMany", json!({
        "conversationId": id,
        "clientId": uuid::Uuid::new_v4().to_string(),
        "caption": "batch",
        "attachments": [
            { "path": png.to_string_lossy(), "filename": "pixel.png", "mime": "image/png", "kind": "image" },
            { "path": second.to_string_lossy(), "filename": "pixel-2.png", "mime": "image/png", "kind": "image" },
            { "path": note.to_string_lossy(), "filename": "note.txt", "mime": "text/plain", "kind": "file" }
        ]
    }));
    let attachments = message["attachments"].as_array().expect("attachments array");
    assert_eq!(attachments.len(), 3, "expected every attachment on one message: {}", message);
    let ids: Vec<&str> = attachments.iter().map(|a| a["id"].as_str().unwrap()).collect();
    assert_ne!(ids[0], ids[1], "attachments must be distinct");
    assert_ne!(ids[1], ids[2], "attachments must be distinct");
    assert_eq!(message["body"]["caption"], "batch");
    let message_id = message["id"].as_str().unwrap().to_string();

    let reopened = call(&core, "chat.open", json!({ "conversationId": id, "limit": 5 }));
    let found = reopened["messages"].as_array().unwrap().iter()
        .find(|m| m["id"] == message_id.as_str()).expect("message persisted");
    assert_eq!(found["attachments"].as_array().unwrap().len(), 3);

    call(&core, "message.delete", json!({ "id": message_id }));
    call(&core, "auth.logout", json!({}));
    let _ = std::fs::remove_dir_all(dir);
}

fn base64_png() -> Vec<u8> {
    // iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==
    const TABLE: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const SRC: &str = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
    let mut out = Vec::new();
    let mut buffer = 0u32;
    let mut bits = 0u32;
    for c in SRC.bytes() {
        if c == b'=' { break; }
        let Some(index) = TABLE.iter().position(|&t| t == c) else { continue };
        buffer = (buffer << 6) | index as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buffer >> bits) & 0xff) as u8);
        }
    }
    out
}

#[test]
fn single_upload_then_send_message() {
    let base = std::env::var("VEIL_BASE_URL").unwrap_or_else(|_| "https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech".into());
    let username = std::env::var("VEIL_USERNAME").unwrap_or_else(|_| "ui_alice_0cq9".into());
    let password = std::env::var("VEIL_PASSWORD").unwrap_or_else(|_| "password-123".into());
    let dir = std::env::temp_dir().join(format!("veil-upload-one-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("temp dir");
    let events: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));
    let captured = Arc::clone(&events);
    let sink: veil_core::EventSink = Arc::new(move |event: &str, data: Value| {
        captured.lock().unwrap().push(json!({ "event": event, "data": data }));
    });
    let core = Core::new(dir.clone(), sink).expect("core");
    call(&core, "auth.login", json!({
        "baseUrl": base,
        "username": username,
        "password": password,
        "device": { "id": uuid::Uuid::new_v4().to_string(), "name": "Rust single upload", "platform": "unknown" }
    }));
    let conversations = call(&core, "chat.list", json!({}));
    let convo = conversations.as_array().expect("array")
        .iter().find(|c| c["kind"] == "direct").expect("direct conversation");
    let id = convo["id"].as_str().unwrap().to_string();
    let png = dir.join("one.png");
    std::fs::write(&png, base64_png()).expect("png");

    let upload_id = "probe-" .to_string() + &uuid::Uuid::new_v4().simple().to_string();
    call(&core, "message.uploadOne", json!({
        "path": png.to_string_lossy(),
        "filename": "one.png",
        "mime": "image/png",
        "kind": "image",
        "uploadId": upload_id,
        "width": 1,
        "height": 1,
    }));
    let deadline = Instant::now() + Duration::from_secs(60);
    let mut attachment_id: Option<String> = None;
    while Instant::now() < deadline {
        {
            let events = events.lock().unwrap();
            for event in events.iter() {
                if event["event"] == "attachment.uploaded" && event["data"]["uploadId"] == upload_id.as_str() {
                    attachment_id = event["data"]["attachment"]["id"].as_str().map(|value| value.to_string());
                }
                if event["event"] == "attachment.failed" && event["data"]["uploadId"] == upload_id.as_str() {
                    panic!("upload failed: {}", event["data"]);
                }
            }
        }
        if attachment_id.is_some() { break; }
        std::thread::sleep(Duration::from_millis(120));
    }
    let attachment_id = attachment_id.expect("attachment.uploaded event");

    let message = call(&core, "message.send", json!({
        "clientId": uuid::Uuid::new_v4().to_string(),
        "conversationId": id,
        "type": "image",
        "body": { "attachmentIds": [attachment_id] },
        "replyTo": Value::Null,
    }));
    assert_eq!(message["attachments"].as_array().unwrap().len(), 1);
    assert_eq!(message["attachments"][0]["width"], 1);
    call(&core, "message.delete", json!({ "id": message["id"] }));
    call(&core, "auth.logout", json!({}));
    let _ = std::fs::remove_dir_all(dir);
}
