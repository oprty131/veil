use crate::api::EventSink;
use crate::{Core, EventGate};
use jni::objects::{GlobalRef, JClass, JObject, JString, JValue};
use jni::sys::{jlong, jstring};
use jni::{JNIEnv, JavaVM};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Arc;

struct AndroidHandle {
    core: Arc<Core>,
    gate: Arc<EventGate>,
}

struct AndroidSink {
    vm: JavaVM,
    callback: GlobalRef,
}

impl AndroidSink {
    fn emit(&self, event: &str, data: Value) {
        let payload = json!({ "event": event, "data": data }).to_string();
        let Ok(mut guard) = self.vm.attach_current_thread() else { return; };
        let env: &mut JNIEnv = &mut guard;
        let Ok(text) = env.new_string(payload) else { return; };
        let _ = env.call_method(
            self.callback.as_obj(),
            "onEvent",
            "(Ljava/lang/String;)V",
            &[JValue::Object(&text)],
        );
        if env.exception_check().unwrap_or(false) {
            let _ = env.exception_clear();
        }
    }
}

#[no_mangle]
pub extern "system" fn Java_app_veil_mobile_core_VeilCore_nativeCreate(
    mut env: JNIEnv,
    _class: JClass,
    app_dir: JString,
    callback: JObject,
) -> jlong {
    if app_dir.is_null() { return 0; }
    let dir: String = match env.get_string(&app_dir) {
        Ok(value) => value.into(),
        Err(_) => return 0,
    };
    if callback.is_null() { return 0; }
    let vm = match env.get_java_vm() { Ok(value) => value, Err(_) => return 0 };
    let callback = match env.new_global_ref(callback) { Ok(value) => value, Err(_) => return 0 };
    let sink_impl = Arc::new(AndroidSink { vm, callback });
    let gate = EventGate::new();
    let callback_gate = Arc::clone(&gate);
    let sink: EventSink = {
        let sink_impl = Arc::clone(&sink_impl);
        Arc::new(move |event: &str, data: Value| {
            callback_gate.call(|| sink_impl.emit(event, data));
        })
    };
    match Core::new(PathBuf::from(dir), sink) {
        // The Java layer holds one boxed handle; commands only borrow it.
        Ok(core) => Box::into_raw(Box::new(AndroidHandle { core, gate })) as jlong,
        Err(_) => 0,
    }
}

#[no_mangle]
pub extern "system" fn Java_app_veil_mobile_core_VeilCore_nativeCommand(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    request: JString,
) -> jstring {
    if handle == 0 || request.is_null() { return std::ptr::null_mut(); }
    let raw: String = match env.get_string(&request) {
        Ok(value) => value.into(),
        Err(_) => return std::ptr::null_mut(),
    };
    let handle = unsafe { &*(handle as *const AndroidHandle) };
    let output = crate::command(&handle.core, &raw);
    match env.new_string(output) {
        Ok(value) => value.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "system" fn Java_app_veil_mobile_core_VeilCore_nativeDestroy(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    if handle == 0 { return; }
    let handle = unsafe { Box::from_raw(handle as *mut AndroidHandle) };
    handle.core.stop_realtime();
    handle.gate.close();
    drop(handle);
}

