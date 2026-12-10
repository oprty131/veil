use base64::Engine;
use crate::error::CoreError;
use crate::models::*;
use futures_util::StreamExt;
use reqwest::{multipart, Method, StatusCode, Url};
use serde::de::DeserializeOwned;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};
use std::time::{Duration, SystemTime};
use tokio::io::AsyncWriteExt;
use tokio_util::io::ReaderStream;

/// Telegram permits 2 GB files through MTProto, so the client no longer caps
/// uploads at 100 MB. The API still enforces its own (configurable) limit.
const MAX_UPLOAD_BYTES: u64 = 2 * 1024 * 1024 * 1024;
const NORMAL_TIMEOUT: Duration = Duration::from_secs(90);
const UPLOAD_TIMEOUT: Duration = Duration::from_secs(2 * 60 * 60);
const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(2 * 60 * 60);
/// Read-through cache for images, files and other downloaded media. Videos are
/// streamed from their signed URL by the native players, so this mostly keeps
/// photos and documents instant across launches. Evict oldest files when it
/// grows past the cap instead of letting the cache grow without bound.
const MEDIA_CACHE_BYTES: u64 = 512 * 1024 * 1024;

pub type EventSink = Arc<dyn Fn(&str, Value) + Send + Sync>;

#[derive(Clone)]
pub struct Api {
    client: reqwest::Client,
    base_url: Arc<RwLock<String>>,
    session: Arc<RwLock<Option<Session>>>,
    sink: EventSink,
    refresh_lock: Arc<tokio::sync::Mutex<()>>,
    media_dir: PathBuf,
}

impl Api {
    pub fn new(media_dir: PathBuf, sink: EventSink) -> Self {
        let client = reqwest::Client::builder()
            .timeout(NORMAL_TIMEOUT)
            .connect_timeout(Duration::from_secs(15))
            .user_agent("Veil/1.0 (native core)")
            .build()
            .expect("http client");
        Self {
            client,
            base_url: Arc::new(RwLock::new(String::new())),
            session: Arc::new(RwLock::new(None)),
            sink,
            refresh_lock: Arc::new(tokio::sync::Mutex::new(())),
            media_dir,
        }
    }

    pub fn emit(&self, event: &str, data: Value) {
        (self.sink)(event, data);
    }

    pub fn set_session(&self, session: Option<Session>) {
        if let Some(value) = &session {
            *self.base_url.write().unwrap() = value.base_url.trim_end_matches('/').to_string();
        }
        *self.session.write().unwrap() = session;
    }

    pub fn session(&self) -> Option<Session> {
        self.session.read().unwrap().clone()
    }

    pub fn base_url(&self) -> String {
        self.base_url.read().unwrap().clone()
    }

    fn require_session(&self) -> Result<Session, CoreError> {
        self.session.read().unwrap().clone().ok_or(CoreError::SignedOut)
    }

    fn url(&self, path: &str) -> Result<Url, CoreError> {
        let base = self.base_url();
        if base.is_empty() {
            return Err(CoreError::BadRequest("Server address is missing".into()));
        }
        Url::parse(&format!("{}{}", base.trim_end_matches('/'), path))
            .map_err(|_| CoreError::BadRequest("Server address is invalid".into()))
    }

    pub async fn login(&self, base_url: &str, username: &str, password: &str, device: Device) -> Result<Session, CoreError> {
        *self.base_url.write().unwrap() = base_url.trim_end_matches('/').to_string();
        let body = json!({ "username": username.trim().to_lowercase(), "password": password, "device": device });
        let tokens: AuthTokens = self.public_request(Method::POST, "/v1/auth/login", Some(body)).await?;
        let session = Session {
            base_url: base_url.trim_end_matches('/').to_string(),
            access_token: tokens.access_token,
            refresh_token: tokens.refresh_token,
            device_id: tokens.device_id,
            user: tokens.user,
        };
        self.set_session(Some(session.clone()));
        Ok(session)
    }

    pub async fn register(&self, base_url: &str, username: &str, password: &str, display_name: &str, device: Device) -> Result<Session, CoreError> {
        *self.base_url.write().unwrap() = base_url.trim_end_matches('/').to_string();
        let body = json!({ "username": username.trim().to_lowercase(), "password": password, "displayName": display_name.trim(), "device": device });
        let tokens: AuthTokens = self.public_request(Method::POST, "/v1/auth/register", Some(body)).await?;
        let session = Session {
            base_url: base_url.trim_end_matches('/').to_string(),
            access_token: tokens.access_token,
            refresh_token: tokens.refresh_token,
            device_id: tokens.device_id,
            user: tokens.user,
        };
        self.set_session(Some(session.clone()));
        Ok(session)
    }

