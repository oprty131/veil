use crate::models::Session;
use crate::Core;
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::{interval, sleep};
use tokio_tungstenite::tungstenite::Message;

pub struct RealtimeHandle {
    pub stop: Arc<AtomicBool>,
    pub task: tokio::task::JoinHandle<()>,
    pub sender: mpsc::UnboundedSender<String>,
}

impl RealtimeHandle {
    pub fn send(&self, frame: String) -> bool {
        self.sender.send(frame).is_ok()
    }
}

impl RealtimeHandle {
    pub fn stop(&self) {
        self.stop.store(true, Ordering::SeqCst);
        self.task.abort();
    }
}

fn ws_url(session: &Session) -> Option<String> {
    let mut url = url::Url::parse(&session.base_url).ok()?;
    let scheme = match url.scheme() {
        "https" => "wss",
        _ => "ws",
    };
    url.set_scheme(scheme).ok()?;
    // Keep any base path (the public API lives at .../api) instead of
    // replacing it with "/v1/ws".
    let prefix = url.path().trim_end_matches('/').to_string();
    url.set_path(&format!("{prefix}/v1/ws"));
    url.query_pairs_mut().append_pair("token", &session.access_token);
    Some(url.to_string())
}

pub async fn run(core: Arc<Core>, stop: Arc<AtomicBool>, mut outgoing: mpsc::UnboundedReceiver<String>) {
    let mut backoff = 1u64;
    loop {
        if stop.load(Ordering::SeqCst) { break; }
        let Some(session) = core.api.session() else { break; };
        let Some(url) = ws_url(&session) else { break; };
        match tokio_tungstenite::connect_async(&url).await {
            Ok((socket, _)) => {
                backoff = 1;
                core.api.emit("realtime.connected", json!({}));
                let (mut write, mut read) = socket.split();
                let mut ticker = interval(Duration::from_secs(25));
                loop {
                    tokio::select! {
                        _ = ticker.tick() => {
                            if write.send(Message::Text(r#"{"t":"ping"}"#.into())).await.is_err() { break; }
                        }
                        incoming = read.next() => {
                            match incoming {
                                Some(Ok(Message::Text(text))) => {
                                    if let Ok(frame) = serde_json::from_str::<Value>(&text) {
                                        let kind = frame.get("t").and_then(Value::as_str).unwrap_or("unknown").to_string();
                                        if kind == "pong" { continue; }
                                        core.api.emit(&kind, frame);
                                    }
                                }
                                Some(Ok(Message::Ping(payload))) => {
                                    if write.send(Message::Pong(payload)).await.is_err() { break; }
                                }
                                Some(Ok(Message::Close(_))) | None => break,
                                Some(Err(_)) => break,
                                _ => {}
                            }
                        }
                        outbound = outgoing.recv() => {
                            match outbound {
                                Some(text) => {
                                    if write.send(Message::Text(text.into())).await.is_err() { break; }
                                }
                                None => break,
                            }
                        }
                        _ = sleep(Duration::from_secs(1)) => {
                            if stop.load(Ordering::SeqCst) { break; }
                        }
                    }
                }
                core.api.emit("realtime.disconnected", json!({}));
            }
            Err(error) => {
                core.api.emit("realtime.error", json!({ "message": error.to_string() }));
            }
        }
        if stop.load(Ordering::SeqCst) { break; }
        if core.api.refresh().await {
            backoff = 1;
        }
        sleep(Duration::from_secs(backoff)).await;
        backoff = (backoff * 2).min(30);
    }
    core.api.emit("realtime.disconnected", json!({}));
}
