using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Veil.Windows.Core;

public sealed class SessionStore
{
    private readonly string _directory;
    private readonly string _sessionPath;
    private readonly string _devicePath;
    private readonly string _serverPath;

    public SessionStore()
    {
        _directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Veil");
        Directory.CreateDirectory(_directory);
        _sessionPath = Path.Combine(_directory, "session.bin");
        _devicePath = Path.Combine(_directory, "device.json");
        _serverPath = Path.Combine(_directory, "server.txt");
    }

    public string CoreDirectory
    {
        get
        {
            var path = Path.Combine(_directory, "core");
            Directory.CreateDirectory(path);
            return path;
        }
    }

    public ServerSession? LoadSession()
    {
        try
        {
            if (!File.Exists(_sessionPath)) return null;
            var protectedBytes = Convert.FromBase64String(File.ReadAllText(_sessionPath, Encoding.UTF8));
            var bytes = ProtectedData.Unprotect(protectedBytes, null, DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<ServerSession>(Encoding.UTF8.GetString(bytes), Json.Options);
        }
        catch
        {
            return null;
        }
    }

    public void SaveSession(ServerSession? session)
    {
        if (session is null)
        {
            if (File.Exists(_sessionPath)) File.Delete(_sessionPath);
            return;
        }
        var bytes = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(session, Json.Options));
        var protectedBytes = ProtectedData.Protect(bytes, null, DataProtectionScope.CurrentUser);
        File.WriteAllText(_sessionPath, Convert.ToBase64String(protectedBytes), Encoding.UTF8);
    }

    public Device Device()
    {
        try
        {
            if (File.Exists(_devicePath))
            {
                var stored = JsonSerializer.Deserialize<Device>(File.ReadAllText(_devicePath), Json.Options);
                if (stored is not null && !string.IsNullOrWhiteSpace(stored.Id)) return stored;
            }
        }
        catch
        {
            // A corrupt identity is replaced below.
        }
        var device = new Device
        {
            Id = Guid.NewGuid().ToString(),
            Name = Environment.MachineName,
            Platform = "windows",
        };
        File.WriteAllText(_devicePath, JsonSerializer.Serialize(device, Json.Options), Encoding.UTF8);
        return device;
    }

    public void ClearSession() => SaveSession(null);

    public const string HostedServer = "https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech";

    public string LoadServerUrl()
    {
        try
        {
            var value = File.Exists(_serverPath) ? File.ReadAllText(_serverPath, Encoding.UTF8).Trim() : "";
            if (string.IsNullOrWhiteSpace(value) || value.Contains("localhost") || value.Contains("10.0.2.2"))
            {
                return HostedServer;
            }
            return value;
        }
        catch
        {
            return HostedServer;
        }
    }

    public void SaveServerUrl(string value)
    {
        try { File.WriteAllText(_serverPath, value, Encoding.UTF8); }
        catch { /* best effort */ }
    }
}