    pub async fn restore(&self, session: Session) -> Result<Session, CoreError> {
        self.set_session(Some(session));
        let user = self.me().await?;
        let mut current = self.require_session()?;
        current.user = user;
        self.set_session(Some(current.clone()));
        Ok(current)
    }

    pub async fn me(&self) -> Result<User, CoreError> {
        self.request(Method::GET, "/v1/users/me", None).await
    }

    pub async fn conversations(&self) -> Result<Vec<Conversation>, CoreError> {
        let mut conversations: Vec<Conversation> = self.request(Method::GET, "/v1/conversations", None).await?;
        // Veil is direct messages only. Older server/channel conversations stay in the
        // database for the web client but never appear in the native apps.
        conversations.retain(|conversation| conversation.kind == "direct");
        Ok(conversations)
    }

    pub async fn conversation(&self, id: &str) -> Result<Conversation, CoreError> {
        self.request(Method::GET, &format!("/v1/conversations/{id}"), None).await
    }

    pub async fn messages(&self, conversation_id: &str, before: Option<&str>, limit: i64) -> Result<MessagePage, CoreError> {
        let mut path = format!("/v1/conversations/{conversation_id}/messages?limit={limit}");
        if let Some(before) = before {
            path.push_str("&before=");
            path.push_str(before);
        }
        self.request(Method::GET, &path, None).await
    }

    pub async fn send(&self, payload: SendPayload) -> Result<Message, CoreError> {
        let body = json!({
            "clientId": payload.client_id,
            "type": payload.kind,
            "body": payload.body,
            "replyTo": payload.reply_to,
        });
        let result: SendResponse = self.request(
            Method::POST,
            &format!("/v1/conversations/{}/messages", payload.conversation_id),
            Some(body),
        ).await?;
        Ok(result.message)
    }

    pub async fn mark_read(&self, conversation_id: &str, up_to_seq: &str) -> Result<(), CoreError> {
        let _: Value = self.request(
            Method::POST,
            &format!("/v1/conversations/{conversation_id}/read"),
            Some(json!({ "upToSeq": up_to_seq })),
        ).await?;
        Ok(())
    }

    pub async fn typing(&self, conversation_id: &str) -> Result<(), CoreError> {
        let _: Value = self.request(
            Method::POST,
            &format!("/v1/conversations/{conversation_id}/typing"),
            Some(json!({})),
        ).await?;
        Ok(())
    }

    pub async fn search_messages(&self, query: &str) -> Result<Value, CoreError> {
        let encoded: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
        self.request(Method::GET, &format!("/v1/search?q={encoded}"), None).await
    }

    pub async fn users(&self, query: &str) -> Result<Vec<User>, CoreError> {
        let encoded: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
        self.request(Method::GET, &format!("/v1/users?q={encoded}"), None).await
    }

    pub async fn create_direct(&self, user_id: &str) -> Result<Conversation, CoreError> {
        self.request(
            Method::POST,
            "/v1/conversations",
            Some(json!({ "kind": "direct", "memberIds": [user_id] })),
        ).await
    }

    pub async fn update_profile(
        &self,
        display_name: Option<&str>,
        username: Option<&str>,
    ) -> Result<User, CoreError> {
        self.request(
            Method::PATCH,
            "/v1/users/me",
            Some(json!({ "displayName": display_name, "username": username })),
        ).await
    }

    /// Register a native push token or a user-supplied relay URL. This goes
    /// through `request`, so an expired access token is refreshed before the
    /// POST instead of failing with a 401.
    pub async fn register_push_token(&self, token: &str, platform: &str) -> Result<Value, CoreError> {
        let session = self.require_session()?;
        self.request(
            Method::POST,
            "/v1/push-tokens",
            Some(json!({
                "deviceId": session.device_id,
                "token": token,
                "platform": platform,
            })),
        ).await
    }

