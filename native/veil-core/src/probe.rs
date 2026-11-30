use base64::Engine;
use super::*;
use serde_json::json;
use std::sync::Mutex;

fn reg(rt: &tokio::runtime::Runtime, core: &Arc<Core>, tag: &str) -> String {
    let username = format!("pb{}{}", tag, std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos() % 1000000);
    let res = rt.block_on(core.dispatch(Request {
        id: None,
        cmd: "auth.register".into(),
        args: json!({
            "baseUrl": "https://api.peeky.cc",
            "username": username,
            "password": "password123",
            "displayName": "Probe",
            "device": {"id": uuid::Uuid::new_v4().to_string(), "name": "probe", "platform": "android"}
        }),
    }));
    match res { Ok(v) => { println!("register {} ok", username); v["session"]["user"]["id"].as_str().unwrap().to_string() }, Err(e) => panic!("register: {:?}", e) }
}

#[test]
fn probe_upload_many() {
    let dir = std::env::temp_dir().join(format!("veil-probe-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let events: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
    let sink_events = Arc::clone(&events);
    let sink: EventSink = Arc::new(move |event: &str, data: Value| {
        sink_events.lock().unwrap().push(format!("{event} {data}"));
    });
    let core = Core::new(dir.clone(), sink).unwrap();
    let rt = tokio::runtime::Runtime::new().unwrap();

    let a = reg(&rt, &core, "a");
    let b = reg(&rt, &core, "b");
    // Registering B left B as the active session; create the direct chat with A.
    let conv = rt.block_on(core.dispatch(Request { id: None, cmd: "chat.createDirect".into(), args: json!({"userId": a}) })).unwrap();
    let conv_id = conv["id"].as_str().unwrap().to_string();
    println!("conversation {}", conv_id);

    // 1x1 PNG
    let png = base64::engine::general_purpose::STANDARD.decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
    ).unwrap();
    let path = dir.join("probe.png");
    std::fs::write(&path, &png).unwrap();

    // synchronous path (no uploadId)
    let sync_res = rt.block_on(core.dispatch(Request {
        id: None,
        cmd: "message.uploadMany".into(),
        args: json!({
            "conversationId": conv_id,
            "clientId": uuid::Uuid::new_v4().to_string(),
            "caption": "",
            "replyTo": null,
            "attachments": [{"path": path.to_string_lossy(), "filename": "probe.png", "mime": "image/png", "kind": "image"}]
        }),
    }));
    println!("SYNC uploadMany => {:?}", sync_res.as_ref().map(|_| "ok").map_err(|e| format!("{:?}", e)));

    // asynchronous path (the Android client uses this)
    let upload_id = uuid::Uuid::new_v4().to_string();
    let async_res = rt.block_on(core.dispatch(Request {
        id: None,
        cmd: "message.uploadMany".into(),
        args: json!({
            "conversationId": conv_id,
            "clientId": uuid::Uuid::new_v4().to_string(),
            "caption": "",
            "replyTo": null,
            "uploadId": upload_id,
            "attachments": [{"path": path.to_string_lossy(), "filename": "probe.png", "mime": "image/png", "kind": "image"}]
        }),
    }));
    println!("ASYNC start => {:?}", async_res.map(|_| "ok"));
    for _ in 0..120 {
        if events.lock().unwrap().iter().any(|e| e.starts_with("upload.finished") || e.starts_with("upload.failed")) { break; }
        std::thread::sleep(std::time::Duration::from_millis(500));
    }
    for e in events.lock().unwrap().iter() { println!("EVENT {}", &e[..e.len().min(400)]); }
}
