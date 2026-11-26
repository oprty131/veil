# Veil for Windows

Native WPF shell over the shared Rust core (`native/veil-core`). No Electron, React Native, or Tauri. WebView2 is embedded only for the Chromium WebRTC call surface.

## Prerequisites

- Windows 10 1809 or newer
- .NET 8 SDK
- Rust with the `x86_64-pc-windows-msvc` target and the Visual Studio C++ build tools

## Build the core

From PowerShell at the repository root:

```powershell
.\native\build-windows.ps1
```

This writes `veil_core.dll` to `apps/windows/Veil.Windows/native/`, where the WPF project copies it next to `Veil.exe`.

Use `-DebugBuild` for a debug core.

## Build the app

```powershell
dotnet build apps\windows\Veil.Windows\Veil.Windows.csproj -c Release
dotnet run --project apps\windows\Veil.Windows\Veil.Windows.csproj
```

## What is native

- WPF/XAML views, navigation, composition, and window chrome
- `Core/NativeCore.cs` P/Invoke bridge to `veil_core.dll`
- `Core/AppModel.cs` conversation state, uploads, search, archive status, and realtime events
- DPAPI-protected session storage in `%LocalAppData%\Veil`

The Rust core owns HTTP, auth refresh, WebSocket realtime, uploads/downloads, and the attachment cache.

## Default server

`https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech`. The sign-in screen does not ask people to configure a server.