    pub async fn change_password(&self, old_password: &str, new_password: &str) -> Result<(), CoreError> {
        let _: serde_json::Value = self.request(
            Method::POST,
            "/v1/users/me/password",
            Some(json!({ "oldPassword": old_password, "newPassword": new_password })),
        ).await?;
        Ok(())
    }

    pub async fn archive_status(&self) -> Result<ArchiveStatus, CoreError> {
        self.request(Method::GET, "/v1/archive/status", None).await
    }

    pub async fn resolve_embed(&self, url: &str) -> Result<Value, CoreError> {
        self.request(Method::POST, "/v1/embed/resolve", Some(json!({ "url": url }))).await
    }

    pub async fn edit_message(&self, id: &str, text: &str) -> Result<Message, CoreError> {
        self.request(
            Method::PATCH,
            &format!("/v1/messages/{id}"),
            Some(json!({ "text": text })),
        ).await
    }

    pub async fn delete_message(&self, id: &str) -> Result<Message, CoreError> {
        self.request(Method::DELETE, &format!("/v1/messages/{id}"), None).await
    }

    pub async fn start_call(&self, conversation_id: &str, mode: &str) -> Result<Call, CoreError> {
        self.request(
            Method::POST,
            "/v1/calls",
            Some(json!({ "conversationId": conversation_id, "mode": mode })),
        ).await
    }

    pub async fn get_call(&self, id: &str) -> Result<Call, CoreError> {
        self.request(Method::GET, &format!("/v1/calls/{id}"), None).await
    }

    pub async fn rejoin_call(&self, id: &str) -> Result<Call, CoreError> {
        self.request(Method::POST, &format!("/v1/calls/{id}/rejoin"), Some(json!({}))).await
    }

    pub async fn active_calls(&self) -> Result<Vec<Call>, CoreError> {
        self.request(Method::GET, "/v1/calls/active", None).await
    }

    pub async fn peer_call_presence(&self) -> Result<Vec<CallPresence>, CoreError> {
        self.request(Method::GET, "/v1/calls/presence", None).await
    }

    pub async fn call_action(&self, id: &str, action: &str) -> Result<Call, CoreError> {
        self.request(Method::POST, &format!("/v1/calls/{id}/{action}"), Some(json!({}))).await
    }

    pub async fn call_token(&self, id: &str) -> Result<CallToken, CoreError> {
        self.request(Method::POST, &format!("/v1/calls/{id}/token"), Some(json!({}))).await
    }

    /// Create the short-lived screen-share session used by the iOS Broadcast
    /// Extension. Going through `request` refreshes an expired access token,
    /// which the old raw URLSession call did not.
    pub async fn create_screen_session(&self, id: &str) -> Result<Value, CoreError> {
        self.request(Method::POST, &format!("/v1/calls/{id}/screen-session"), Some(json!({}))).await
    }

    pub async fn call_ice(&self) -> Result<IceConfig, CoreError> {
        self.request(Method::GET, "/v1/calls/ice", None).await
    }

    pub async fn logout(&self) {
        let _: Result<Value, _> = self.request(Method::POST, "/v1/auth/logout", Some(json!({}))).await;
        self.set_session(None);
    }

    pub async fn upload_avatar(&self, path: &Path, filename: &str, mime: &str) -> Result<User, CoreError> {
        let file_meta = tokio::fs::metadata(path).await?;
        let length = file_meta.len();
        if length == 0 { return Err(CoreError::BadRequest("That image is empty".into())); }
        if length > 8 * 1024 * 1024 { return Err(CoreError::BadRequest("Avatars are limited to 8 MB".into())); }
        let token = self.require_session()?.access_token;
        let file = tokio::fs::File::open(path).await?;
        let stream = ReaderStream::new(file);
        let part = multipart::Part::stream_with_length(reqwest::Body::wrap_stream(stream), length)
            .file_name(filename.to_string())
            .mime_str(mime)
            .map_err(|_| CoreError::BadRequest("Unsupported image type".into()))?;
        let form = multipart::Form::new().part("file", part);
        let request = self.client.post(self.url("/v1/users/me/avatar")?)
            .bearer_auth(token)
            .multipart(form);
        let response = request.send().await.map_err(network_error)?;
        if !response.status().is_success() {
            return Err(parse_error(response).await);
        }
        let user: User = response.json::<User>().await.map_err(|e| CoreError::Decode(e.to_string()))?;
        if let Some(mut session) = self.session() {
            session.user = user.clone();
            self.set_session(Some(session));
        }
        Ok(user)
    }

