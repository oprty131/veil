mod api;
mod error;
mod models;
mod realtime;

#[cfg(target_os = "android")]
mod android;

pub use api::{Api, EventSink};
pub use error::{CoreError, ErrorPayload};
pub use models::*;

use realtime::RealtimeHandle;
use serde::Deserialize;
use serde::de::DeserializeOwned;
use serde_json::{json, Value};
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_void};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use tokio::runtime::Runtime;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct UploadItem {
    path: String,
    filename: String,
    mime: String,
    kind: String,
    #[serde(default)]
    width: Option<i64>,
    #[serde(default)]
    height: Option<i64>,
    #[serde(default)]
    duration_ms: Option<i64>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct UploadManyArgs {
    conversation_id: String,
    client_id: String,
    #[serde(default)]
    caption: Option<String>,
    #[serde(default)]
    reply_to: Option<String>,
    #[serde(default)]
    upload_id: Option<String>,
    #[serde(default)]
    reply_attachment_id: Option<String>,
    attachments: Vec<UploadItem>,
}

#[derive(Debug, Deserialize)]
struct Request {
    #[serde(default)]
    id: Option<String>,
    cmd: String,
    #[serde(default)]
    args: Value,
}

#[derive(Debug, serde::Serialize)]
struct Response {
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<String>,
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    data: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<ErrorPayload>,
}

impl Response {
    fn ok(id: Option<String>, data: Value) -> Self {
        Self { id, ok: true, data: Some(data), error: None }
    }
    fn fail(id: Option<String>, error: ErrorPayload) -> Self {
        Self { id, ok: false, data: None, error: Some(error) }
    }
}

/// Serializes event delivery against core shutdown.
///
/// A platform may free its callback context (a `GCHandle`, JNI global ref, or
/// Swift box) as soon as `veil_core_destroy` returns. Closing the gate waits
/// for any in-flight callback and makes every later callback a no-op.
pub(crate) struct EventGate {
    active: RwLock<bool>,
}

impl EventGate {
    pub(crate) fn new() -> Arc<Self> {
        Arc::new(Self { active: RwLock::new(true) })
    }

    pub(crate) fn call<F: FnOnce()>(&self, callback: F) {
        let active = self.active.read().unwrap_or_else(|poison| poison.into_inner());
        if *active {
            callback();
        }
    }

    pub(crate) fn close(&self) {
        let mut active = self.active.write().unwrap_or_else(|poison| poison.into_inner());
        *active = false;
    }
}

pub struct Core {
    runtime: Option<Runtime>,
    api: Api,
    realtime: Mutex<Option<RealtimeHandle>>,
    uploads: Mutex<std::collections::HashMap<String, Arc<AtomicBool>>>,
}

impl Core {
    pub fn new(app_dir: PathBuf, sink: EventSink) -> Result<Arc<Self>, CoreError> {
        std::fs::create_dir_all(app_dir.join("media"))?;
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .map_err(|e| CoreError::Io(e.to_string()))?;
        let api = Api::new(app_dir.join("media"), sink);
        Ok(Arc::new(Self {
            runtime: Some(runtime),
            api,
            realtime: Mutex::new(None),
            uploads: Mutex::new(std::collections::HashMap::new()),
        }))
    }

    fn emit(&self, event: &str, data: Value) {
        self.api.emit(event, data);
    }

    fn stop_realtime(&self) {
        if let Some(handle) = self.realtime.lock().unwrap().take() {
            handle.stop();
        }
    }

    fn start_realtime(self: &Arc<Self>) {
        self.stop_realtime();
        let stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
        let core = Arc::clone(self);
        let flag = Arc::clone(&stop);
        let (sender, receiver) = tokio::sync::mpsc::unbounded_channel::<String>();
        let task = self.runtime.as_ref().unwrap().spawn(async move { realtime::run(core, flag, receiver).await });
        *self.realtime.lock().unwrap() = Some(RealtimeHandle { stop, task, sender });
    }

    fn spawn_upload_many(self: &Arc<Self>, args: UploadManyArgs, upload_id: String) {
        let cancel = Arc::new(AtomicBool::new(false));
        self.uploads.lock().unwrap().insert(upload_id.clone(), Arc::clone(&cancel));
        let core = Arc::clone(self);
        let task_id = upload_id.clone();
        self.runtime.as_ref().unwrap().spawn(async move {
            let result = core.upload_many(args, Arc::clone(&cancel)).await;
            core.uploads.lock().unwrap().remove(&task_id);
            match result {
                Ok(message) => core.emit(
                    "upload.finished",
                    json!({ "uploadId": task_id, "message": message }),
                ),
                Err(CoreError::Cancelled) => core.emit(
                    "upload.cancelled",
                    json!({ "uploadId": task_id }),
                ),
                Err(error) => core.emit(
                    "upload.failed",
                    json!({ "uploadId": task_id, "error": error.payload() }),
                ),
            }
        });
    }

    fn spawn_single_upload(
        self: &Arc<Self>,
        path: String,
        filename: String,
        mime: String,
        upload_id: String,
        meta: UploadMeta,
    ) {
        use std::time::Duration;
        let cancel = Arc::new(AtomicBool::new(false));
        self.uploads.lock().unwrap().insert(upload_id.clone(), Arc::clone(&cancel));
        let core = Arc::clone(self);
        let id = upload_id.clone();
        self.runtime.as_ref().unwrap().spawn(async move {
            let mut upload = Box::pin(core.api.upload(
                std::path::Path::new(&path),
                &filename,
                &mime,
                &meta,
            ));
            let result = loop {
                tokio::select! {
                    value = &mut upload => break value,
                    _ = tokio::time::sleep(Duration::from_millis(150)) => {
                        if cancel.load(Ordering::SeqCst) {
                            break Err(CoreError::Cancelled);
                        }
                    }
                }
            };
            core.uploads.lock().unwrap().remove(&id);
            match result {
                Ok(attachment) => core.emit(
                    "attachment.uploaded",
                    json!({ "uploadId": id, "attachment": attachment }),
                ),
                Err(CoreError::Cancelled) => core.emit(
                    "attachment.cancelled",
                    json!({ "uploadId": id }),
                ),
                Err(error) => core.emit(
                    "attachment.failed",
                    json!({ "uploadId": id, "error": error.payload() }),
                ),
            }
        });
    }

    async fn upload_many(&self, args: UploadManyArgs, cancel: Arc<AtomicBool>) -> Result<Message, CoreError> {
        use std::time::Duration;
        let total = args.attachments.len();
        let mut ids = Vec::with_capacity(total);
        let mut kind: Option<String> = None;
        let mut mixed = false;
        for (index, item) in args.attachments.iter().enumerate() {
            if cancel.load(Ordering::SeqCst) {
                return Err(CoreError::Cancelled);
            }
            let meta = UploadMeta {
                width: item.width,
                height: item.height,
                duration_ms: item.duration_ms,
            };
            let mut upload = Box::pin(self.api.upload(
                std::path::Path::new(&item.path),
                &item.filename,
                &item.mime,
                &meta,
            ));
            // Poll the cancel flag while the request is in flight. Dropping the
            // future aborts the HTTP body, which is what the X button promises.
            let attachment = loop {
                tokio::select! {
                    result = &mut upload => break result?,
                    _ = tokio::time::sleep(Duration::from_millis(150)) => {
                        if cancel.load(Ordering::SeqCst) {
                            return Err(CoreError::Cancelled);
                        }
                    }
                }
            };
            ids.push(attachment.id);
            match &kind {
                None => kind = Some(item.kind.clone()),
                Some(first) if *first != item.kind => mixed = true,
                _ => {}
            }
            self.emit(
                "upload.progress",
                json!({
                    "uploadId": args.upload_id.clone().unwrap_or_default(),
                    "completed": index + 1,
                    "total": total,
                }),
            );
        }
        if cancel.load(Ordering::SeqCst) {
            return Err(CoreError::Cancelled);
        }
        let payload = SendPayload {
            client_id: args.client_id,
            conversation_id: args.conversation_id,
            kind: if mixed { "file".into() } else { kind.unwrap_or_else(|| "file".into()) },
            body: MessageBody {
                caption: args.caption,
                attachment_ids: Some(ids),
                reply_attachment_id: args.reply_attachment_id,
                ..Default::default()
            },
            reply_to: args.reply_to,
        };
        self.api.send(payload).await
    }

    fn dispatch(self: &Arc<Self>, request: Request) -> impl std::future::Future<Output = Result<Value, CoreError>> + '_ {
        let cmd = request.cmd;
        let args = request.args;
        async move {
            match cmd.as_str() {
                "auth.login" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { base_url: String, username: String, password: String, device: Device }
                    let args: Args = parse(args)?;
                    let session = self.api.login(&args.base_url, &args.username, &args.password, args.device).await?;
                    let conversations = self.api.conversations().await?;
                    self.start_realtime();
                    self.emit("session.updated", serde_json::to_value(&session).unwrap_or(Value::Null));
                    Ok(serde_json::to_value(AuthResult { session, conversations })?)
                }
                "auth.register" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { base_url: String, username: String, password: String, display_name: String, device: Device }
                    let args: Args = parse(args)?;
                    let session = self.api.register(&args.base_url, &args.username, &args.password, &args.display_name, args.device).await?;
                    let conversations = self.api.conversations().await?;
                    self.start_realtime();
                    self.emit("session.updated", serde_json::to_value(&session).unwrap_or(Value::Null));
                    Ok(serde_json::to_value(AuthResult { session, conversations })?)
                }
                "auth.restore" => {
                    #[derive(Deserialize)]
                    struct Args { session: Session }
                    let args: Args = parse(args)?;
                    let session = self.api.restore(args.session).await?;
                    let conversations = self.api.conversations().await?;
                    self.start_realtime();
                    self.emit("session.updated", serde_json::to_value(&session).unwrap_or(Value::Null));
                    Ok(serde_json::to_value(AuthResult { session, conversations })?)
                }
                "auth.logout" => {
                    self.stop_realtime();
                    self.api.logout().await;
                    Ok(json!({ "ok": true }))
                }
                "chat.list" => {
                    let conversations = self.api.conversations().await?;
                    Ok(serde_json::to_value(conversations)?)
                }
                "chat.open" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { conversation_id: String, #[serde(default)] before: Option<String>, #[serde(default = "default_limit")] limit: i64 }
                    let args: Args = parse(args)?;
                    // Fetch the page and the conversation together; opening a
                    // chat used to wait for two serial round trips.
                    let (page, conversation) = tokio::join!(
                        self.api.messages(&args.conversation_id, args.before.as_deref(), args.limit),
                        self.api.conversation(&args.conversation_id),
                    );
                    let page = page?;
                    Ok(serde_json::to_value(OpenResult {
                        conversation: conversation.ok(),
                        messages: page.messages,
                        has_more: page.has_more,
                    })?)
                }
                "chat.older" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { conversation_id: String, before: String, #[serde(default = "default_limit")] limit: i64 }
                    let args: Args = parse(args)?;
                    let page = self.api.messages(&args.conversation_id, Some(&args.before), args.limit).await?;
                    Ok(serde_json::to_value(page)?)
                }
                "message.send" => {
                    let payload: SendPayload = parse(args)?;
                    let message = self.api.send(payload).await?;
                    Ok(serde_json::to_value(message)?)
                }
                "message.upload" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args {
                        conversation_id: String,
                        path: String,
                        filename: String,
                        mime: String,
                        kind: String,
                        #[serde(default)] caption: Option<String>,
                        client_id: String,
                    }
                    let args: Args = parse(args)?;
                    let no_meta = UploadMeta::default();
                    let attachment = self.api.upload(
                        std::path::Path::new(&args.path),
                        &args.filename,
                        &args.mime,
                        &no_meta,
                    ).await?;
                    let payload = SendPayload {
                        client_id: args.client_id,
                        conversation_id: args.conversation_id,
                        kind: args.kind,
                        body: MessageBody { caption: args.caption, attachment_ids: Some(vec![attachment.id]), ..Default::default() },
                        reply_to: None,
                    };
                    let message = self.api.send(payload).await?;
                    Ok(serde_json::to_value(message)?)
                }
                "message.uploadMany" => {
                    let args: UploadManyArgs = parse(args)?;
                    if args.attachments.is_empty() {
                        return Err(CoreError::BadRequest("No attachments".into()));
                    }
                    match args.upload_id.clone() {
                        Some(upload_id) => {
                            // The composer shows the message immediately and
                            // watches for progress events, so the upload must
                            // not block the command channel.
                            self.spawn_upload_many(args, upload_id.clone());
                            Ok(json!({ "uploadId": upload_id, "started": true }))
                        }
                        None => {
                            let message = self
                                .upload_many(args, Arc::new(AtomicBool::new(false)))
                                .await?;
                            Ok(serde_json::to_value(message)?)
                        }
                    }
                }
                "embed.resolve" => {
                    #[derive(Deserialize)]
                    struct Args { url: String }
                    let args: Args = parse(args)?;
                    Ok(self.api.resolve_embed(&args.url).await?)
                }
                "message.uploadOne" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args {
                        path: String,
                        filename: String,
                        mime: String,
                        kind: String,
                        upload_id: String,
                        #[serde(default)] width: Option<i64>,
                        #[serde(default)] height: Option<i64>,
                        #[serde(default)] duration_ms: Option<i64>,
                    }
                    let args: Args = parse(args)?;
                    let meta = UploadMeta { width: args.width, height: args.height, duration_ms: args.duration_ms };
                    self.spawn_single_upload(args.path, args.filename, args.mime, args.upload_id.clone(), meta);
                    Ok(json!({ "uploadId": args.upload_id, "started": true }))
                }
                "message.edit" => {
                    #[derive(Deserialize)]
                    struct Args { id: String, text: String }
                    let args: Args = parse(args)?;
                    let message = self.api.edit_message(&args.id, &args.text).await?;
                    Ok(serde_json::to_value(message)?)
                }
                "message.cancelUpload" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { upload_id: String }
                    let args: Args = parse(args)?;
                    let flag = self.uploads.lock().unwrap().get(&args.upload_id).cloned();
                    if let Some(flag) = flag {
                        flag.store(true, Ordering::SeqCst);
                        Ok(json!({ "ok": true }))
                    } else {
                        Ok(json!({ "ok": false }))
                    }
                }
                "chat.read" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { conversation_id: String, up_to_seq: String }
                    let args: Args = parse(args)?;
                    self.api.mark_read(&args.conversation_id, &args.up_to_seq).await?;
                    Ok(json!({ "ok": true }))
                }
                "chat.typing" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { conversation_id: String }
                    let args: Args = parse(args)?;
                    self.api.typing(&args.conversation_id).await?;
                    Ok(json!({ "ok": true }))
                }
                "search.messages" => {
                    #[derive(Deserialize)]
                    struct Args { query: String }
                    let args: Args = parse(args)?;
                    Ok(self.api.search_messages(&args.query).await?)
                }
                "users.search" => {
                    #[derive(Deserialize)]
                    struct Args { query: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.users(&args.query).await?)?)
                }
                "chat.createDirect" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { user_id: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.create_direct(&args.user_id).await?)?)
                }
                "message.delete" => {
                    #[derive(Deserialize)]
                    struct Args { id: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.delete_message(&args.id).await?)?)
                }
                "media.download" => {
                    let attachment: Attachment = parse(args)?;
                    let path = self.api.download(&attachment).await?;
                    Ok(json!({ "path": path }))
                }
                "profile.update" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args {
                        #[serde(default)] display_name: Option<String>,
                        #[serde(default)] username: Option<String>,
                    }
                    let args: Args = parse(args)?;
                    let user = self.api.update_profile(args.display_name.as_deref(), args.username.as_deref()).await?;
                    Ok(serde_json::to_value(user)?)
                }
                "profile.password" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { old_password: String, new_password: String }
                    let args: Args = parse(args)?;
                    self.api.change_password(&args.old_password, &args.new_password).await?;
                    Ok(serde_json::json!({ "ok": true }))
                }
                "push.register" => {
                    #[derive(Deserialize)]
                    struct Args {
                        token: String,
                        #[serde(default = "default_platform")]
                        platform: String,
                    }
                    let args: Args = parse(args)?;
                    self.api.register_push_token(&args.token, &args.platform).await?;
                    Ok(serde_json::json!({ "ok": true }))
                }
                "profile.avatar" => {
                    #[derive(Deserialize)]
                    struct Args { path: String, filename: String, mime: String }
                    let args: Args = parse(args)?;
                    let user = self.api.upload_avatar(std::path::Path::new(&args.path), &args.filename, &args.mime).await?;
                    Ok(serde_json::to_value(user)?)
                }
                "call.start" => {
                    #[derive(Deserialize)]
                    #[serde(rename_all = "camelCase")]
                    struct Args { conversation_id: String, #[serde(default = "default_call_mode")] mode: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.start_call(&args.conversation_id, &args.mode).await?)?)
                }
                "call.get" => {
                    #[derive(Deserialize)]
                    struct Args { id: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.get_call(&args.id).await?)?)
                }
                "call.rejoin" => {
                    #[derive(Deserialize)]
                    struct Args { id: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.rejoin_call(&args.id).await?)?)
                }
                "call.accept" | "call.reject" | "call.end" | "call.leave" => {
                    #[derive(Deserialize)]
                    struct Args { id: String }
                    let args: Args = parse(args)?;
                    let action = cmd.trim_start_matches("call.");
                    Ok(serde_json::to_value(self.api.call_action(&args.id, action).await?)?)
                }
                "call.active" => {
                    Ok(serde_json::to_value(self.api.active_calls().await?)?)
                }
                "call.presence" => {
                    Ok(serde_json::to_value(self.api.peer_call_presence().await?)?)
                }
                "call.token" => {
                    #[derive(Deserialize)]
                    struct Args { id: String }
                    let args: Args = parse(args)?;
                    Ok(serde_json::to_value(self.api.call_token(&args.id).await?)?)
                }
                "call.screenSession" => {
                    #[derive(Deserialize)]
                    struct Args { id: String }
                    let args: Args = parse(args)?;
                    Ok(self.api.create_screen_session(&args.id).await?)
                }
                "call.ice" => Ok(serde_json::to_value(self.api.call_ice().await?)?),
                "archive.status" => {
                    Ok(serde_json::to_value(self.api.archive_status().await?)?)
                }
                "realtime.connect" => {
                    self.start_realtime();
                    Ok(json!({ "ok": true }))
                }
                "realtime.disconnect" => {
                    self.stop_realtime();
                    Ok(json!({ "ok": true }))
                }
                "realtime.send" => {
                    #[derive(Deserialize)]
                    struct Args { frame: Value }
                    let args: Args = parse(args)?;
                    if !args.frame.is_object() {
                        return Err(CoreError::BadRequest("frame must be a JSON object".into()));
                    }
                    let sent = self
                        .realtime
                        .lock()
                        .unwrap_or_else(|poison| poison.into_inner())
                        .as_ref()
                        .map(|handle| handle.send(args.frame.to_string()))
                        .unwrap_or(false);
                    Ok(json!({ "ok": sent }))
                }
                "app.ping" => Ok(json!({ "ok": true, "core": env!("CARGO_PKG_VERSION") })),
                other => Err(CoreError::BadRequest(format!("Unknown command: {other}"))),
            }
        }
    }
}

