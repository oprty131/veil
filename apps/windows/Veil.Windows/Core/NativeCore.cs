using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Veil.Windows.Core;

public sealed class CoreException : Exception
{
    public CoreException(string code, string message) : base(message) => Code = code;
    public string Code { get; }
}

internal static class Native
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void EventCallback(IntPtr context, IntPtr json);

    [DllImport("veil_core", CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr veil_core_create(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string appDir,
        EventCallback callback,
        IntPtr context);

    [DllImport("veil_core", CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr veil_core_command(
        IntPtr core,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string request);

    [DllImport("veil_core", CallingConvention = CallingConvention.Cdecl)]
    internal static extern void veil_core_free_string(IntPtr value);

    [DllImport("veil_core", CallingConvention = CallingConvention.Cdecl)]
    internal static extern void veil_core_destroy(IntPtr core);
}

public sealed class NativeCore : IDisposable
{
    private readonly object _gate = new();
    private readonly Native.EventCallback _callback;
    private GCHandle _self;
    private IntPtr _handle;

    public NativeCore(string appDir)
    {
        _callback = OnNativeEvent;
        _self = GCHandle.Alloc(this);
        _handle = Native.veil_core_create(appDir, _callback, GCHandle.ToIntPtr(_self));
        if (_handle == IntPtr.Zero)
        {
            _self.Free();
            throw new InvalidOperationException("The Veil core could not start.");
        }
    }

    public event EventHandler<string>? EventReceived;

    public Task<T> SendAsync<T>(string command, object args)
    {
        return Task.Run(() => Send<T>(command, args));
    }

    public Task SendAsync(string command, object args)
    {
        return Task.Run(() => { Send<JsonElement>(command, args); });
    }

    private T Send<T>(string command, object args)
    {
        lock (_gate)
        {
            if (_handle == IntPtr.Zero) throw new ObjectDisposedException(nameof(NativeCore));
            var request = JsonSerializer.Serialize(new
            {
                id = Guid.NewGuid().ToString(),
                cmd = command,
                args,
            }, Json.Options);
            var pointer = Native.veil_core_command(_handle, request);
            if (pointer == IntPtr.Zero) throw new CoreException("core", "The native core did not respond.");
            string payload;
            try
            {
                payload = Marshal.PtrToStringUTF8(pointer) ?? "{}";
            }
            finally
            {
                Native.veil_core_free_string(pointer);
            }
            var response = JsonSerializer.Deserialize<CoreResponse>(payload, Json.Options)
                ?? throw new CoreException("core", "The native core returned an empty response.");
            if (!response.Ok)
            {
                throw new CoreException(
                    response.Error?.Code ?? "unknown",
                    response.Error?.Message ?? "Something went wrong.");
            }
            if (response.Data is null) return default!;
            return response.Data.Value.Deserialize<T>(Json.Options)!;
        }
    }

    private static void OnNativeEvent(IntPtr context, IntPtr json)
    {
        if (context == IntPtr.Zero || json == IntPtr.Zero) return;
        try
        {
            var target = GCHandle.FromIntPtr(context).Target as NativeCore;
            var payload = Marshal.PtrToStringUTF8(json);
            if (target is not null && payload is not null)
            {
                target.EventReceived?.Invoke(target, payload);
            }
        }
        catch
        {
            // A managed callback must never unwind across the Rust FFI boundary.
            // AppModel already queues events onto the UI dispatcher.
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_handle != IntPtr.Zero)
            {
                Native.veil_core_destroy(_handle);
                _handle = IntPtr.Zero;
            }
            if (_self.IsAllocated) _self.Free();
        }
        GC.SuppressFinalize(this);
    }

    // No finalizer: AppModel owns this object and disposes it on window close.
    // A finalizer could race the Rust callback thread while it is using _self.
}

internal sealed class CoreResponse
{
    [JsonPropertyName("id")] public string? Id { get; set; }
    [JsonPropertyName("ok")] public bool Ok { get; set; }
    [JsonPropertyName("data")] public JsonElement? Data { get; set; }
    [JsonPropertyName("error")] public CoreError? Error { get; set; }
}

internal sealed class CoreError
{
    [JsonPropertyName("code")] public string Code { get; set; } = "unknown";
    [JsonPropertyName("message")] public string Message { get; set; } = "Something went wrong.";
}

internal static class Json
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        WriteIndented = false,
    };
}