    pub async fn upload(&self, path: &Path, filename: &str, mime: &str, meta: &UploadMeta) -> Result<Attachment, CoreError> {
        let file_meta = tokio::fs::metadata(path).await?;
        let length = file_meta.len();
        if length == 0 { return Err(CoreError::BadRequest("That file is empty".into())); }
        if length > MAX_UPLOAD_BYTES { return Err(CoreError::BadRequest("Files are limited to 2 GB".into())); }
        let token = self.require_session()?.access_token;

        // Large uploads must not travel through the small API-host request
        // proxy. The API issues a short-lived ticket for the public Oracle
        // gateway, which accepts files up to 2 GB.
        if let Ok(ticket) = self
            .request::<UploadTicket>(Method::POST, "/v1/media/upload-token", Some(json!({})))
            .await
        {
            if let Ok(url) = Url::parse(&ticket.url) {
                if !ticket.id.is_empty() {
                    // The direct path is fastest, but a phone on a network that
                    // cannot reach the media host must still be able to send:
                    // retry once, then fall back to the API-host upload.
                    let mut last: Option<CoreError> = None;
                    for _ in 0..2 {
                        match self
                            .upload_direct(&url, &ticket.id, path, filename, mime, length, &token, meta)
                            .await
                        {
                            Ok(attachment) => return Ok(attachment),
                            Err(CoreError::Network(_)) => continue,
                            // A stale upload ticket (401/403/404) or an edge
                            // body limit (413) must fall back to the normal
                            // API upload instead of failing the attachment.
                            Err(CoreError::Api { status: 401 | 403 | 404 | 413 | 502 | 503 | 504, .. }) => continue,
                            Err(error) => return Err(error),
                        }
                    }
                    let _ = last.take();
                }
            }
        }
        let mut targets = Vec::new();
        targets.push(self.url("/v1/media")?);

        let mut last_error: Option<CoreError> = None;
        for (index, target) in targets.iter().enumerate() {
            let file = tokio::fs::File::open(path).await?;
            let stream = ReaderStream::new(file);
            let part = multipart::Part::stream_with_length(reqwest::Body::wrap_stream(stream), length)
                .file_name(filename.to_string())
                .mime_str(mime)
                .map_err(|_| CoreError::BadRequest("Unsupported file type".into()))?;
            let form = multipart::Form::new().part("file", part);
            let request = self.client.post(target.clone())
                .timeout(UPLOAD_TIMEOUT)
                .bearer_auth(&token)
                .multipart(form);
            match request.send().await {
                Ok(response) => {
                    if response.status().is_success() {
                        return response.json::<Attachment>().await.map_err(|e| CoreError::Decode(e.to_string()));
                    }
                    let status = response.status();
                    if index + 1 < targets.len() && status.is_server_error() {
                        last_error = Some(parse_error(response).await);
                        continue;
                    }
                    return Err(parse_error(response).await);
                }
                Err(error) => {
                    last_error = Some(network_error(error));
                    if index + 1 < targets.len() { continue; }
                }
            }
        }
        Err(last_error.unwrap_or_else(|| CoreError::Network("Upload failed".into())))
    }

    async fn upload_direct(
        &self,
        url: &Url,
        attachment_id: &str,
        path: &Path,
        filename: &str,
        mime: &str,
        length: u64,
        token: &str,
        meta: &UploadMeta,
    ) -> Result<Attachment, CoreError> {
        let file = tokio::fs::File::open(path).await?;
        let encoded_name = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(filename.as_bytes());
        let request = self.client.post(url.clone())
            .timeout(UPLOAD_TIMEOUT)
            .bearer_auth(token)
            .header("x-veil-filename-b64", encoded_name)
            .header("x-veil-mime", mime)
            .header("x-veil-attachment-id", attachment_id)
            .header("content-length", length.to_string())
            .body(reqwest::Body::wrap_stream(ReaderStream::new(file)));
        let response = request.send().await.map_err(network_error)?;
        if !response.status().is_success() {
            return Err(parse_error(response).await);
        }
        let uploaded: GatewayUpload = response.json().await.map_err(|e| CoreError::Decode(e.to_string()))?;
        self.request(
            Method::POST,
            "/v1/media/complete",
            Some(json!({
                "id": attachment_id,
                "botId": uploaded.bot_id,
                "messageId": uploaded.message_id,
                "filename": filename,
                "mime": mime,
                "bytes": length,
                "width": meta.width,
                "height": meta.height,
                "durationMs": meta.duration_ms,
            })),
        ).await
    }