fn default_limit() -> i64 { 50 }
fn default_platform() -> String {
    "unknown".to_string()
}

fn default_call_mode() -> String { "audio".into() }

fn parse<T: DeserializeOwned>(value: Value) -> Result<T, CoreError> {
    serde_json::from_value(value).map_err(|e| CoreError::BadRequest(e.to_string()))
}

impl Drop for Core {
    fn drop(&mut self) {
        if let Some(runtime) = self.runtime.take() {
            runtime.shutdown_background();
        }
    }
}

pub fn command(core: &Arc<Core>, raw: &str) -> String {
    let request: Request = match serde_json::from_str(raw) {
        Ok(value) => value,
        Err(error) => return serde_json::to_string(&Response::fail(None, ErrorPayload { code: "bad_request".into(), message: error.to_string() })).unwrap_or_else(|_| "{}".into()),
    };
    let id = request.id.clone();
    let result = core.runtime.as_ref().unwrap().block_on(core.dispatch(request));
    let response = match result {
        Ok(data) => Response::ok(id, data),
        Err(error) => Response::fail(id, error.payload()),
    };
    serde_json::to_string(&response).unwrap_or_else(|_| "{}".into())
}

pub type CEvent = extern "C" fn(*mut c_void, *const c_char);

struct CHandle {
    core: Arc<Core>,
    gate: Arc<EventGate>,
}

#[no_mangle]
pub unsafe extern "C" fn veil_core_create(app_dir: *const c_char, callback: Option<CEvent>, context: *mut c_void) -> *mut c_void {
    if app_dir.is_null() { return std::ptr::null_mut(); }
    let dir = match CStr::from_ptr(app_dir).to_str() {
        Ok(value) => PathBuf::from(value),
        Err(_) => return std::ptr::null_mut(),
    };
    let ctx = context as usize;
    let gate = EventGate::new();
    let callback_gate = Arc::clone(&gate);
    let sink: EventSink = Arc::new(move |event: &str, data: Value| {
        callback_gate.call(|| {
            if let Some(callback) = callback {
                let payload = json!({ "event": event, "data": data }).to_string();
                if let Ok(text) = CString::new(payload) {
                    callback(ctx as *mut c_void, text.as_ptr());
                }
            }
        });
    });
    match Core::new(dir, sink) {
        // Keep one owning Arc inside a boxed handle. Commands borrow it instead of
        // reconstructing an Arc from the raw pointer, which would corrupt the
        // refcount when two platform threads call in at the same time.
        Ok(core) => Box::into_raw(Box::new(CHandle { core, gate })) as *mut c_void,
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn veil_core_command(core: *mut c_void, raw: *const c_char) -> *mut c_char {
    if core.is_null() || raw.is_null() { return std::ptr::null_mut(); }
    let raw = match CStr::from_ptr(raw).to_str() {
        Ok(value) => value,
        Err(_) => return std::ptr::null_mut(),
    };
    let handle = &*(core as *const CHandle);
    let output = command(&handle.core, raw);
    match CString::new(output) {
        Ok(value) => value.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn veil_core_free_string(value: *mut c_char) {
    if !value.is_null() {
        drop(CString::from_raw(value));
    }
}

#[no_mangle]
pub unsafe extern "C" fn veil_core_destroy(core: *mut c_void) {
    if core.is_null() { return; }
    let handle = Box::from_raw(core as *mut CHandle);
    handle.core.stop_realtime();
    // Block until the callback currently holding the gate returns, then suppress
    // every later event before the platform frees its context.
    handle.gate.close();
    drop(handle);
}