    pub async fn download(&self, attachment: &Attachment) -> Result<String, CoreError> {
        tokio::fs::create_dir_all(&self.media_dir).await?;
        let name = format!("{}-{}", attachment.id, safe_filename(&attachment.filename));
        let target = self.media_dir.join(name);
        if let Ok(meta) = tokio::fs::metadata(&target).await {
            if meta.len() > 0 {
                // Cache eviction is oldest-file-first, so refresh the mtime on a
                // hit. Skip repeated writes when the file was used recently.
                let stale = meta.modified().ok().and_then(|mtime| mtime.elapsed().ok()).map(|age| age > Duration::from_secs(3600)).unwrap_or(true);
                if stale {
                    let path = target.clone();
                    let _ = tokio::task::spawn_blocking(move || {
                        if let Ok(file) = std::fs::OpenOptions::new().write(true).open(&path) {
                            let _ = file.set_modified(SystemTime::now());
                        }
                    }).await;
                }
                return Ok(target.to_string_lossy().to_string());
            }
            let _ = tokio::fs::remove_file(&target).await;
        }
        let url = if attachment.url.starts_with("http://") || attachment.url.starts_with("https://") {
            Url::parse(&attachment.url).map_err(|_| CoreError::BadRequest("Media link is invalid".into()))?
        } else {
            self.url(&attachment.url)?
        };
        let mut attempt = 0;
        loop {
            attempt += 1;
            let token = self.require_session()?.access_token;
            let response = self.client.get(url.clone())
                .timeout(DOWNLOAD_TIMEOUT)
                .bearer_auth(token)
                .send()
                .await
                .map_err(network_error)?;
            if response.status() == StatusCode::UNAUTHORIZED && attempt == 1 && self.refresh().await { continue; }
            if !response.status().is_success() { return Err(parse_error(response).await); }
            let temp = target.with_extension("part");
            let mut file = tokio::fs::File::create(&temp).await?;
            let mut stream = response.bytes_stream();
            while let Some(chunk) = stream.next().await {
                let chunk = chunk.map_err(|e| CoreError::Network(e.to_string()))?;
                file.write_all(&chunk).await?;
            }
            file.flush().await?;
            drop(file);
            tokio::fs::rename(&temp, &target).await?;
            trim_media_cache(&self.media_dir).await;
            return Ok(target.to_string_lossy().to_string());
        }
    }

    async fn public_request<T: DeserializeOwned>(&self, method: Method, path: &str, body: Option<Value>) -> Result<T, CoreError> {
        let mut request = self.client.request(method, self.url(path)?);
        if let Some(body) = body { request = request.json(&body); }
        let response = request.send().await.map_err(network_error)?;
        if !response.status().is_success() { return Err(parse_error(response).await); }
        response.json::<T>().await.map_err(|e| CoreError::Decode(e.to_string()))
    }

    async fn request<T: DeserializeOwned>(&self, method: Method, path: &str, body: Option<Value>) -> Result<T, CoreError> {
        let mut attempt = 0;
        loop {
            attempt += 1;
            let session = self.require_session()?;
            let mut request = self.client.request(method.clone(), self.url(path)?)
                .bearer_auth(&session.access_token);
            if let Some(body) = &body { request = request.json(body); }
            let response = request.send().await.map_err(network_error)?;
            if response.status() == StatusCode::UNAUTHORIZED && attempt == 1 && self.refresh().await { continue; }
            // A rolling API restart briefly returns 502/503 from the edge proxy.
            // GETs are safe to retry once; POSTs are not (they could duplicate a message).
            if method == Method::GET && attempt == 1
                && matches!(response.status(), StatusCode::BAD_GATEWAY | StatusCode::SERVICE_UNAVAILABLE | StatusCode::GATEWAY_TIMEOUT) {
                tokio::time::sleep(Duration::from_millis(350)).await;
                continue;
            }
            if !response.status().is_success() { return Err(parse_error(response).await); }
            return response.json::<T>().await.map_err(|e| CoreError::Decode(e.to_string()));
        }
    }

    pub async fn refresh(&self) -> bool {
        let before = match self.require_session() { Ok(session) => session.access_token, Err(_) => return false };
        let _guard = self.refresh_lock.lock().await;
        let current = match self.require_session() { Ok(value) => value, Err(_) => return false };
        if current.access_token != before { return true; }
        let url = match self.url("/v1/auth/refresh") {
            Ok(value) => value,
            Err(_) => return false,
        };
        let body = json!({ "refreshToken": current.refresh_token, "deviceId": current.device_id });
        for attempt in 0..4u32 {
            if attempt > 0 {
                tokio::time::sleep(Duration::from_millis(400 * (1 << (attempt - 1)) as u64)).await;
            }
            let response = match self.client.post(url.clone()).json(&body).send().await {
                Ok(value) => value,
                // A dropped connection says nothing about the session. Keep it
                // and let the next attempt (or the caller) try again.
                Err(_) => continue,
            };
            let status = response.status();
            if status == StatusCode::OK {
                return match response.json::<AuthTokens>().await {
                    Ok(tokens) => {
                        let next = Session {
                            base_url: current.base_url,
                            access_token: tokens.access_token,
                            refresh_token: tokens.refresh_token,
                            device_id: tokens.device_id,
                            user: tokens.user,
                        };
                        self.set_session(Some(next.clone()));
                        if let Ok(value) = serde_json::to_value(&next) { self.emit("session.updated", value); }
                        true
                    }
                    Err(_) => false,
                };
            }
            if status == StatusCode::UNAUTHORIZED || status == StatusCode::FORBIDDEN {
                // Another task may have refreshed while this call waited for the
                // lock; only sign out when the server rejects the token we hold.
                if let Ok(latest) = self.require_session() {
                    if latest.access_token != current.access_token { return true; }
                }
                self.set_session(None);
                self.emit("session.expired", json!({}));
                return false;
            }
            // 5xx, 429, edge errors: the session is still valid, the server is
            // just busy or restarting. Never sign the user out for these.
        }
        false
    }

}

fn network_error(error: reqwest::Error) -> CoreError {
    if error.is_timeout() {
        CoreError::Network("The server took too long to answer. Check your connection.".into())
    } else if error.is_connect() {
        CoreError::Network("Cannot reach the server. Check the address and your connection.".into())
    } else {
        CoreError::Network(error.to_string())
    }
}

async fn parse_error(response: reqwest::Response) -> CoreError {
    let status = response.status().as_u16();
    let payload = response.text().await.unwrap_or_default();
    if let Ok(body) = serde_json::from_str::<ApiErrorBody>(&payload) {
        return CoreError::Api { status, code: body.error.code, message: body.error.message };
    }
    CoreError::Api { status, code: format!("http_{status}"), message: format!("Request failed ({status})") }
}

fn safe_filename(name: &str) -> String {
    let sanitized: String = name.chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '.' || c == '-' || c == '_' { c } else { '_' })
        .collect();
    if sanitized.is_empty() { "media".into() } else { sanitized }
}


/// Keep the persistent media cache bounded. This is deliberately best-effort:
/// a cache cleanup failure must never fail a successful download.
async fn trim_media_cache(dir: &Path) {
    let mut read = match tokio::fs::read_dir(dir).await {
        Ok(value) => value,
        Err(_) => return,
    };
    let mut total = 0u64;
    let mut entries = Vec::new();
    while let Ok(Some(entry)) = read.next_entry().await {
        let meta = match entry.metadata().await {
            Ok(value) if value.is_file() => value,
            _ => continue,
        };
        let path = entry.path();
        if path.extension().and_then(|value| value.to_str()) == Some("part") {
            continue;
        }
        total = total.saturating_add(meta.len());
        entries.push((meta.modified().unwrap_or(SystemTime::UNIX_EPOCH), meta.len(), path));
    }
    if total <= MEDIA_CACHE_BYTES {
        return;
    }
    entries.sort_by_key(|(modified, _, _)| *modified);
    // Leave some headroom so every download does not trigger another sweep.
    let target = MEDIA_CACHE_BYTES.saturating_mul(8) / 10;
    for (_, len, path) in entries {
        if total <= target {
            break;
        }
        if tokio::fs::remove_file(&path).await.is_ok() {
            total = total.saturating_sub(len);
        }
    }
}
