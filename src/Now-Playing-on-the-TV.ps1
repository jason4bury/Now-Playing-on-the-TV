<#
.SYNOPSIS
    Now Playing on the TV - Show the song playing on your PC full screen on your TV, through a Chromecast.

.DESCRIPTION
    Reads the song playing on this PC from Windows' own media controls (the same ones the volume
    pop-up shows: title, artist, album, cover, how far through it is and which app is playing it)
    and shows it full screen on a TV with a Chromecast. The TV page changes by itself when the song does.

    How the TV gets the page: a small web server on this PC (port 8781 or the next free one) serves
    the page and the cover; the Chromecast opens it through DashCast, a free receiver app for showing
    web pages on a Chromecast. The page asks this PC what's playing once a second.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Now Playing on the TV v<version>\" release folders, their zips and
                                        "Now Playing on the TV.lnk", made by Build.cmd (no exe)
    Settings: %APPDATA%\Now Playing on the TV

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Now Playing on the TV v<version>".
$script:AppName     = 'Now Playing on the TV'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for showing the song playing on the PC on a Chromecast TV, with its sound or your own music files and music videos'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Now-Playing-on-the-TV'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Now-Playing-on-the-TV'   # taskbar ID; the shortcut made by New-NowPlayingOnTheTVShortcut.ps1 uses the same one

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades, and the TV page's colours, are worked out from it.
# tools\Make-Icon.ps1 -Colour draws the icon to match.
$script:AccentColour = '#0E7490'   # Deep cyan (white text on it: 5.4:1)
$script:FillColour   = '#0E7490'

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Now Playing on the TV v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). NPTV_DATA_DIR overrides it (for tests). #>
    if ($env:NPTV_DATA_DIR) { return $env:NPTV_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

#region CORE
# ---------------------------------------------------------------------------
#  Showing it on a Chromecast: a small web server on this PC that the TV loads
#  (the page, what's playing and the cover), and a Chromecast client that tells
#  the TV to open it through the DashCast receiver app. The approach (and the
#  DashCast start-up fix: wait until DashCast lists its namespace) is the one
#  Quiz Maker uses for quiz night.
# ---------------------------------------------------------------------------
if (-not ('NowPlayingTV.CastServer' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;

namespace NowPlayingTV {
public static class CastServer {
    static System.Net.Sockets.TcpListener listener;
    static readonly object gate = new object();
    static byte[] cover = new byte[0];
    static string coverType = "image/jpeg";
    static string state = "{\"has\":false}";
    public static int Port;
    public static string Page = "";
    public static string LastError;
    /// <summary>When another device (the TV) last asked what's playing, as DateTime.UtcNow.Ticks; 0 = never.</summary>
    public static long LastRemoteAsk;
    /// <summary>What the TV page last said about its sound (the query of its last /state request), and when.
    /// LocalReport is the same from a page open on this PC (Preview in browser).</summary>
    public static string Report = "", LocalReport = "";
    public static long ReportAt;
    static string songPath;
    /// <summary>The music file or music video the TV plays now (My music files), served at /song.</summary>
    public static void SetSong(string path) { lock (gate) songPath = path; }

    public static bool Running { get { return listener != null; } }

    /// <summary>Starts listening on the first free port from the one given. Returns the port.</summary>
    public static int Start(int first) {
        if (listener != null) return Port;
        for (int p = first; p < first + 50; p++) {
            try {
                System.Net.Sockets.TcpListener l = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Any, p);
                l.Start();
                listener = l; Port = p;
                System.Threading.Thread t = new System.Threading.Thread(Loop);
                t.IsBackground = true; t.Start();
                return p;
            } catch (System.Net.Sockets.SocketException) { /* deliberate: that port is in use, so try the next one */ }
        }
        throw new InvalidOperationException("No free network port was found for the TV page.");
    }

    public static void Stop() {
        System.Net.Sockets.TcpListener l = listener;
        listener = null;
        if (l != null) try { l.Stop(); } catch { /* best effort: the TV page server may already be stopped */ }
    }

    public static void SetState(string json) { lock (gate) state = json; }
    public static void SetCover(byte[] b) {
        lock (gate) {
            cover = b ?? new byte[0];
            coverType = (cover.Length > 3 && cover[0] == 0x89 && cover[1] == 0x50) ? "image/png" : "image/jpeg";
        }
    }

    static void Loop() {
        while (true) {
            System.Net.Sockets.TcpListener l = listener;
            if (l == null) return;
            System.Net.Sockets.TcpClient c;
            try { c = l.AcceptTcpClient(); } catch { return; }
            System.Threading.ThreadPool.QueueUserWorkItem(o => { try { Serve((System.Net.Sockets.TcpClient)o); } catch (Exception e) { LastError = e.Message; } }, c);
        }
    }

    static void Serve(System.Net.Sockets.TcpClient c) {
        using (c) {
            c.ReceiveTimeout = 10000; c.SendTimeout = 30000; c.NoDelay = true;
            System.Net.Sockets.NetworkStream ns = c.GetStream();
            StringBuilder head = new StringBuilder();
            byte[] one = new byte[1];
            while (head.Length < 16384) {
                int n = ns.Read(one, 0, 1);
                if (n <= 0) return;
                head.Append((char)one[0]);
                if (head.Length >= 4 && head.ToString(head.Length - 4, 4) == "\r\n\r\n") break;
            }
            string[] first = head.ToString().Split(new[] { "\r\n" }, StringSplitOptions.None)[0].Split(' ');
            if (first.Length < 2) return;
            string path = Uri.UnescapeDataString(first[1].Split('?')[0]);
            string query = first[1].Contains("?") ? first[1].Substring(first[1].IndexOf('?') + 1) : "";

            if (path == "/" || path == "/index.html") { Send(ns, 200, "text/html; charset=utf-8", Encoding.UTF8.GetBytes(Page)); return; }
            if (path == "/state") {
                System.Net.IPEndPoint ep = c.Client.RemoteEndPoint as System.Net.IPEndPoint;
                bool remote = ep != null && !System.Net.IPAddress.IsLoopback(ep.Address);
                if (remote) LastRemoteAsk = DateTime.UtcNow.Ticks;
                if (query.Contains("au=")) lock (gate) { if (remote) { Report = query; ReportAt = DateTime.UtcNow.Ticks; } else LocalReport = query; }
                string json; lock (gate) json = state;
                // A page open on this PC (Preview in browser) mustn't play the PC's own sound back to it.
                if (!remote) json = json.Replace("\"sound\":\"pc\"", "\"sound\":\"none\"");
                Send(ns, 200, "application/json; charset=utf-8", Encoding.UTF8.GetBytes(json)); return;
            }
            if (path == "/pcsound" || path == "/pcsound.wav") { SendPcSound(ns, path.EndsWith(".wav")); return; }
            if (path == "/song") {
                string p; lock (gate) p = songPath;
                if (string.IsNullOrEmpty(p) || !File.Exists(p)) { Send(ns, 404, "text/plain", Encoding.ASCII.GetBytes("no song")); return; }
                SendFile(ns, p, head.ToString()); return;
            }
            if (path == "/cover") {
                byte[] b; string t; lock (gate) { b = cover; t = coverType; }
                if (b.Length == 0) { Send(ns, 404, "text/plain", Encoding.ASCII.GetBytes("no cover")); return; }
                Send(ns, 200, t, b); return;
            }
            Send(ns, 404, "text/plain", Encoding.ASCII.GetBytes("not found"));
        }
    }

    /// <summary>This PC's sound as it plays: 16-bit stereo, raw (for the page's Web Audio) or as an endless WAV.</summary>
    static void SendPcSound(System.Net.Sockets.NetworkStream ns, bool wav) {
        if (!PcSound.Started) { Send(ns, 404, "text/plain", Encoding.ASCII.GetBytes("not sending the sound")); return; }
        System.Collections.Concurrent.BlockingCollection<byte[]> q = PcSound.Listen();
        try {
            string h = "HTTP/1.1 200 OK\r\nContent-Type: " + (wav ? "audio/wav" : "application/octet-stream") + "\r\nX-Rate: " + PcSound.Rate +
                       "\r\nCache-Control: no-store\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Expose-Headers: X-Rate\r\nConnection: close\r\n\r\n";
            byte[] hb = Encoding.ASCII.GetBytes(h);
            ns.Write(hb, 0, hb.Length);
            if (wav) {
                int rate = PcSound.Rate;
                MemoryStream m = new MemoryStream();
                BinaryWriter w = new BinaryWriter(m);
                w.Write(Encoding.ASCII.GetBytes("RIFF")); w.Write(int.MaxValue); w.Write(Encoding.ASCII.GetBytes("WAVEfmt "));
                w.Write(16); w.Write((short)1); w.Write((short)2); w.Write(rate); w.Write(rate * 4); w.Write((short)4); w.Write((short)16);
                w.Write(Encoding.ASCII.GetBytes("data")); w.Write(int.MaxValue - 36);
                byte[] wh = m.ToArray(); ns.Write(wh, 0, wh.Length);
            }
            while (listener != null && PcSound.Started) {
                byte[] b;
                if (!q.TryTake(out b, 500)) continue;
                ns.Write(b, 0, b.Length);
            }
        } finally { PcSound.Unlisten(q); }
    }

    /// <summary>A music file, with byte ranges (so the TV can skip about in it).</summary>
    static void SendFile(System.Net.Sockets.NetworkStream ns, string p, string head) {
        using (FileStream fs = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
            long len = fs.Length, from = 0, to = len - 1;
            bool part = false;
            Match m = Regex.Match(head, @"(?im)^Range:\s*bytes=(\d*)-(\d*)");
            if (m.Success && (m.Groups[1].Value != "" || m.Groups[2].Value != "")) {
                if (m.Groups[1].Value != "") {
                    from = long.Parse(m.Groups[1].Value);
                    if (m.Groups[2].Value != "") to = Math.Min(long.Parse(m.Groups[2].Value), len - 1);
                } else from = Math.Max(0, len - long.Parse(m.Groups[2].Value));
                part = true;
                if (from >= len || from > to) {
                    byte[] nb = Encoding.ASCII.GetBytes("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */" + len + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                    ns.Write(nb, 0, nb.Length); return;
                }
            }
            string h = "HTTP/1.1 " + (part ? "206 Partial Content" : "200 OK") + "\r\nContent-Type: " + AudioType(p) + "\r\nContent-Length: " + (to - from + 1) +
                       "\r\nAccept-Ranges: bytes\r\n" + (part ? "Content-Range: bytes " + from + "-" + to + "/" + len + "\r\n" : "") +
                       "Cache-Control: no-store\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n";
            byte[] hb = Encoding.ASCII.GetBytes(h);
            ns.Write(hb, 0, hb.Length);
            fs.Seek(from, SeekOrigin.Begin);
            byte[] buf = new byte[65536];
            long left = to - from + 1;
            while (left > 0) {
                int n = fs.Read(buf, 0, (int)Math.Min(buf.Length, left));
                if (n <= 0) break;
                ns.Write(buf, 0, n);
                left -= n;
            }
        }
    }

    static string AudioType(string p) {
        switch (Path.GetExtension(p).ToLowerInvariant()) {
            case ".mp3": return "audio/mpeg";
            case ".m4a": return "audio/mp4";
            case ".mp4": case ".m4v": case ".mov": return "video/mp4";
            case ".mkv": return "video/x-matroska";
            case ".aac": return "audio/aac";
            case ".flac": return "audio/flac";
            case ".ogg": case ".oga": case ".opus": return "audio/ogg";
            case ".wav": return "audio/wav";
            case ".webm": return "video/webm";
        }
        return "application/octet-stream";
    }

    static void Send(System.Net.Sockets.NetworkStream ns, int code, string type, byte[] body) {
        string status = code == 200 ? "200 OK" : "404 Not Found";
        string h = "HTTP/1.1 " + status + "\r\nContent-Type: " + type + "\r\nContent-Length: " + body.Length +
                   "\r\nCache-Control: no-store\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n";
        byte[] hb = Encoding.ASCII.GetBytes(h);
        ns.Write(hb, 0, hb.Length);
        ns.Write(body, 0, body.Length);
    }

    /// <summary>This PC's address as the given device would reach it (the one on the same network).</summary>
    public static string LocalAddressFor(string deviceIp) {
        System.Net.IPAddress dev;
        System.Net.IPAddress.TryParse(deviceIp ?? "", out dev);
        string fallback = null;
        foreach (System.Net.NetworkInformation.NetworkInterface ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()) {
            if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
            if (ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback) continue;
            foreach (System.Net.NetworkInformation.UnicastIPAddressInformation ua in ni.GetIPProperties().UnicastAddresses) {
                if (ua.Address.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork) continue;
                bool gw = ni.GetIPProperties().GatewayAddresses.Any(g => g.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork && !g.Address.Equals(System.Net.IPAddress.Any));
                if (fallback == null && gw) fallback = ua.Address.ToString();
                if (dev == null || ua.IPv4Mask == null) continue;
                byte[] a = ua.Address.GetAddressBytes(), m = ua.IPv4Mask.GetAddressBytes(), d = dev.GetAddressBytes();
                bool same = true;
                for (int i = 0; i < 4; i++) if ((a[i] & m[i]) != (d[i] & m[i])) same = false;
                if (same) return ua.Address.ToString();
            }
        }
        return fallback ?? "127.0.0.1";
    }
}

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator {
    [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
}
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorCom { }
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice {
    [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    [PreserveSig] int OpenPropertyStore(int access, out IntPtr props);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetState(out int state);
}
[ComImport, Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioClient {
    [PreserveSig] int Initialize(int shareMode, int streamFlags, long bufferDuration, long periodicity, IntPtr format, IntPtr sessionGuid);
    [PreserveSig] int GetBufferSize(out uint frames);
    [PreserveSig] int GetStreamLatency(out long latency);
    [PreserveSig] int GetCurrentPadding(out uint padding);
    [PreserveSig] int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closest);
    [PreserveSig] int GetMixFormat(out IntPtr format);
    [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(IntPtr handle);
    [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object service);
}
[ComImport, Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioCaptureClient {
    [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong qpcPosition);
    [PreserveSig] int ReleaseBuffer(uint frames);
    [PreserveSig] int GetNextPacketSize(out uint frames);
}
[ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume {
    [PreserveSig] int RegisterControlChangeNotify(IntPtr notify);
    [PreserveSig] int UnregisterControlChangeNotify(IntPtr notify);
    [PreserveSig] int GetChannelCount(out uint count);
    [PreserveSig] int SetMasterVolumeLevel(float level, ref Guid context);
    [PreserveSig] int SetMasterVolumeLevelScalar(float level, ref Guid context);
    [PreserveSig] int GetMasterVolumeLevel(out float level);
    [PreserveSig] int GetMasterVolumeLevelScalar(out float level);
    [PreserveSig] int SetChannelVolumeLevel(uint channel, float level, ref Guid context);
    [PreserveSig] int SetChannelVolumeLevelScalar(uint channel, float level, ref Guid context);
    [PreserveSig] int GetChannelVolumeLevel(uint channel, out float level);
    [PreserveSig] int GetChannelVolumeLevelScalar(uint channel, out float level);
    [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid context);
    [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
}

/// <summary>The PC's sound (whatever it's playing), captured with WASAPI loopback as 16-bit stereo,
/// handed to every listener (the TV's /pcsound requests). Silence is filled in when nothing plays,
/// so the stream never stalls.</summary>
public static class PcSound {
    static System.Threading.Thread thread;
    static volatile bool stop;
    static readonly object gate = new object();
    static readonly List<System.Collections.Concurrent.BlockingCollection<byte[]>> listeners = new List<System.Collections.Concurrent.BlockingCollection<byte[]>>();
    public static volatile int Rate = 48000;
    public static volatile string LastError = "";
    public static volatile bool Running;
    public static bool Started { get { return thread != null; } }
    public static long Frames;   // frames sent (sound and filled-in silence)
    public static double Peak;   // loudest sample in the last stretch, 0..1 (for tests and the app's "hearing sound" note)

    public static void Start() {
        if (thread != null) return;
        stop = false;
        thread = new System.Threading.Thread(Run);
        thread.IsBackground = true;
        thread.SetApartmentState(System.Threading.ApartmentState.MTA);
        thread.Start();
    }
    public static void Stop() {
        stop = true;
        System.Threading.Thread t = thread; thread = null;
        if (t != null) t.Join(2000);
        Running = false;
    }

    public static System.Collections.Concurrent.BlockingCollection<byte[]> Listen() {
        var q = new System.Collections.Concurrent.BlockingCollection<byte[]>(200);
        lock (gate) listeners.Add(q);
        return q;
    }
    public static void Unlisten(System.Collections.Concurrent.BlockingCollection<byte[]> q) { lock (gate) listeners.Remove(q); }
    public static int ListenerCount { get { lock (gate) return listeners.Count; } }

    static void Hand(byte[] b) {
        lock (gate) foreach (var q in listeners) q.TryAdd(b);   // a listener that has fallen behind just misses a bit
    }

    static void Run() {
        while (!stop) {
            try { Capture(); }
            catch (Exception e) { LastError = e.Message; Running = false; }
            // The sound device changed or went away: carry on with silence, and try again shortly.
            var sw = System.Diagnostics.Stopwatch.StartNew();
            while (!stop && sw.ElapsedMilliseconds < 1500) {
                System.Threading.Thread.Sleep(20);
                Silence(Rate / 50);
            }
        }
    }

    static void Silence(int frames) {
        if (frames <= 0) return;
        Hand(new byte[frames * 4]);
        System.Threading.Interlocked.Add(ref Frames, frames);
    }

    static void Capture() {
        IMMDeviceEnumerator en = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
        IMMDevice dev; Check(en.GetDefaultAudioEndpoint(0, 1, out dev), "no speakers found");
        Guid iidClient = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
        object o; Check(dev.Activate(ref iidClient, 23, IntPtr.Zero, out o), "the speakers can't be listened to");
        IAudioClient client = (IAudioClient)o;
        IntPtr fmt; Check(client.GetMixFormat(out fmt), "the speakers' format is unknown");
        int channels, rate, bits; bool isFloat;
        try {
            int tag = Marshal.ReadInt16(fmt, 0);
            channels = Marshal.ReadInt16(fmt, 2);
            rate = Marshal.ReadInt32(fmt, 4);
            bits = Marshal.ReadInt16(fmt, 14);
            isFloat = tag == 3;
            if (tag == unchecked((short)0xFFFE)) {
                byte[] g = new byte[16]; Marshal.Copy(new IntPtr(fmt.ToInt64() + 24), g, 0, 16);
                isFloat = new Guid(g) == new Guid("00000003-0000-0010-8000-00aa00389b71");
            }
            // Loopback (0x20000), shared mode, a 200 ms buffer.
            Check(client.Initialize(0, 0x20000, 2000000, 0, fmt, IntPtr.Zero), "the speakers can't be listened to");
        } finally { Marshal.FreeCoTaskMem(fmt); }
        if (!(isFloat && bits == 32) && bits != 16 && bits != 24 && bits != 32) throw new InvalidOperationException("the speakers use a sound format this app doesn't know");
        Rate = rate;
        Guid iidCap = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317");
        Check(client.GetService(ref iidCap, out o), "the speakers can't be listened to");
        IAudioCaptureClient cap = (IAudioCaptureClient)o;
        Check(client.Start(), "the speakers can't be listened to");
        Running = true; LastError = "";
        int bytesPer = bits / 8;
        var clock = System.Diagnostics.Stopwatch.StartNew();
        long sent = 0; double peak = 0; int peakCount = 0;
        try {
            while (!stop) {
                System.Threading.Thread.Sleep(10);
                uint next; Check(cap.GetNextPacketSize(out next), "the speakers stopped");
                while (next > 0) {
                    IntPtr data; uint frames, flags; ulong p1, p2;
                    Check(cap.GetBuffer(out data, out frames, out flags, out p1, out p2), "the speakers stopped");
                    int n = (int)frames;
                    byte[] outb = new byte[n * 4];
                    if ((flags & 2) == 0 && n > 0) {
                        int stride = channels * bytesPer;
                        byte[] raw = new byte[n * stride];
                        Marshal.Copy(data, raw, 0, raw.Length);
                        for (int i = 0; i < n; i++) {
                            for (int c = 0; c < 2; c++) {
                                int ch = channels == 1 ? 0 : c;
                                int at = i * stride + ch * bytesPer;
                                double v;
                                if (isFloat) v = BitConverter.ToSingle(raw, at);
                                else if (bits == 16) v = BitConverter.ToInt16(raw, at) / 32768.0;
                                else if (bits == 24) v = ((raw[at] << 8 | raw[at + 1] << 16 | raw[at + 2] << 24) >> 8) / 8388608.0;
                                else v = BitConverter.ToInt32(raw, at) / 2147483648.0;
                                if (v > 1) v = 1; else if (v < -1) v = -1;
                                double a = v < 0 ? -v : v; if (a > peak) peak = a;
                                short s = (short)(v * 32767);
                                outb[i * 4 + c * 2] = (byte)s; outb[i * 4 + c * 2 + 1] = (byte)(s >> 8);
                            }
                        }
                    }
                    Check(cap.ReleaseBuffer(frames), "the speakers stopped");
                    if (n > 0) { Hand(outb); sent += n; System.Threading.Interlocked.Add(ref Frames, n); }
                    Check(cap.GetNextPacketSize(out next), "the speakers stopped");
                }
                // Nothing playing: Windows sends no packets, so fill in silence to keep time.
                long due = (long)(clock.Elapsed.TotalSeconds * rate);
                if (sent < due - rate / 25) { int pad = (int)(due - sent); Silence(pad); sent += pad; }
                else if (sent > due + rate / 5) { clock = System.Diagnostics.Stopwatch.StartNew(); sent = 0; }
                if (++peakCount >= 25) { Peak = peak; peak = 0; peakCount = 0; }
            }
        } finally {
            try { client.Stop(); } catch { /* best effort: the sound capture may already be stopped */ }
            Marshal.ReleaseComObject(cap); Marshal.ReleaseComObject(client); Marshal.ReleaseComObject(dev); Marshal.ReleaseComObject(en);
        }
    }

    static void Check(int hr, string what) {
        if (hr < 0) throw new InvalidOperationException(what + " (0x" + hr.ToString("X8") + ")");
    }

    // ---- This PC's speakers: muted while the TV plays the sound, if the user wants ----
    static IAudioEndpointVolume Volume() {
        IMMDeviceEnumerator en = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
        IMMDevice dev; Check(en.GetDefaultAudioEndpoint(0, 1, out dev), "no speakers found");
        Guid iid = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
        object o; Check(dev.Activate(ref iid, 23, IntPtr.Zero, out o), "the speakers' volume can't be reached");
        return (IAudioEndpointVolume)o;
    }
    public static bool GetMute() { bool m; Check(Volume().GetMute(out m), "the speakers' volume can't be read"); return m; }
    public static void SetMute(bool mute) { Guid g = Guid.Empty; Check(Volume().SetMute(mute, ref g), "the speakers couldn't be muted"); }
}

public class CastDevice {
    public string Name { get; set; }
    public string Address { get; set; }
    public int Port { get; set; }
    public string Model { get; set; }
    public override string ToString() { return Name; }
}

public static class CastClient {
    public const string DashCastApp = "84912283";
    public const string DashCastNs = "urn:x-cast:com.madmod.dashcast";
    const string ConnNs = "urn:x-cast:com.google.cast.tp.connection";
    const string HeartNs = "urn:x-cast:com.google.cast.tp.heartbeat";
    const string RecvNs = "urn:x-cast:com.google.cast.receiver";

    static System.Net.Security.SslStream ssl;
    static System.Net.Sockets.TcpClient tcp;
    static readonly object writeLock = new object();
    static int requestId = 1;
    static int generation;
    static string appSession, appTransport;
    static System.Threading.Timer heart;

    /// <summary>"", Connecting, Casting, Failed (LastError says why), Disconnected (the connection ended) or Replaced (something else is on the TV now).</summary>
    public static volatile string Status = "";
    public static string LastError = "";
    /// <summary>When the Chromecast last sent anything, as DateTime.UtcNow.Ticks.</summary>
    public static long LastHeard;

    // ---- Finding Chromecasts (mDNS, _googlecast._tcp) ----
    public static List<CastDevice> Found;
    public static volatile bool Searching;
    public static void BeginDiscover(int ms) {
        Searching = true; Found = null;
        System.Threading.Thread t = new System.Threading.Thread(() => {
            List<CastDevice> r;
            try { r = Discover(ms); } catch { r = new List<CastDevice>(); }
            Found = r; Searching = false;
        });
        t.IsBackground = true; t.Start();
    }

    public static List<CastDevice> Discover(int ms) {
        Dictionary<string, CastDevice> found = new Dictionary<string, CastDevice>();
        Dictionary<string, string> hostIp = new Dictionary<string, string>();
        Dictionary<string, string> instHost = new Dictionary<string, string>();
        Dictionary<string, int> instPort = new Dictionary<string, int>();
        Dictionary<string, Dictionary<string, string>> instTxt = new Dictionary<string, Dictionary<string, string>>();
        List<System.Net.Sockets.UdpClient> sockets = new List<System.Net.Sockets.UdpClient>();
        foreach (System.Net.NetworkInformation.NetworkInterface ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()) {
            if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up || ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback) continue;
            foreach (System.Net.NetworkInformation.UnicastIPAddressInformation ua in ni.GetIPProperties().UnicastAddresses) {
                if (ua.Address.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork) continue;
                try {
                    System.Net.Sockets.UdpClient u = new System.Net.Sockets.UdpClient(new System.Net.IPEndPoint(ua.Address, 0));
                    u.Client.ReceiveTimeout = 200;
                    byte[] q = Query("_googlecast._tcp.local");
                    u.Send(q, q.Length, new System.Net.IPEndPoint(System.Net.IPAddress.Parse("224.0.0.251"), 5353));
                    sockets.Add(u);
                } catch { /* deliberate: a network card that cannot send the search is skipped */ }
            }
        }
        DateTime end = DateTime.Now.AddMilliseconds(ms);
        while (DateTime.Now < end && sockets.Count > 0) {
            foreach (System.Net.Sockets.UdpClient u in sockets) {
                try {
                    if (u.Available == 0) continue;
                    System.Net.IPEndPoint from = new System.Net.IPEndPoint(System.Net.IPAddress.Any, 0);
                    byte[] b = u.Receive(ref from);
                    Parse(b, from.Address.ToString(), hostIp, instHost, instPort, instTxt);
                } catch { /* deliberate: a stray or broken answer is ignored */ }
            }
            System.Threading.Thread.Sleep(30);
        }
        foreach (System.Net.Sockets.UdpClient u in sockets) try { u.Close(); } catch { /* best effort: closing a search socket */ }
        foreach (KeyValuePair<string, string> kv in instHost) {
            string inst = kv.Key, ip;
            if (!hostIp.TryGetValue(kv.Value.ToLowerInvariant(), out ip)) { if (!hostIp.TryGetValue("from:" + inst, out ip)) continue; }
            Dictionary<string, string> t;
            instTxt.TryGetValue(inst, out t);
            string fn = t != null && t.ContainsKey("fn") ? t["fn"] : inst.Split('.')[0];
            string md = t != null && t.ContainsKey("md") ? t["md"] : "";
            int port = instPort.ContainsKey(inst) ? instPort[inst] : 8009;
            if (!found.ContainsKey(ip + ":" + port)) found[ip + ":" + port] = new CastDevice { Name = fn, Address = ip, Port = port, Model = md };
        }
        return found.Values.OrderBy(d => d.Name).ToList();
    }

    static byte[] Query(string name) {
        List<byte> b = new List<byte> { 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0 };
        foreach (string part in name.Split('.')) { b.Add((byte)part.Length); b.AddRange(Encoding.ASCII.GetBytes(part)); }
        b.Add(0); b.Add(0); b.Add(12); b.Add(0); b.Add(1);   // PTR, IN
        return b.ToArray();
    }

    static string ReadName(byte[] b, ref int pos) {
        StringBuilder s = new StringBuilder();
        int p = pos; bool jumped = false; int guard = 0;
        while (p < b.Length && guard++ < 64) {
            int len = b[p];
            if (len == 0) { p++; break; }
            if ((len & 0xC0) == 0xC0) {
                if (p + 1 >= b.Length) break;
                int ptr = ((len & 0x3F) << 8) | b[p + 1];
                if (!jumped) pos = p + 2;
                jumped = true; p = ptr; continue;
            }
            if (p + 1 + len > b.Length) break;
            if (s.Length > 0) s.Append('.');
            s.Append(Encoding.UTF8.GetString(b, p + 1, len));
            p += len + 1;
        }
        if (!jumped) pos = p;
        return s.ToString();
    }

    static void Parse(byte[] b, string fromIp, Dictionary<string, string> hostIp, Dictionary<string, string> instHost,
                      Dictionary<string, int> instPort, Dictionary<string, Dictionary<string, string>> instTxt) {
        if (b.Length < 12) return;
        int qd = (b[4] << 8) | b[5], an = (b[6] << 8) | b[7], ns = (b[8] << 8) | b[9], ar = (b[10] << 8) | b[11];
        int pos = 12;
        for (int i = 0; i < qd; i++) { ReadName(b, ref pos); pos += 4; }
        for (int i = 0; i < an + ns + ar && pos < b.Length; i++) {
            string name = ReadName(b, ref pos);
            if (pos + 10 > b.Length) return;
            int type = (b[pos] << 8) | b[pos + 1];
            int rdlen = (b[pos + 8] << 8) | b[pos + 9];
            int rd = pos + 10;
            if (rd + rdlen > b.Length) return;
            if (type == 12) {          // PTR: service -> instance
                int p2 = rd; string inst = ReadName(b, ref p2);
                if (name.ToLowerInvariant().StartsWith("_googlecast") && !instHost.ContainsKey(inst)) { instHost[inst] = ""; hostIp["from:" + inst] = fromIp; }
            } else if (type == 33) {   // SRV
                int p2 = rd + 6; string target = ReadName(b, ref p2);
                instHost[name] = target; instPort[name] = (b[rd + 4] << 8) | b[rd + 5];
                if (!hostIp.ContainsKey("from:" + name)) hostIp["from:" + name] = fromIp;
            } else if (type == 16) {   // TXT
                Dictionary<string, string> t = new Dictionary<string, string>();
                int p2 = rd;
                while (p2 < rd + rdlen) {
                    int l = b[p2];
                    string kv = Encoding.UTF8.GetString(b, p2 + 1, Math.Min(l, rd + rdlen - p2 - 1));
                    int eq = kv.IndexOf('=');
                    if (eq > 0) t[kv.Substring(0, eq)] = kv.Substring(eq + 1);
                    p2 += l + 1;
                }
                instTxt[name] = t;
            } else if (type == 1 && rdlen == 4) {   // A
                hostIp[name.ToLowerInvariant()] = b[rd] + "." + b[rd + 1] + "." + b[rd + 2] + "." + b[rd + 3];
            }
            pos = rd + rdlen;
        }
    }

    // ---- The Cast channel (TLS on port 8009, length-prefixed protobuf CastMessage) ----
    static void Varint(List<byte> o, ulong v) { while (v >= 0x80) { o.Add((byte)(v | 0x80)); v >>= 7; } o.Add((byte)v); }
    static void Field(List<byte> o, int no, string s) { byte[] b = Encoding.UTF8.GetBytes(s); Varint(o, (ulong)((no << 3) | 2)); Varint(o, (ulong)b.Length); o.AddRange(b); }

    static void Send(Stream st, string source, string dest, string ns, string json) {
        List<byte> m = new List<byte>();
        Varint(m, (1 << 3) | 0); Varint(m, 0);          // protocol_version CASTV2_1_0
        Field(m, 2, source); Field(m, 3, dest); Field(m, 4, ns);
        Varint(m, (5 << 3) | 0); Varint(m, 0);          // payload_type STRING
        Field(m, 6, json);
        byte[] body = m.ToArray();
        byte[] len = { (byte)(body.Length >> 24), (byte)(body.Length >> 16), (byte)(body.Length >> 8), (byte)body.Length };
        lock (writeLock) { st.Write(len, 0, 4); st.Write(body, 0, body.Length); st.Flush(); }
    }

    static bool ReadExact(Stream st, byte[] buf, int n) {
        int got = 0;
        while (got < n) { int r = st.Read(buf, got, n - got); if (r <= 0) return false; got += r; }
        return true;
    }

    /// <summary>Reads one message: (namespace, source, payload json), or null when the connection ended.</summary>
    static string[] Read(Stream st) {
        byte[] lb = new byte[4];
        if (!ReadExact(st, lb, 4)) return null;
        int len = (lb[0] << 24) | (lb[1] << 16) | (lb[2] << 8) | lb[3];
        if (len <= 0 || len > 1 << 20) return null;
        byte[] b = new byte[len];
        if (!ReadExact(st, b, len)) return null;
        string src = "", ns = "", payload = "";
        int p = 0;
        while (p < b.Length) {
            ulong key = 0; int shift = 0;
            while (true) { byte x = b[p++]; key |= (ulong)(x & 0x7F) << shift; if ((x & 0x80) == 0) break; shift += 7; }
            int no = (int)(key >> 3), wt = (int)(key & 7);
            if (wt == 0) { while ((b[p++] & 0x80) != 0) { } continue; }
            if (wt != 2) break;
            ulong l = 0; shift = 0;
            while (true) { byte x = b[p++]; l |= (ulong)(x & 0x7F) << shift; if ((x & 0x80) == 0) break; shift += 7; }
            string s = Encoding.UTF8.GetString(b, p, (int)l);
            p += (int)l;
            if (no == 2) src = s; else if (no == 4) ns = s; else if (no == 6) payload = s;
        }
        return new[] { ns, src, payload };
    }

    static System.Net.Security.SslStream Open(string ip, int port, out System.Net.Sockets.TcpClient client) {
        client = new System.Net.Sockets.TcpClient();
        IAsyncResult ar = client.BeginConnect(ip, port, null, null);
        if (!ar.AsyncWaitHandle.WaitOne(5000)) { try { client.Close(); } catch { /* best effort: closing a connection that never opened */ } throw new InvalidOperationException("The Chromecast at " + ip + " didn't answer. Is the TV switched on?"); }
        try { client.EndConnect(ar); }
        catch (Exception) { try { client.Close(); } catch { /* best effort: closing a connection that never opened */ } throw new InvalidOperationException("The Chromecast at " + ip + " didn't answer. Is the TV switched on?"); }
        // A device that connects but then says nothing is given up on after WaitSeconds (the handshake and every read).
        client.ReceiveTimeout = WaitSeconds * 1000; client.SendTimeout = WaitSeconds * 1000;
        System.Net.Security.SslStream s = new System.Net.Security.SslStream(client.GetStream(), false, (a, c, ch, e) => true);
        try { s.AuthenticateAsClient(ip); }
        catch (Exception e) { try { s.Close(); client.Close(); } catch { /* best effort: closing a connection that failed */ } if (TimedOut(e)) throw new InvalidOperationException(NoAnswer(ip)); throw; }
        s.ReadTimeout = WaitSeconds * 1000;
        return s;
    }

    /// <summary>How long to wait for the Chromecast to answer before giving up.</summary>
    public const int WaitSeconds = 15;
    static string NoAnswer(string ip) { return "The Chromecast at " + ip + " didn't answer within " + WaitSeconds + " seconds. Check the TV is switched on, then try again."; }
    static bool TimedOut(Exception e) {
        for (Exception x = e; x != null; x = x.InnerException) {
            System.Net.Sockets.SocketException se = x as System.Net.Sockets.SocketException;
            if (se != null && se.SocketErrorCode == System.Net.Sockets.SocketError.TimedOut) return true;
        }
        return false;
    }

    /// <summary>The Chromecast's own status (what app it's running, whether the TV is in standby), as its JSON. Throws with a plain message if it can't be reached.</summary>
    public static string GetReceiverStatus(string ip, int port) {
        System.Net.Sockets.TcpClient c;
        System.Net.Security.SslStream s = Open(ip, port, out c);
        try {
            Send(s, "sender-1", "receiver-0", ConnNs, "{\"type\":\"CONNECT\"}");
            Send(s, "sender-1", "receiver-0", RecvNs, "{\"type\":\"GET_STATUS\",\"requestId\":" + (requestId++) + "}");
            DateTime end = DateTime.Now.AddSeconds(WaitSeconds);
            while (DateTime.Now < end) {
                string[] m = Read(s);
                if (m == null) break;
                if (m[0] == HeartNs && m[2].Contains("\"PING\"")) { Send(s, "sender-1", "receiver-0", HeartNs, "{\"type\":\"PONG\"}"); continue; }
                if (m[0] == RecvNs && m[2].Contains("RECEIVER_STATUS")) {
                    try { Send(s, "sender-1", "receiver-0", ConnNs, "{\"type\":\"CLOSE\"}"); } catch { /* best effort: the status came back; saying goodbye is only polite */ }
                    return m[2];
                }
            }
            throw new InvalidOperationException("The Chromecast at " + ip + " didn't say what it's doing.");
        } finally {
            try { s.Close(); } catch { /* best effort: closing the connection */ }
            try { c.Close(); } catch { /* best effort: closing the connection */ }
        }
    }

    public static volatile bool Checking;
    public static string CheckResult, CheckError;
    /// <summary>GetReceiverStatus in the background: CheckResult or CheckError is set, then Checking cleared.</summary>
    public static void BeginCheck(string ip, int port) {
        Checking = true; CheckResult = null; CheckError = null;
        System.Threading.Thread t = new System.Threading.Thread(() => {
            try { CheckResult = GetReceiverStatus(ip, port); } catch (Exception e) { CheckError = Plain(e, ip); }
            Checking = false;
        });
        t.IsBackground = true; t.Start();
    }

    static string Plain(Exception e, string ip) {
        if (e is InvalidOperationException) return e.Message;
        if (TimedOut(e)) return NoAnswer(ip);
        return "The Chromecast at " + ip + " couldn't be reached (" + e.Message + ")";
    }

    /// <summary>Cast() in the background; Status says how it went.</summary>
    public static void BeginCast(string ip, int port, string url) {
        Close();
        int gen = ++generation;
        Status = "Connecting"; LastError = "";
        System.Threading.Thread t = new System.Threading.Thread(() => {
            try { Cast(ip, port, url, gen); }
            catch (Exception e) { if (gen == generation) { CloseConnection(); LastError = Plain(e, ip); Status = "Failed"; } }
        });
        t.IsBackground = true; t.Start();
    }

    /// <summary>Opens the URL on the Chromecast (full screen, through DashCast). Throws with a plain message on failure.</summary>
    static void Cast(string ip, int port, string url, int gen) {
        System.Net.Sockets.TcpClient c;
        System.Net.Security.SslStream s = Open(ip, port, out c);
        if (gen != generation) { try { s.Close(); c.Close(); } catch { /* best effort: closing a connection nobody wants now */ } return; }
        ssl = s; tcp = c;
        LastHeard = DateTime.UtcNow.Ticks;
        Send(s, "sender-0", "receiver-0", ConnNs, "{\"type\":\"CONNECT\"}");
        Send(s, "sender-0", "receiver-0", RecvNs, "{\"type\":\"LAUNCH\",\"appId\":\"" + DashCastApp + "\",\"requestId\":" + (requestId++) + "}");
        // Wait for the receiver to say the app is running, and get its transport id.
        DateTime end = DateTime.Now.AddSeconds(20);
        appTransport = null; appSession = null;
        s.ReadTimeout = WaitSeconds * 1000;   // the TV says something every few seconds while DashCast starts
        while (DateTime.Now < end && appTransport == null) {
            string[] m = Read(s);
            if (m == null) break;
            LastHeard = DateTime.UtcNow.Ticks;
            if (m[0] == HeartNs && m[2].Contains("\"PING\"")) { Send(s, "sender-0", "receiver-0", HeartNs, "{\"type\":\"PONG\"}"); continue; }
            if (m[0] != RecvNs) continue;
            if (m[2].Contains("LAUNCH_ERROR")) throw new InvalidOperationException("The Chromecast wouldn't start DashCast, the free page viewer this app uses: " + m[2]);
            // The app's entry holds a list of namespaces ({...} inside it), so it is found by its appId,
            // and only used once DashCast has said it is listening (its namespace is listed): a message
            // sent before then is dropped and the TV just shows "Waiting for address".
            if (!Regex.IsMatch(m[2], "\"appId\"\\s*:\\s*\"" + DashCastApp + "\"")) continue;
            if (!m[2].Contains(DashCastNs)) continue;
            Match tr = Regex.Match(m[2], "\"transportId\"\\s*:\\s*\"([^\"]+)\"");
            Match sid = Regex.Match(m[2], "\"sessionId\"\\s*:\\s*\"([^\"]+)\"");
            if (tr.Success) { appTransport = tr.Groups[1].Value; appSession = sid.Success ? sid.Groups[1].Value : null; }
        }
        if (appTransport == null) throw new InvalidOperationException("The Chromecast didn't start the page viewer in time.");
        if (gen != generation) return;
        Send(s, "sender-0", appTransport, ConnNs, "{\"type\":\"CONNECT\"}");
        System.Threading.Thread.Sleep(500);
        Send(s, "sender-0", appTransport, DashCastNs, "{\"url\":\"" + url.Replace("\"", "") + "\",\"force\":true,\"reload\":false,\"reload_time\":0}");
        Status = "Casting";
        // Keep the connection alive (answer pings, send our own) and notice when the TV stops showing it.
        s.ReadTimeout = System.Threading.Timeout.Infinite;
        string mySession = appSession;
        System.Threading.Thread rt = new System.Threading.Thread(() => {
            string why = "Disconnected";
            try {
                while (gen == generation) {
                    string[] m = Read(s);
                    if (m == null) break;
                    LastHeard = DateTime.UtcNow.Ticks;
                    if (m[0] == HeartNs && m[2].Contains("\"PING\"")) { Send(s, "sender-0", "receiver-0", HeartNs, "{\"type\":\"PONG\"}"); continue; }
                    // Another app took over the TV (or the viewer was closed with the remote).
                    if (m[0] == RecvNs && m[2].Contains("RECEIVER_STATUS") && mySession != null && !m[2].Contains(mySession)) { why = "Replaced"; break; }
                    if (m[0] == ConnNs && m[2].Contains("\"CLOSE\"") && m[1] != "receiver-0") { why = "Replaced"; break; }
                }
            } catch { /* deliberate: the connection dropped; Status below tells the app why */ }
            if (gen == generation) { Status = why; CloseConnection(); }
        });
        rt.IsBackground = true; rt.Start();
        heart = new System.Threading.Timer(o => {
            try { Send(s, "sender-0", "receiver-0", HeartNs, "{\"type\":\"PING\"}"); }
            catch { if (gen == generation && Status == "Casting") { Status = "Disconnected"; CloseConnection(); } }
        }, null, 5000, 5000);
    }

    /// <summary>Stops the page on the TV (back to its usual screen) and closes the connection.</summary>
    public static void StopCasting() {
        try {
            if (ssl != null && appSession != null && Status == "Casting")
                Send(ssl, "sender-0", "receiver-0", RecvNs, "{\"type\":\"STOP\",\"sessionId\":\"" + appSession + "\",\"requestId\":" + (requestId++) + "}");
        } catch { /* best effort: the TV may already have gone back to its own screen */ }
        Close();
    }

    /// <summary>Closes the connection (the TV keeps showing what it last had) and forgets the cast.</summary>
    public static void Close() {
        generation++;
        CloseConnection();
        Status = "";
    }

    static void CloseConnection() {
        if (heart != null) { try { heart.Dispose(); } catch { /* best effort: disposing the heartbeat timer */ } heart = null; }
        System.Net.Security.SslStream s = ssl; ssl = null;
        if (s != null) try { s.Close(); } catch { /* best effort: closing the connection */ }
        System.Net.Sockets.TcpClient c = tcp; tcp = null;
        if (c != null) try { c.Close(); } catch { /* best effort: closing the connection */ }
    }
}
}
'@
}
#endregion CORE

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look         = 'System'   # Light, Dark or System (the same as Windows)
        CastName     = ''         # the Chromecast picked last time
        CastAddress  = ''
        CastPort     = 8009
        ManualAddress = ''        # a Chromecast's address typed in Settings, for one that isn't found by itself
        KeepPaused   = $true      # keep showing the song on the TV while it's paused
        ShowClock    = $true      # a clock in the corner of the TV page
        Window       = ''         # where the window was last: left,top,width,height,maximised
        PlayerLogos  = @()        # pictures (MD5) that players send instead of a cover: their own logos
        SoundMode    = 'None'     # sound on the TV: None (picture only), PC (this PC's sound) or Files (my music files)
        MutePc       = $true      # mute this PC's speakers while the TV plays this PC's sound
        MutedByApp   = $false     # the app muted the speakers, so it turns them back on (even after a crash)
        Songs        = @()        # My music files: the list, in its order
        SongIndex    = 0          # the song in the list played last
        Shuffle      = $false
        MusicFolder  = ''         # where Add songs, Add folder and Add playlist last looked
        VideoLook    = ''         # where Add videos and Add video folder last looked
        VideoFolder  = ''         # the music videos folder, for "Play the music video when there is one" (starts blank)
        PreferVideo  = $false     # play a song's music video, from VideoFolder, when there is one
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    { $_ -in 'KeepPaused', 'ShowClock', 'MutePc', 'MutedByApp', 'Shuffle', 'PreferVideo' } { $s[$p.Name] = [bool]$p.Value }
                    { $_ -in 'PlayerLogos', 'Songs' } { $s[$p.Name] = @(@($p.Value) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    'SongIndex' { try { $s.SongIndex = [int]$p.Value } catch { Write-Verbose 'bad song index' } }
                    'CastPort' { try { $s.CastPort = [int]$p.Value } catch { Write-Verbose 'bad port' } }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    if ($s.CastPort -le 0 -or $s.CastPort -gt 65535) { $s.CastPort = 8009 }
    if ($s.SoundMode -notin 'None', 'PC', 'Files') { $s.SoundMode = 'None' }
    return $s
}

function Save-AppSetting {
    try {
        if ($script:Sync -and $script:Sync.Logos) { $script:Settings.PlayerLogos = [object[]]@($script:Sync.Logos.Keys | Select-Object -Last 50) }
        $o = [ordered]@{}; foreach ($k in $script:Settings.Keys) { $o[$k] = $script:Settings[$k] }
        $o.PlayerLogos = [object[]]@($script:Settings.PlayerLogos)
        if ($script:Songs) { $script:Settings.Songs = [object[]]@(foreach ($x in $script:Songs) { $x.Path }) }
        $o.Songs = [object[]]@($script:Settings.Songs)
        ConvertTo-Json -InputObject ([pscustomobject]$o) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Format-Clock([double]$Seconds) {
    <# 1:02:03 or 2:03 #>
    if ($Seconds -lt 0 -or [double]::IsNaN($Seconds)) { $Seconds = 0 }
    $t = [TimeSpan]::FromSeconds([Math]::Floor($Seconds))
    if ($t.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
    return ('{0}:{1:00}' -f $t.Minutes, $t.Seconds)
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
$script:StartLook = $script:Settings.Look
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # deliberate: the Windows light/dark setting cannot be read, so the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:NPTV_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:NPTV_LOOK -eq 'Light') { $script:Dark = $false }   # only for screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.45); Select = (Get-Mix $script:AccentColour '#111619' 0.45); Hover = (Get-Mix $script:AccentColour '#111619' 0.22); Band = (Get-Mix $script:AccentColour '#111619' 0.16) }
} else {
    @{ Accent = $script:FillColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.2); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.09); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#192125'; Line = '#2B373C'; ScrollThumb = '#2B373C'; Ink = '#E5EEF0'; Soft = '#97A8AE'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Good = '#6CC48A'; Warn = '#E8A93E'; Bad = '#F07178'; Shade = '#0B0F11' }
} else {
    @{ Page = '#F1F6F7'; Card = '#FFFFFF'; Line = '#D3DFE2'; ScrollThumb = '#798A8F'; Ink = '#14232A'; Soft = '#53656C'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#2E7D4F'; Warn = '#9A5B00'; Bad = '#B3261E'; Shade = '#E1EBEE' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:Palette['Fill'] = $script:FillColour
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('NptvDwm' -as [type])) { Add-Type -Namespace '' -Name 'NptvDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][NptvDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Now-Playing-on-the-TV.ico'

# Shared styles: rounded buttons (normal and accent), slim scroll bars (as the Home Launcher's),
# text boxes, tick boxes, round choice buttons, drop-down lists, progress bars and tooltips.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="5"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="3" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="3" Background="{Accent}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="320" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="10"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11.5"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="3">
          <ScrollViewer Focusable="False" CanContentScroll="True"><ItemsPresenter/></ScrollViewer></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="8,5" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="480">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Now-Playing-on-the-TV.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutData').Text         = "Settings: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  " + [char]0x00B7 + '  MIT licence'
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Now Playing on the TV shows the song playing on this PC full screen on your TV: the cover, the title, the artist and the album, a bar showing how far through the song it is, and whether it's playing or paused. The TV changes by itself when the song does.
If you like, the TV can play the sound too: either whatever this PC is playing, or songs and music videos from your own files (see Sound on the TV). It works with any TV that has a Chromecast, or Chromecast built in (Google TV and Android TV sets, and many others).
## Showing it on the TV
1. Pick your TV in "Show it on". Chromecasts on your network are found by themselves; Look again searches once more (for example after switching the TV on).
2. Click Show on TV. After a few seconds the TV shows the song.
3. Stop puts the TV back to what it was showing before (its home screen).
The TV is remembered, so next time it's already picked. If the TV is showing something else (such as YouTube or Netflix), you're asked first, as showing the song closes it.
## Where the song comes from
It reads what's playing from Windows' own media controls: the same ones that show the song when you press a volume key. So it works with most music players and with music in a web browser: Spotify, Media Player, iTunes, foobar2000, MusicBee, VLC, YouTube Music in Edge or Chrome, and many more.
- The app playing it is shown under the song. If two players are open, it shows the one Windows has picked (normally the one you used last), or the one that's playing.
- Windows doesn't say what year an album came out, so the year isn't shown.
- Some players don't pass on the album, or send their own logo instead of the cover. Once the same picture has come with songs from different albums, it's known to be the player's logo and the drawn record is shown instead.

=== Sound on the TV
## What the TV plays
"Sound on the TV" (in the On the TV box) picks what the TV plays:
- Picture only: the TV shows the song and the sound stays on this PC, as before.
- This PC's sound: whatever this PC is playing comes out of the TV too, from any player or web browser. The TV is about a second behind the PC, so for a while you may hear both.
- My music files: the TV plays songs and music videos from your own list itself, so the PC only has to stay switched on. The list is on the right of the window (see My music).
The TV's own volume sets how loud it is. If you hear nothing, turn the TV up, and check the TV isn't muted.
## Muting this PC
Tick "Mute this PC's speakers while the TV plays the sound" so you only hear the TV. The speakers are turned back on when you click Stop, pick another choice or close the app (and the next time the app starts, if it was closed in a hurry). Speakers you muted yourself are left muted.

=== My music
## Your list
- Add songs adds music files, Add folder adds every music file in a folder (and the folders inside it), and Add playlist adds the songs (and any music videos) in an .m3u or .m3u8 playlist.
- Add videos and Add video folder add music videos (see Music videos).
- Songs and videos can be mixed in one list: a note in front of a line is a song, and a film strip is a music video.
- Remove takes the picked songs out of the list, Remove folder takes out every song from the picked song's folder, and Clear list empties it. Nothing is ever deleted: the files stay where they are.
## Playing
- Play starts the list on the TV (it shows the song on the TV first, if it isn't showing already), and becomes Pause while it plays.
- Previous goes back a song (or to the start of the song, if it's been playing a few seconds), Next skips one, and Shuffle plays the list in a random order.
- Double-click a song to play it.
- The TV's remote: if your TV passes the remote's buttons on to the page, Play/Pause (or OK) pauses and plays, and Next and Previous (or right and left) skip. Not every TV does: if nothing happens, use the buttons here.
## What the TV can play
The TV can play MP3, M4A (AAC), FLAC, Ogg, Opus, WAV and WebM files. Windows Media (WMA) files can't be played by the TV, so they aren't added. If the TV can't play a song, it's skipped.
The TV page shows each song's title, artist, album and cover from the file itself, or the folder's cover picture (cover.jpg or folder.jpg).

=== Music videos
## Playing music videos
The TV plays a music video full screen, with the title and artist in a banner along the bottom for the first few seconds, and a Paused sign while it's paused. The clock in the corner isn't shown over a video.
- Add videos adds music videos to the list, and Add video folder adds every music video in a folder (and the folders inside it).
- The title and artist come from the file's name, when it's named "Artist - Title" (such as ABBA - Waterloo.mp4).
## What the TV can play
The TV can play MP4 videos (the usual kind, with H.264 pictures and AAC sound), and WebM and MKV videos it can show. Other kinds (such as MPG, AVI and WMV) aren't added: a video converter can turn them into MP4.
- If the TV can't play a video, or plays it with sound but no picture, it's skipped.
- If a video file has no sound in it at all (some downloaded videos don't), the app says so; a song playing as its music video plays as the song instead.
## Play the music video when there is one
Tick this and a song in the list plays as its music video, if your music videos folder has one. The first time, you're asked where your music videos are (Settings has the folder, with Browse and Clear).
- Videos are matched by artist and title: "The Beatles" matches "Beatles", "&" matches "and", and notes such as "(Remastered 2011)", "(Official Video)" or "feat. Someone" are left out.
- A song with a music video has a film strip after its note in the list.
- If the TV can't play the video, the song itself plays instead.
Music videos are often smaller than a modern TV's screen (many older ones are 480 lines), so they may look soft on a big TV. That's the video, not the app.

=== The TV page
## What it shows
The TV shows a large cover (or a drawn record, if the song has no cover), the title, the artist and the album, the time gone and the length of the song, and a Paused sign while it's paused. The background takes a hint of the cover's colours.
- Keep showing the song while it's paused: when this is ticked (the start setting), a paused song stays on the TV. Untick it to show the clock instead once a song has been paused for a minute.
- Clock in the corner: shows the time in the top corner of the TV page.
- Preview in browser opens the TV page in your web browser on this PC, so you can see what the TV will show.
The page moves a few pixels now and then, so nothing stays in exactly the same place. That looks after OLED TVs, which can keep a faint shadow of a picture left on the screen for hours.
## Nothing playing
When nothing is playing (or the player has been closed), the TV shows a calm clock with the date and "Nothing playing". The song comes back by itself when you play some music.

=== If it doesn't work
## If your TV isn't found
The TV must be switched on (or allowed to be woken by casting) and on the same network as this PC. Click Look again after switching it on.
If it still isn't found, your router may block the way Chromecasts are found: open Settings and type the TV's address (in the Google Home app: the TV, Settings, Device information; or in the TV's own network settings). It's then in the list as "Chromecast at" the address. Clear empties the box.
If the TV doesn't answer within 15 seconds, the app stops waiting and says so.
## Windows Firewall
The TV gets the page from this PC, through a small web server built into the app (on port 8781, or the next free one). The first time you click Show on TV, Windows may ask whether to let Windows PowerShell use the network. Tick Private networks and click Allow.
If you clicked Cancel, the TV shows a "page can't be reached" message, or stays blank, and the app says the TV couldn't reach this PC. To put it right:
1. Windows Security, Firewall & network protection, Allow an app through firewall, Change settings.
2. Tick Private beside Windows PowerShell (or add it with Allow another app).
3. Click Show on TV again.
## If it stops showing
If the TV is switched off, something else is cast to it, or the network drops, the app says so and shows Try again. Click it to put the song back on the TV.
The TV opens the page with DashCast, a free app that Chromecasts use for showing web pages. It's started by itself: nothing needs installing on the TV. As it starts, DashCast shows a line of grey writing along the bottom of the TV for a second or two, such as "Waiting for address" or "Force loading:" with this PC's address. That's normal and goes by itself: it isn't an error.

=== More
## Keyboard
- F1: this Help.
## Settings
- The look (Light, Dark or the same as Windows, the start setting; used from the next start).
- Your music videos folder (for "Play the music video when there is one").
- The address of a Chromecast that isn't found by itself.
## Where your settings are kept
The TV you picked, the ticks, the sound choice, your list of music files and videos (where they are, not the files), your music videos folder and where the window was are kept on this PC in %APPDATA%\Now Playing on the TV\settings.json. Nothing is sent anywhere except to your own TV, on your own network.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region READER
# ---------------------------------------------------------------------------
#  Reading what's playing: Windows' media controls (the
#  GlobalSystemMediaTransportControlsSessionManager), asked every 0.7 seconds
#  on a background thread. This script block runs in its own runspace, so it
#  can't use the functions above. It writes a fresh snapshot into $Sync.Now.
# ---------------------------------------------------------------------------
$script:ReaderCode = {
    param($Sync)
    $ErrorActionPreference = 'Stop'
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
        $mgrType   = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
        $propType  = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
        $streamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
        $inputType = [Windows.Storage.Streams.IInputStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
        # PowerShell 5.1 sees the stream as a bare COM object, so the conversion to a .NET stream is called by reflection.
        $asStream = [System.IO.WindowsRuntimeStreamExtensions].GetMethod('AsStreamForRead', [type[]]@($inputType))
    } catch { $Sync.Error = "Windows' media controls couldn't be used: $($_.Exception.Message)"; return }

    function Wait-WinRt($Operation, [type]$Type, [int]$Ms = 4000) {
        $task = $asTask.MakeGenericMethod($Type).Invoke($null, @($Operation))
        if (-not $task.Wait($Ms)) { throw 'Windows took too long to answer.' }
        return $task.Result
    }
    function Read-Cover($Ref) {
        if (-not $Ref) { return $null }
        $st = Wait-WinRt ($Ref.OpenReadAsync()) $streamType
        $ns = $asStream.Invoke($null, @($st))
        try { $ms = New-Object IO.MemoryStream; $ns.CopyTo($ms); return , $ms.ToArray() } finally { $ns.Dispose() }
    }

    $mgr = $null
    $key = ''; $polls = 0; $coverBytes = $null; $coverSig = ''; $coverVer = 0
    # Some players send their own logo instead of the song's cover. A picture that comes with songs from
    # different albums (or different artists) is a logo, not a cover: it's remembered in $Sync.Logos and left out.
    $md5 = [Security.Cryptography.MD5]::Create()
    $seenWith = @{}
    $anchorPos = -1.0; $anchorAt = [DateTime]::UtcNow
    while (-not $Sync.Stop) {
        try {
            if (-not $mgr) { $mgr = Wait-WinRt ($mgrType::RequestAsync()) $mgrType 10000 }
            $sessions = @(); foreach ($x in $mgr.GetSessions()) { $sessions += $x }
            $cur = $mgr.GetCurrentSession()
            $pick = $null
            if ($cur -and "$($cur.GetPlaybackInfo().PlaybackStatus)" -eq 'Playing') { $pick = $cur }
            if (-not $pick) { $pick = $sessions | Where-Object { "$($_.GetPlaybackInfo().PlaybackStatus)" -eq 'Playing' } | Select-Object -First 1 }
            if (-not $pick) { $pick = $cur }
            if (-not $pick -and $sessions.Count) { $pick = $sessions[0] }

            if (-not $pick) {
                $key = ''; $coverBytes = $null; $coverSig = ''
                $Sync.Now = @{ Has = $false; At = [DateTime]::UtcNow }
            } else {
                $props = Wait-WinRt ($pick.TryGetMediaPropertiesAsync()) $propType
                $status = "$($pick.GetPlaybackInfo().PlaybackStatus)"
                $tl = $pick.GetTimelineProperties()
                $title = [string]$props.Title; $artist = [string]$props.Artist; $album = [string]$props.AlbumTitle; $albumArtist = [string]$props.AlbumArtist
                if (-not $artist) { $artist = $albumArtist }
                $app = [string]$pick.SourceAppUserModelId
                $newKey = "$app|$title|$artist|$album"
                if ($newKey -ne $key) { $key = $newKey; $polls = 0; $coverBytes = $null; $coverSig = ''; $anchorPos = -1.0 }
                $polls++
                # The cover: read once the song has settled (some players send the old cover for a moment),
                # again a few seconds later in case it changed, and until there is one (for up to ~10 seconds).
                if ($polls -eq 2 -or $polls -eq 6 -or (-not $coverBytes -and $polls -lt 15)) {
                    try {
                        $b = Read-Cover $props.Thumbnail
                        if ($b -and $b.Length) {
                            $sig = [BitConverter]::ToString($md5.ComputeHash($b))
                            $other = $seenWith[$sig]
                            if ($other -and $other.Key -ne $key) {
                                $logo = if ($album -and $other.Album) { $album -ne $other.Album } else { $artist -ne $other.Artist }
                                if ($logo) { $Sync.Logos[$sig] = $true }
                            }
                            $seenWith[$sig] = @{ Key = $key; Album = $album; Artist = $artist }
                            if ($Sync.Logos[$sig]) { $coverBytes = $null; $coverSig = '' }
                            elseif ($sig -ne $coverSig) { $coverBytes = $b; $coverSig = $sig; $coverVer++ }
                        }
                    } catch { $Sync.Note = "Cover: $($_.Exception.Message)" }
                }
                # Where it's got to. Players only say now and then, so it's worked out from when they last said.
                $len = ($tl.EndTime - $tl.StartTime).TotalSeconds
                $pos = ($tl.Position - $tl.StartTime).TotalSeconds
                $now = [DateTime]::UtcNow
                if ([Math]::Abs($pos - $anchorPos) -gt 0.01) {
                    $upd = $tl.LastUpdatedTime.UtcDateTime
                    $age = ($now - $upd).TotalSeconds
                    $anchorAt = if ($age -ge 0 -and $age -lt 3600) { $upd } else { $now }
                    $anchorPos = $pos
                }
                $Sync.Now = @{
                    Has = $true; Title = $title; Artist = $artist; Album = $album; AlbumArtist = $albumArtist; App = $app
                    Status = $status; Length = [double]$len; Pos = [double]$anchorPos; PosAt = $anchorAt
                    Cover = $coverBytes; CoverVer = $(if ($coverBytes) { $coverVer } else { 0 }); At = $now
                }
            }
            $Sync.Error = $null
        } catch {
            $Sync.Error = $_.Exception.Message
            $mgr = $null
        }
        Start-Sleep -Milliseconds 700
    }
}

function Start-Reader {
    $logos = [hashtable]::Synchronized(@{})
    foreach ($l in @($script:Settings.PlayerLogos)) { if ($l) { $logos[[string]$l] = $true } }
    $script:Sync = [hashtable]::Synchronized(@{ Stop = $false; Now = @{ Has = $false; At = [DateTime]::UtcNow }; Error = $null; Note = $null; Logos = $logos })
    if ($env:NPTV_DEMO) {
        # Made-up song data for screenshots and tests (a JSON file: Title, Artist, Album, App, Status, Length, Pos, CoverPath, Chromecasts).
        $d = Get-Content -LiteralPath $env:NPTV_DEMO -Raw -Encoding UTF8 | ConvertFrom-Json
        $cover = if ($d.CoverPath -and (Test-Path -LiteralPath $d.CoverPath)) { , [IO.File]::ReadAllBytes($d.CoverPath) } else { $null }
        $script:Sync.Now = @{ Has = [bool]$d.Title; Title = [string]$d.Title; Artist = [string]$d.Artist; Album = [string]$d.Album; AlbumArtist = ''
            App = [string]$d.App; Status = [string]$d.Status; Length = [double]$d.Length; Pos = [double]$d.Pos; PosAt = [DateTime]::UtcNow
            Cover = $cover; CoverVer = $(if ($cover) { 1 } else { 0 }); At = [DateTime]::UtcNow }
        $script:Found = @(foreach ($c in @($d.Chromecasts)) { if ($c) { New-Object NowPlayingTV.CastDevice -Property @{ Name = [string]$c; Address = "192.0.2.$([array]::IndexOf(@($d.Chromecasts), $c) + 10)"; Port = 8009 } } })
        return
    }
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($script:ReaderCode.ToString()).AddArgument($script:Sync)
    $script:Reader = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

function Stop-Reader {
    if ($script:Sync) { $script:Sync.Stop = $true }
    if ($script:Reader) { try { [void]$script:Reader.PS.BeginStop($null, $null) } catch { Write-Verbose 'reader' } }
}

function Get-AppDisplayName([string]$Id) {
    <# A friendly name for the app playing it, from Windows' app ID (Spotify.exe, MSEdge, Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic ...). #>
    if (-not $Id) { return '' }
    $known = [ordered]@{
        'ZuneMusic' = 'Media Player'; 'ZuneVideo' = 'Films & TV'; 'MSEdge' = 'Microsoft Edge'; 'Chrome' = 'Google Chrome'
        '308046B0AF4A39CB' = 'Firefox'; 'Firefox' = 'Firefox'; 'Spotify' = 'Spotify'; 'AppleMusic' = 'Apple Music'; 'AppleInc.iTunes' = 'iTunes'; 'iTunes' = 'iTunes'
        'foobar2000' = 'foobar2000'; 'MusicBee' = 'MusicBee'; 'vlc' = 'VLC'; 'AIMP' = 'AIMP'; 'TIDAL' = 'TIDAL'; 'Amazon' = 'Amazon Music'
        'Deezer' = 'Deezer'; 'Plexamp' = 'Plexamp'; 'Plex' = 'Plex'; 'Jellyfin' = 'Jellyfin'; 'wmplayer' = 'Windows Media Player'; 'Opera' = 'Opera'
        'Brave' = 'Brave'; 'Vivaldi' = 'Vivaldi'; 'zplayer' = 'Zoom Player'; 'mpc-hc' = 'MPC-HC'; 'mpc-be' = 'MPC-BE'; 'PotPlayer' = 'PotPlayer'; 'Winamp' = 'Winamp'
    }
    foreach ($k in $known.Keys) { if ($Id -match [regex]::Escape($k)) { return $known[$k] } }
    $x = ($Id -split '!')[0] -replace '_[a-z0-9]{13}$', '' -replace '(?i)\.exe$', ''
    $x = ($x -split '\\')[-1]
    if ($x -match '\.') { $x = ($x -split '\.')[-1] }
    return $x
}
#endregion READER

#region TVPAGE
# ---------------------------------------------------------------------------
#  The page the Chromecast shows (1920 x 1080). It asks this PC what's playing
#  once a second and moves the progress bar between times by itself.
#  Old-style JavaScript on purpose: the TV's browser may be an old one.
# ---------------------------------------------------------------------------
$script:TvPageTemplate = @'
<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Now Playing</title>
<style>
  html, body { margin: 0; width: 100%; height: 100%; overflow: hidden; background: {{BASE}}; color: #F2FAFC; cursor: none;
               font-family: 'Segoe UI', Roboto, 'Google Sans', 'Helvetica Neue', Arial, sans-serif; }
  .fill { position: absolute; left: 0; top: 0; right: 0; bottom: 0; }
  #bg { background: radial-gradient(ellipse 70% 80% at 22% 45%, {{GLOW}} 0%, rgba(0,0,0,0) 70%), linear-gradient(160deg, {{TOP}} 0%, {{BASE}} 60%, {{DEEP}} 100%); }
  #tint { opacity: 0; transition: opacity 2s, background 2s; }
  .stage { transition: opacity .9s ease, transform 5s ease; }
  #song { display: flex; align-items: center; padding: 0 7vw; box-sizing: border-box; }
  #art { position: relative; flex: none; width: 64vh; height: 64vh; }
  #cover { width: 100%; height: 100%; border-radius: 2vh; background: center / cover no-repeat; box-shadow: 0 3vh 9vh rgba(0,0,0,.55); transition: opacity .6s, filter .6s; }
  #record { width: 100%; height: 100%; display: none; filter: drop-shadow(0 3vh 6vh rgba(0,0,0,.6)); }
  .paused #cover, .paused #record { opacity: .55; filter: saturate(.6); }
  #info { margin-left: 5.5vw; min-width: 0; flex: 1; }
  #label { font-size: 2.1vh; letter-spacing: .32em; font-weight: 600; color: {{LIGHT}}; display: flex; align-items: center; }
  #eq { display: inline-flex; align-items: flex-end; height: 2.2vh; margin-right: 1.4vh; }
  #eq i { display: block; width: .55vh; margin-right: .35vh; background: {{LIGHT}}; border-radius: .2vh; animation: eq 1s ease-in-out infinite alternate; }
  #eq i:nth-child(1) { height: 60%; animation-delay: -.2s; } #eq i:nth-child(2) { height: 100%; animation-delay: -.6s; } #eq i:nth-child(3) { height: 40%; animation-delay: -.4s; }
  .paused #eq i { animation: none; height: 25%; }
  @keyframes eq { from { transform: scaleY(.3); } to { transform: scaleY(1); } }
  #eq i { transform-origin: bottom; }
  #title { font-size: 7.6vh; font-weight: 700; line-height: 1.08; margin: 1.8vh 0 1.6vh; overflow: hidden; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; word-wrap: break-word; }
  #title.long { font-size: 6vh; }
  #artist { font-size: 4.4vh; color: #DDF2F6; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #album { font-size: 3.1vh; color: {{SOFT}}; margin-top: 1vh; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #prog { margin-top: 6.5vh; }
  #bar { height: .9vh; background: rgba(255,255,255,.16); border-radius: 1vh; overflow: hidden; }
  #fill { height: 100%; width: 0; background: {{BAR}}; border-radius: 1vh; }
  #times { display: flex; justify-content: space-between; font-size: 2.5vh; color: {{SOFT}}; margin-top: 1.5vh; }
  #state { display: none; margin-top: 3.4vh; font-size: 2.5vh; font-weight: 600; letter-spacing: .12em; padding: .7vh 2vh; border-radius: 4vh; background: rgba(255,255,255,.12); }
  .paused #state { display: inline-block; }
  #app { font-size: 2.2vh; color: {{SOFT}}; margin-top: 3.4vh; }
  .paused #app { margin-top: 2vh; }
  #clock { position: absolute; top: 4.5vh; right: 5vw; font-size: 3.6vh; font-weight: 300; color: #CBE8EE; transition: opacity .9s; }
  #idle { display: flex; flex-direction: column; align-items: center; justify-content: center; opacity: 0; }
  #bigclock { font-size: 20vh; font-weight: 200; letter-spacing: .02em; }
  #date { font-size: 3.8vh; color: #CBE8EE; margin-top: 1vh; }
  #nothing { font-size: 2.4vh; letter-spacing: .32em; color: {{LIGHT}}; margin-top: 6vh; font-weight: 600; }
  #nothing2 { font-size: 2.3vh; color: {{SOFT}}; margin-top: 1.6vh; }
  #vid { background: #000; opacity: 0; transition: opacity .7s ease; }
  #vid video { position: absolute; left: 0; top: 0; width: 100%; height: 100%; object-fit: contain; background: #000; }
  #banner { position: absolute; left: 5vw; bottom: 9vh; max-width: 72vw; padding: 2.2vh 3.4vh 2.6vh 3vh; border-radius: 1.4vh; box-sizing: border-box;
            background: rgba(3,12,15,.74); border-left: .7vh solid {{BAR}}; opacity: 0; transform: translateY(2vh); transition: opacity 1s ease, transform 1s ease; }
  #banner.on { opacity: 1; transform: none; }
  #blabel { font-size: 1.8vh; letter-spacing: .32em; font-weight: 600; color: {{LIGHT}}; }
  #btitle { font-size: 5.4vh; font-weight: 700; line-height: 1.12; margin-top: .9vh; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #bartist { font-size: 3.4vh; color: #DDF2F6; margin-top: .5vh; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #vpaused { position: absolute; top: 5vh; right: 5vw; display: none; font-size: 2.5vh; font-weight: 600; letter-spacing: .12em; padding: .7vh 2vh; border-radius: 4vh; background: rgba(0,0,0,.62); }
  #vid.paused #vpaused { display: block; }
</style></head>
<body>
<div id="bg" class="fill"></div><div id="tint" class="fill"></div>
<div id="song" class="fill stage" style="opacity:0">
  <div id="art"><div id="cover"></div>
    <svg id="record" viewBox="0 0 200 200"><defs><radialGradient id="vg" cx="50%" cy="50%" r="50%"><stop offset="0%" stop-color="#1D2326"/><stop offset="100%" stop-color="#090B0C"/></radialGradient></defs>
      <circle cx="100" cy="100" r="98" fill="url(#vg)"/>
      <g fill="none" stroke="rgba(255,255,255,0.07)" stroke-width="0.8"><circle cx="100" cy="100" r="90"/><circle cx="100" cy="100" r="82"/><circle cx="100" cy="100" r="74"/><circle cx="100" cy="100" r="66"/><circle cx="100" cy="100" r="58"/><circle cx="100" cy="100" r="50"/><circle cx="100" cy="100" r="43"/></g>
      <path d="M 40 52 A 75 75 0 0 1 100 25" fill="none" stroke="rgba(255,255,255,0.16)" stroke-width="3" stroke-linecap="round"/>
      <path d="M 160 148 A 75 75 0 0 1 100 175" fill="none" stroke="rgba(255,255,255,0.08)" stroke-width="3" stroke-linecap="round"/>
      <circle cx="100" cy="100" r="34" fill="{{LABEL}}"/><circle cx="100" cy="100" r="30" fill="none" stroke="rgba(255,255,255,0.25)" stroke-width="0.8"/>
      <circle cx="100" cy="100" r="3.2" fill="#090B0C"/>
      <path d="M 87.5,113.1 A 9,7 -20 1 1 104.5,106.9 A 9,7 -20 1 1 87.5,113.1 Z M 102.5,76 L 106.1,76 L 106.1,108 L 102.5,108 Z M 106,76 C 111,81 121,83 118,97 C 116,90 112,87.5 106,86 Z" fill="#FFFFFF" opacity="0.92"/></svg>
  </div>
  <div id="info">
    <div id="label"><span id="eq"><i></i><i></i><i></i></span>NOW PLAYING</div>
    <div id="title"></div><div id="artist"></div><div id="album"></div>
    <div id="prog"><div id="bar"><div id="fill"></div></div><div id="times"><span id="tpos"></span><span id="tlen"></span></div></div>
    <div id="state">&#10074;&#10074;&nbsp; PAUSED</div>
    <div id="app"></div>
  </div>
</div>
<div id="idle" class="fill stage"><div id="bigclock"></div><div id="date"></div><div id="nothing">NOTHING PLAYING</div><div id="nothing2">Play some music on the PC and it shows here</div></div>
<div id="vid" class="fill"><div id="banner"><div id="blabel">MUSIC VIDEO</div><div id="btitle"></div><div id="bartist"></div></div><div id="vpaused">&#10074;&#10074;&nbsp; PAUSED</div></div>
<div id="clock"></div>
<script>
var st = null, gotAt = 0, view = '', songKey = '', coverVer = -1, fails = 0, polling = false, pollTimer = null;
// ---- Sound: this PC's sound (a live stream played with Web Audio), or a music file (an audio element) ----
var ac = null, pcOn = false, pcGen = 0, pcBytes = 0, pcNext = 0, pcHeld = null, pcEl = null, pcNote = '';
var player = null, playSeq = -1, fileErr = 0, playBlocked = '';
// A music video's picture plays in a muted video element, kept in step with the audio element that plays its sound
// (on a Chromecast, a video element in DashCast's page shows the picture but its sound isn't heard).
var vplayer = null, vidOn = false, bannerSeq = -1, bannerTimer = null;
// The TV's remote: Play/Pause, Next and Previous presses that reach this page are passed to the PC with the next question
// (rk: a count and what was pressed, so each press is acted on once; kl: the last key seen, to find out what the TV sends).
var keyCount = 0, keyWhat = '', keyLast = '';
function remote(what) { keyCount++; keyWhat = what; pollNow(); }
document.addEventListener('keydown', function (e) {
  var k = e.key || ('code' + e.keyCode);
  keyLast = k;
  if (k === 'MediaPlayPause' || k === 'MediaPlay' || k === 'MediaPause' || k === 'Enter' || k === ' ' || k === 'Play' || k === 'Pause' || e.keyCode === 179 || e.keyCode === 13) { remote('pp'); e.preventDefault(); }
  else if (k === 'MediaTrackNext' || k === 'MediaFastForward' || k === 'ArrowRight' || e.keyCode === 176) { remote('next'); e.preventDefault(); }
  else if (k === 'MediaTrackPrevious' || k === 'MediaRewind' || k === 'ArrowLeft' || e.keyCode === 177) { remote('prev'); e.preventDefault(); }
}, true);
if (navigator.mediaSession && navigator.mediaSession.setActionHandler) {
  try {
    navigator.mediaSession.setActionHandler('play', function () { keyLast = 'session:play'; remote('pp'); });
    navigator.mediaSession.setActionHandler('pause', function () { keyLast = 'session:pause'; remote('pp'); });
    navigator.mediaSession.setActionHandler('nexttrack', function () { keyLast = 'session:next'; remote('next'); });
    navigator.mediaSession.setActionHandler('previoustrack', function () { keyLast = 'session:prev'; remote('prev'); });
  } catch (e) { /* deliberate: this browser has no media keys support */ }
}
function audioCtx() {
  if (!ac) { var AC = window.AudioContext || window.webkitAudioContext; if (!AC) return null; ac = new AC(); }
  if (ac.state === 'suspended' && ac.resume) { try { ac.resume(); } catch (e) { /* best effort: the browser may refuse to resume sound until a click */ } }
  return ac;
}
function pcFeed(bytes, rate, gen) {
  if (gen !== pcGen) return;
  pcBytes += bytes.length;
  // Keep the bytes until there's about 40 ms of sound, then play that piece just after the last one.
  if (pcHeld) { var j = new Uint8Array(pcHeld.length + bytes.length); j.set(pcHeld, 0); j.set(bytes, pcHeld.length); bytes = j; }
  var frames = Math.floor(bytes.length / 4);
  if (frames < rate / 25) { pcHeld = bytes; return; }
  pcHeld = bytes.length > frames * 4 ? bytes.slice(frames * 4) : null;
  var a = audioCtx(); if (!a) return;
  var now = a.currentTime;
  if (pcNext < now + 0.04) pcNext = now + 0.25;       // ran dry (or just started): a small cushion
  if (pcNext > now + 0.9) return;                     // fallen behind: skip a piece to stay about a second behind at most
  var buf = a.createBuffer(2, frames, rate), l = buf.getChannelData(0), r = buf.getChannelData(1);
  var dv = new DataView(bytes.buffer, bytes.byteOffset, frames * 4);
  for (var i = 0; i < frames; i++) { l[i] = dv.getInt16(i * 4, true) / 32768; r[i] = dv.getInt16(i * 4 + 2, true) / 32768; }
  var src = a.createBufferSource(); src.buffer = buf; src.connect(a.destination); src.start(pcNext);
  pcNext += frames / rate;
}
function pcStart(rate) {
  if (pcOn) return;
  pcOn = true; var gen = ++pcGen; pcHeld = null; pcNext = 0;
  var retry = function () { if (pcOn && gen === pcGen) { pcOn = false; setTimeout(function () { if (st && st.sound === 'pc' && gen === pcGen) pcStart(st.rate); }, 1500); } };
  if (window.fetch && window.ReadableStream && audioCtx()) {
    fetch('pcsound?t=' + Date.now()).then(function (res) {
      if (!res.ok || !res.body) { retry(); return; }
      var rd = res.body.getReader(), r = parseInt(res.headers.get('X-Rate'), 10) || rate || 48000;
      var pump = function () {
        rd.read().then(function (x) {
          if (gen !== pcGen) { try { rd.cancel(); } catch (e) { /* best effort: the old download may have finished already */ } return; }
          if (x.done) { retry(); return; }
          pcFeed(x.value, r, gen); pump();
        }, retry);
      };
      pump();
    }, retry);
  } else {
    pcNote = 'wav';
    pcEl = new Audio('pcsound.wav?t=' + Date.now());
    var p = pcEl.play(); if (p && p.catch) p.catch(function (e) { playBlocked = e.name || 'blocked'; });
  }
}
function pcStop() {
  if (!pcOn && !pcEl) return;
  pcOn = false; pcGen++; pcHeld = null;
  if (pcEl) { try { pcEl.pause(); pcEl.src = ''; } catch (e) { /* best effort: stopping the old player */ } pcEl = null; }
}
function fileTick() {
  if (!st || st.sound !== 'files' || !st.seq) { if (player && !player.paused) player.pause(); if (vplayer && !vplayer.paused) vplayer.pause(); return; }
  if (!player) {
    player = new Audio(); player.preload = 'auto';
    player.onended = function () { pollNow(); };
    player.onerror = function () { fileErr = player.error ? player.error.code : 1; pollNow(); };
    // A music video whose picture can't be shown (an error, or no picture after a few seconds): error 5, so it's skipped.
    player.onplaying = function () {
      var seq = playSeq;
      setTimeout(function () {
        if (seq === playSeq && st && st.video && !fileErr && !player.paused && vplayer && vplayer.videoWidth === 0) { fileErr = 5; player.pause(); vplayer.pause(); pollNow(); }
      }, 4000);
    };
  }
  if (!vplayer) {
    vplayer = document.createElement('video'); vplayer.preload = 'auto'; vplayer.muted = true;
    vplayer.setAttribute('muted', ''); vplayer.setAttribute('playsinline', '');
    vplayer.onerror = function () { if (st && st.video && playSeq === st.seq && vplayer.getAttribute('src')) { fileErr = 5; player.pause(); pollNow(); } };
    $('vid').insertBefore(vplayer, $('banner'));
  }
  if (st.seq !== playSeq) {
    playSeq = st.seq; fileErr = 0; playBlocked = '';
    player.src = 'song?s=' + st.seq; try { player.load(); } catch (e) { /* best effort: the player reports its own errors */ }
    if (st.video) { vplayer.src = 'song?s=' + st.seq + '&picture=1'; try { vplayer.load(); } catch (e) { /* best effort: the player reports its own errors */ } }
    else if (vplayer.getAttribute('src')) { vplayer.removeAttribute('src'); try { vplayer.load(); } catch (e) { /* best effort: the player reports its own errors */ } }
  }
  if (st.playing && player.paused && !player.ended && !fileErr) {
    var p = player.play(); if (p && p.catch) p.catch(function (e) { playBlocked = e.name || 'blocked'; });
  }
  if (!st.playing && !player.paused) player.pause();
  syncPicture();
}
function syncPicture() {
  // The picture follows the sound: playing or paused with it, and put back in step if it drifts more than a third of a second.
  if (!vplayer || !player || !st || !st.video || !vplayer.getAttribute('src')) return;
  if (player.paused || player.ended || fileErr) { if (!vplayer.paused) vplayer.pause(); return; }
  if (vplayer.readyState < 1) return;
  var d = vplayer.currentTime - player.currentTime;
  if (Math.abs(d) > 0.35) { try { vplayer.currentTime = player.currentTime + 0.1; } catch (e) { /* best effort: the video may not be ready to jump yet */ } }
  if (vplayer.paused) { var q = vplayer.play(); if (q && q.catch) q.catch(function () { /* deliberate: the browser may refuse to play until a click */ }); }
}
function audioTick() {
  if (st && st.sound === 'pc') pcStart(st.rate); else pcStop();
  fileTick();
}
function report() {
  var q = '&au=' + (ac ? ac.state : 'none') + '&ab=' + pcBytes + '&pb=' + encodeURIComponent(playBlocked) + '&pn=' + pcNote +
          '&rk=' + keyCount + '.' + keyWhat + '&kl=' + encodeURIComponent(keyLast);
  if (player) {
    q += '&fs=' + playSeq + '&ft=' + (player.currentTime || 0).toFixed(2) + '&fd=' + (isFinite(player.duration) ? player.duration.toFixed(2) : 0) +
         '&fe=' + (player.ended ? 1 : 0) + '&fx=' + fileErr + '&fp=' + (player.paused ? 1 : 0) +
         '&ad=' + (typeof player.webkitAudioDecodedByteCount === 'number' ? player.webkitAudioDecodedByteCount : -1) + '&am=' + (player.muted ? 1 : 0) + '&av=' + player.volume;
    if (vplayer) q += '&vt=' + (vplayer.currentTime || 0).toFixed(2) + '&vw=' + (vplayer.videoWidth || 0) + '&vp=' + (vplayer.paused ? 1 : 0);
  } else q += '&fs=0';
  return q;
}
function $(id) { return document.getElementById(id); }
function fmt(s) {
  if (!(s >= 0)) s = 0; s = Math.floor(s);
  var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = s % 60;
  return (h ? h + ':' + (m < 10 ? '0' : '') : '') + m + ':' + (x < 10 ? '0' : '') + x;
}
function show(which) {
  if (view === which) return;
  view = which;
  $('song').style.opacity = which === 'song' ? 1 : 0;
  $('idle').style.opacity = which === 'idle' ? 1 : 0;
}
function setSong(s) {
  var key = s.title + '|' + s.artist + '|' + s.album;
  var swap = function () {
    $('title').textContent = s.title || 'Unknown song';
    $('title').className = (s.title || '').length > 38 ? 'long' : '';
    $('artist').textContent = s.artist || '';
    $('album').textContent = s.album || '';
    setCover(s);
    $('song').style.opacity = 1;
  };
  if (key !== songKey && songKey !== '' && view === 'song') {
    songKey = key; $('song').style.opacity = 0; setTimeout(swap, 600);
  } else { songKey = key; swap(); }
}
function setCover(s) {
  if (s.cover === coverVer) return;
  coverVer = s.cover;
  if (!s.cover) { $('cover').style.display = 'none'; $('record').style.display = 'block'; return; }
  var img = new Image();
  img.onload = function () { $('cover').style.backgroundImage = 'url(cover?v=' + s.cover + ')'; $('cover').style.display = 'block'; $('record').style.display = 'none'; };
  img.onerror = function () { $('cover').style.display = 'none'; $('record').style.display = 'block'; };
  img.src = 'cover?v=' + s.cover;
}
function videoTick(showSong) {
  // A music video: full screen, with the title and artist in a banner for the first few seconds, and a Paused sign.
  var on = st.sound === 'files' && st.video && showSong;
  if (on !== vidOn) { vidOn = on; $('vid').style.opacity = on ? 1 : 0; }
  if (!on) { if (bannerTimer) { clearTimeout(bannerTimer); bannerTimer = null; } $('banner').className = ''; return; }
  $('vid').className = st.playing ? 'fill' : 'fill paused';
  if (bannerSeq !== st.seq && player && playSeq === st.seq && player.currentTime > 0.3) {
    bannerSeq = st.seq;
    $('btitle').textContent = st.title || '';
    $('bartist').textContent = st.artist || '';
    $('banner').className = 'on';
    if (bannerTimer) clearTimeout(bannerTimer);
    bannerTimer = setTimeout(function () { $('banner').className = ''; bannerTimer = null; }, 6500);
  }
}
function tick() {
  if (!st) return;
  syncPicture();

  var showSong = st.has && (st.playing || st.keep || st.pausedFor < 60);
  videoTick(showSong);
  $('clock').style.opacity = st.clock && view === 'song' && !vidOn ? 1 : 0;

  $('clock').textContent = st.time;
  $('bigclock').textContent = st.time; $('date').textContent = st.date;
  if (st.idle) $('nothing2').textContent = st.idle;
  if (!showSong) { show('idle'); return; }
  if (st.key !== songKey) setSong(st); else setCover(st);
  show('song');
  document.body.className = st.playing ? '' : 'paused';
  $('app').textContent = st.from || '';
  var pos = st.pos + (st.playing ? (Date.now() - gotAt) / 1000 : 0), len = st.len;
  if (st.sound === 'files' && player && playSeq === st.seq && player.readyState > 0) {
    pos = player.currentTime;
    if (isFinite(player.duration) && player.duration > 0) len = player.duration;
  }
  if (len > 0) {
    if (pos > len) pos = len;
    $('prog').style.visibility = 'visible';
    $('fill').style.width = (100 * pos / len) + '%';
    $('tpos').textContent = fmt(pos); $('tlen').textContent = fmt(len);
  } else { $('prog').style.visibility = 'hidden'; }
  $('tint').style.background = st.tint ? 'radial-gradient(ellipse 60% 70% at 85% 90%, rgba(' + st.tint + ',.42) 0%, rgba(0,0,0,0) 70%)' : 'none';
  $('tint').style.opacity = st.tint ? 1 : 0;
}
function later(ms) { clearTimeout(pollTimer); pollTimer = setTimeout(poll, ms); }
function pollNow() { if (!polling) later(0); }
function poll() {
  if (polling) return;
  polling = true;
  var x = new XMLHttpRequest();
  x.open('GET', 'state?t=' + Date.now() + report());
  x.timeout = 3000;
  x.onload = function () {
    polling = false;
    try { var s = JSON.parse(x.responseText); s.key = s.title + '|' + s.artist + '|' + s.album; st = s; gotAt = Date.now(); fails = 0; audioTick(); tick(); } catch (e) { /* deliberate: a broken answer is skipped; the next poll tries again */ }
    later(1000);
  };
  x.onerror = x.ontimeout = function () { polling = false; fails++; later(2000); };
  x.send();
}
// Move everything a few pixels now and then, so nothing stays in one place on an OLED screen.
function drift() {
  var dx = Math.round((Math.random() - 0.5) * 2.4 * window.innerWidth / 100), dy = Math.round((Math.random() - 0.5) * 2.4 * window.innerHeight / 100);
  var t = 'translate(' + dx + 'px,' + dy + 'px)';
  $('song').style.transform = t; $('clock').style.transform = t;
  var ix = Math.round((Math.random() - 0.5) * 16 * window.innerWidth / 100), iy = Math.round((Math.random() - 0.5) * 16 * window.innerHeight / 100);
  $('idle').style.transform = 'translate(' + ix + 'px,' + iy + 'px)';
}
setInterval(tick, 250);
setInterval(drift, 60000);
poll();
</script></body></html>
'@

function Get-TvPage {
    <# The TV page with the app's colour worked into it (always dark: it's for a TV in a dim room). #>
    $c = [Windows.Media.ColorConverter]::ConvertFromString($script:AccentColour)
    $map = @{
        BASE  = (Get-Mix $script:AccentColour '#020A0D' 0.16)
        TOP   = (Get-Mix $script:AccentColour '#020A0D' 0.42)
        DEEP  = (Get-Mix $script:AccentColour '#010406' 0.06)
        GLOW  = ('rgba({0},{1},{2},.55)' -f $c.R, $c.G, $c.B)
        LIGHT = (Get-Mix $script:AccentColour '#FFFFFF' 0.4)
        BAR   = (Get-Mix $script:AccentColour '#FFFFFF' 0.7)
        SOFT  = (Get-Mix $script:AccentColour '#FFFFFF' 0.18)
        LABEL = $script:AccentColour
    }
    $page = $script:TvPageTemplate
    foreach ($k in $map.Keys) { $page = $page.Replace("{{$k}}", $map[$k]) }
    return $page
}
#endregion TVPAGE

#region SETTINGS
$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="560" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="A Chromecast that isn't found by itself" Style="{StaticResource Section}"/>
    <TextBlock Text="Only needed if your TV isn't in the list. Its address is in the Google Home app (the TV, Settings, Device information) or in the TV's network settings, such as 192.168.1.50." Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,0,0,8"/>
    <DockPanel>
      <Button x:Name="BtnClearAddress" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Empty the box"/>
      <TextBox x:Name="StAddress" Height="32" ToolTip="The Chromecast's address on your network"/>
    </DockPanel>
    <TextBlock Text="Music videos folder" Style="{StaticResource Section}"/>
    <TextBlock Text="For &quot;Play the music video when there is one&quot;. Videos named Artist - Title, in artist folders or not, such as Music Videos\ABBA\ABBA - Waterloo.mp4." Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,0,0,8"/>
    <DockPanel>
      <Button x:Name="BtnClearVideo" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Empty the box"/>
      <Button x:Name="BtnBrowseVideo" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Pick the folder"/>
      <TextBox x:Name="StVideoFolder" Height="32" ToolTip="The folder your music videos are in (the folders inside it are looked in too)"/>
    </DockPanel>
    <TextBlock Text="Look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts. The TV page is always dark." Foreground="{Soft}" FontSize="12" Margin="0,10,0,0"/>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Settings {
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = "$script:AppName Settings"
    $f = @{}
    foreach ($n in 'StAddress', 'BtnClearAddress', 'StVideoFolder', 'BtnBrowseVideo', 'BtnClearVideo', 'StLight', 'StDark', 'StSystem', 'BtnSave', 'BtnClose', 'StMessage') { $f[$n] = $w.FindName($n) }
    $script:SetForm = $f
    $f.StAddress.Text = $script:Settings.ManualAddress
    $f.StVideoFolder.Text = $script:Settings.VideoFolder
    $f.BtnClearVideo.IsEnabled = [bool]$f.StVideoFolder.Text
    $f.StVideoFolder.Add_TextChanged({ $sf = $script:SetForm; $sf.BtnClearVideo.IsEnabled = [bool]$sf.StVideoFolder.Text; $sf.StMessage.Text = '' })
    $f.BtnClearVideo.Add_Click({ $script:SetForm.StVideoFolder.Clear(); [void]$script:SetForm.StVideoFolder.Focus() })
    $f.BtnBrowseVideo.Add_Click({
            $sf = $script:SetForm
            $d = New-Object HomeTools.FolderDialog
            $d.Description = 'Where are your music videos?'
            $d.SelectedPath = if ($sf.StVideoFolder.Text -and (Test-Path -LiteralPath $sf.StVideoFolder.Text)) { $sf.StVideoFolder.Text } else { [Environment]::GetFolderPath('MyVideos') }
            if ($d.ShowDialog([Windows.Window]::GetWindow($this)) -eq 'OK') { $sf.StVideoFolder.Text = $d.SelectedPath }
        })
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'Light' { $f.StLight.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }
    $f.BtnClearAddress.IsEnabled = [bool]$f.StAddress.Text
    $f.StAddress.Add_TextChanged({ $sf = $script:SetForm; $sf.BtnClearAddress.IsEnabled = [bool]$sf.StAddress.Text; $sf.StMessage.Text = '' })
    $f.BtnClearAddress.Add_Click({ $script:SetForm.StAddress.Clear(); [void]$script:SetForm.StAddress.Focus() })
    $f.BtnClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $f.BtnSave.Add_Click({
            $sf = $script:SetForm
            $addr = $sf.StAddress.Text.Trim()
            $ip = $null
            if ($addr -and -not [Net.IPAddress]::TryParse($addr, [ref]$ip)) {
                $sf.StMessage.Foreground = Get-Brush 'Bad'
                $sf.StMessage.Text = 'That isn''t an address. It looks like 192.168.1.50.'
                return
            }
            $vf = $sf.StVideoFolder.Text.Trim().Trim('"')
            if ($vf -and -not (Test-Path -LiteralPath $vf -PathType Container)) {
                $sf.StMessage.Foreground = Get-Brush 'Bad'
                $sf.StMessage.Text = 'That music videos folder can''t be found.'
                return
            }
            $script:Settings.ManualAddress = $addr
            $newVideos = $vf -ne [string]$script:Settings.VideoFolder
            $script:Settings.VideoFolder = $vf
            $script:Settings.Look = if ($sf.StDark.IsChecked) { 'Dark' } elseif ($sf.StLight.IsChecked) { 'Light' } else { 'System' }
            Save-AppSetting
            Update-CastList
            $msg = 'Saved.'
            if ($newVideos) {
                if (-not $vf) { $script:Settings.PreferVideo = $false; $script:UI.ChkVideo.IsChecked = $false; Save-AppSetting }
                $nv = Update-VideoIndex -Quiet
                if ($vf) { $msg += " Found $nv music video$(if ($nv -ne 1) { 's' })." }
                for ($i = 0; $i -lt $script:Songs.Count; $i++) { Update-SongLine $i }
            }

            if ($script:Settings.Look -ne $script:StartLook) { $msg += ' The new look is used the next time the app starts.' }
            $sf.StMessage.Foreground = Get-Brush 'Good'
            $sf.StMessage.Text = $msg
        })
    [void]$w.ShowDialog()
}
#endregion SETTINGS

#region SOUND
# ---------------------------------------------------------------------------
#  Sound on the TV: Picture only, This PC's sound (captured as it plays and
#  sent to the TV page, which plays it with Web Audio) or My music files (the
#  TV page plays the file itself, from this PC's web server). The TV page says
#  how it's getting on with each /state request (Read-TvReport).
# ---------------------------------------------------------------------------
$script:AudioExtensions = @('.mp3', '.m4a', '.aac', '.flac', '.ogg', '.oga', '.opus', '.wav', '.webm')
# Music videos the TV's web page can play: MP4 (H.264 and AAC, the usual kind), WebM and MKV (VP9, AV1 if the TV has it).
# .webm is in both lists: a WebM file with a picture is a video, one without is a song (Read-SongTag tells which).
$script:VideoExtensions = @('.mp4', '.m4v', '.mov', '.mkv', '.webm')
$script:Songs = New-Object System.Collections.ArrayList
$script:SongView = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:VideoIndex = @{}; $script:VideoIndexFolder = $null; $script:VideoFailed = @{}; $script:CurVideo = $false; $script:SubVideo = $null

$script:Cur = -1; $script:SongSeq = 0; $script:FilePlaying = $false; $script:FilePos = 0.0; $script:FilePosAt = [DateTime]::UtcNow
$script:FileLen = 0.0; $script:FileCover = $null; $script:FileCoverVer = 0; $script:EndedSeq = -1; $script:ErrorSeq = -1; $script:NoSoundSeq = -1; $script:Errors = 0
$script:Order = @(); $script:TagNext = 0; $script:SoundNote = ''; $script:TvHearing = $false; $script:MuteFailed = $false

function Get-SoundMode { return [string]$script:Settings.SoundMode }

function Read-TvReport {
    <# What the TV page last said about its sound, as a hashtable (au: its Web Audio state, ab: bytes of this PC's sound it has had,
       pb: why it wasn't allowed to play, fs/ft/fd/fe/fx: the music file it has, where it's got to, its length, ended, error). #>
    $q = if ($script:CastState -in 'On', 'Connecting') { [NowPlayingTV.CastServer]::Report } else { [NowPlayingTV.CastServer]::LocalReport }
    if (-not $q) { return $null }
    $r = @{}
    foreach ($pair in ($q -split '&')) {
        $kv = $pair -split '=', 2
        if ($kv.Count -eq 2) { $r[$kv[0]] = [Uri]::UnescapeDataString($kv[1]) }
    }
    return $r
}

function ConvertTo-Number([string]$Text) {
    $v = 0.0
    if ([double]::TryParse($Text, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return 0.0
}

function Set-PcMute([bool]$Mute) {
    <# Mutes this PC's speakers while the TV plays their sound, and turns them back on after. Speakers that were already
       muted are left alone, and so never unmuted by the app. MutedByApp is saved, so a crash can be put right at the next start. #>
    try {
        if ($Mute -and -not $script:Settings.MutedByApp -and -not $script:MuteFailed) {
            if (-not [NowPlayingTV.PcSound]::GetMute()) {
                [NowPlayingTV.PcSound]::SetMute($true)
                $script:Settings.MutedByApp = $true; Save-AppSetting
                Write-AppLog 'Muted this PC''s speakers'
            }
        } elseif (-not $Mute -and $script:Settings.MutedByApp) {
            $script:Settings.MutedByApp = $false; Save-AppSetting
            [NowPlayingTV.PcSound]::SetMute($false)
            Write-AppLog 'Turned this PC''s speakers back on'
        }
    } catch {
        $script:MuteFailed = $true
        Write-AppLog "Speakers: $($_.Exception.Message)"
    }
}

function Invoke-TvRemote($Report) {
    <# A press of the TV remote's Play/Pause, Next or Previous that reached the TV page (rk = count.what): acted on once each,
       with My music files. The page only passes on what the TV gives it, so this works on some TVs and not others. #>
    $rk = [string]$Report.rk
    if (-not $rk -or $rk -notmatch '^(\d+)\.(\w*)$') { return }
    $n = [int]$Matches[1]; $what = $Matches[2]
    if ($null -eq $script:RemoteSeen -or $n -lt $script:RemoteSeen) { $script:RemoteSeen = $n; return }   # a new page: start counting from here
    if ($n -eq $script:RemoteSeen) { return }
    $script:RemoteSeen = $n
    Write-AppLog "TV remote: $what (key $($Report.kl))"
    if ((Get-SoundMode) -ne 'Files' -or -not $script:Songs.Count) { return }
    switch ($what) {
        'pp' { Switch-Play }
        'next' { Move-Song 1 }
        'prev' { Move-Song -1 }
    }
}

function Update-Sound {

    <# Called by the timer: listens to this PC's sound while the TV is playing it, follows the music file the TV is playing,
       and mutes or unmutes this PC's speakers. #>
    $mode = Get-SoundMode
    $casting = $script:CastState -in 'Connecting', 'On'
    $wantPc = $casting -and $mode -eq 'PC'
    if ($wantPc -and -not [NowPlayingTV.PcSound]::Started) { [NowPlayingTV.PcSound]::Start(); Write-AppLog 'Sending this PC''s sound to the TV' }
    elseif (-not $wantPc -and [NowPlayingTV.PcSound]::Started) { [NowPlayingTV.PcSound]::Stop(); Write-AppLog 'Stopped sending this PC''s sound' }

    $r = Read-TvReport
    $note = ''
    $script:TvHearing = $false
    if ($script:CastState -eq 'On' -and $r) {
        $since = ([DateTime]::UtcNow - $script:OnSince).TotalSeconds
        if ($mode -eq 'PC') {
            $script:TvHearing = $r.au -eq 'running' -and (ConvertTo-Number $r.ab) -gt 0
            if ($script:TvHearing) { $note = 'The TV is about a second behind this PC.' }
            elseif ($since -gt 8 -and $r.au -eq 'none' -and $r.pn -ne 'wav') { $note = 'The TV can''t play sound from a web page, so only the picture is shown.' }
            elseif ($since -gt 8 -and $r.pb) { $note = "The TV wouldn't start the sound ($($r.pb))." }
            elseif ($since -gt 8 -and $r.au -eq 'suspended') { $note = 'The TV hasn''t started the sound yet.' }
        }
        if ($mode -eq 'Files') { $note = Update-FileFromReport $r }
        Invoke-TvRemote $r

    }
    if ($note -ne $script:SoundNote) { $script:SoundNote = $note; Update-CastUi }
    Set-PcMute ($wantPc -and $script:Settings.MutePc -and $script:TvHearing)
}

function Set-SoundMode([string]$Mode) {
    <# The Sound on the TV choice: saved, shown, and carried out straight away if the TV is showing the song. #>
    $old = Get-SoundMode
    $script:Settings.SoundMode = $Mode
    Save-AppSetting
    $ui = $script:UI
    $ui.ChkMute.Visibility = if ($Mode -eq 'PC') { 'Visible' } else { 'Collapsed' }
    Set-FilesPanel ($Mode -eq 'Files')
    if ($Mode -eq 'Files' -and $old -ne 'Files') {
        if ($script:Cur -lt 0 -and $script:Songs.Count) { $script:Cur = [Math]::Min([Math]::Max(0, [int]$script:Settings.SongIndex), $script:Songs.Count - 1) }
        if ($script:Cur -ge 0) { Start-Song $script:Cur -Play:($script:CastState -eq 'On') }
    }
    if ($Mode -ne 'Files') { $script:FilePlaying = $false }
    $script:SoundNote = ''
    Update-PlayButton
    Update-CastUi
    Update-Sound
}

function Set-FilesPanel([bool]$Show) {
    <# The MY MUSIC FILES list beside the song: the window widens to make room for it, and goes back when it's hidden. #>
    $w = $script:Window
    $panel = $script:UI.FilesPanel
    $want = if ($Show) { 'Visible' } else { 'Collapsed' }
    if ($panel.Visibility -eq $want) { return }
    $panel.Visibility = $want
    if ($w.WindowState -ne 'Normal' -or -not $w.IsLoaded) { return }
    $area = [Windows.SystemParameters]::WorkArea
    if ($Show -and $w.ActualWidth -lt 1240) {
        $script:NarrowWidth = $w.ActualWidth
        $w.Width = [Math]::Min(1240, $area.Width)
        if ($w.Left + $w.Width -gt $area.Right) { $w.Left = [Math]::Max($area.Left, $area.Right - $w.Width) }
    } elseif (-not $Show -and $script:NarrowWidth) {
        $w.Width = $script:NarrowWidth; $script:NarrowWidth = $null
    }
}

# ---- My music files ----
function New-SongItem([string]$Path, [string]$Kind) {
    <# A line in the list: a song, or a music video (Kind 'Video'). Without a kind, the file's type says (a .webm is checked later). #>
    if (-not $Kind) {
        $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
        $Kind = if ($script:VideoExtensions -contains $ext -and $ext -ne '.webm') { 'Video' } else { 'Song' }
    }
    return [pscustomobject]@{ Path = $Path; Name = [IO.Path]::GetFileNameWithoutExtension($Path); Title = ''; Artist = ''; Album = ''; Length = 0.0; Tagged = $false; Kind = $Kind }
}

function Get-SongText([int]$Index) {
    <# What the list shows for a line: a note (song), a film (music video) or both (a song whose music video is played), and the name. #>
    $s = $script:Songs[$Index]
    $name = if ($s.Title) { $s.Title } else { $s.Name }
    if ($s.Artist) { $name += "  " + [char]0x2013 + "  $($s.Artist)" }
    $mark = if ($Index -eq $script:Cur) { [string][char]0x25B6 + '  ' } else { '' }
    $icon = if ($s.Kind -eq 'Video') { [string][char]0xE714 }
            elseif ($s.Tagged -and (Get-SongVideo $s)) { [string][char]0xE8D6 + ' ' + [char]0xE714 }
            else { [string][char]0xE8D6 }
    return [pscustomobject]@{ Text = "$mark$($Index + 1).  $name"; Icon = $icon }
}

function Update-SongList {
    <# Fills the list again (after songs are added or removed). #>
    $script:TagNext = 0
    $script:SongView.Clear()
    for ($i = 0; $i -lt $script:Songs.Count; $i++) { $script:SongView.Add((Get-SongText $i)) }
    Update-SongCount
}

function Update-SongCount {
    $n = $script:Songs.Count
    $v = @($script:Songs | Where-Object { $_.Kind -eq 'Video' }).Count
    $parts = @()
    if ($n - $v -or -not $v) { $parts += $(if ($n - $v -eq 1) { '1 song' } else { "$($n - $v) songs" }) }
    if ($v) { $parts += $(if ($v -eq 1) { '1 video' } else { "$v videos" }) }
    $script:UI.TxtSongCount.Text = $parts -join ', '
    $has = $n -gt 0
    foreach ($b in 'BtnRemove', 'BtnRemoveFolder', 'BtnClearList', 'BtnPrev', 'BtnNext') { $script:UI[$b].IsEnabled = $has }
    $script:UI.BtnPlay.IsEnabled = $has
}

function Update-SongLine([int]$Index) {
    if ($Index -ge 0 -and $Index -lt $script:SongView.Count) { $script:SongView[$Index] = Get-SongText $Index }
}

function Read-SongTag($Song) {
    <# The title, artist, album and length from the file's own tags (through Windows' file properties).
       A music video's artist and title come from its name ("Artist - Title"), as music video folders are named that way. #>
    if ($Song.Tagged) { return }
    $Song.Tagged = $true
    try {
        if (-not $script:Shell) { $script:Shell = New-Object -ComObject Shell.Application }
        $folder = $script:Shell.NameSpace([IO.Path]::GetDirectoryName($Song.Path))
        $item = if ($folder) { $folder.ParseName([IO.Path]::GetFileName($Song.Path)) }
        if ($item) {
            $t = $item.ExtendedProperty('System.Title'); $a = $item.ExtendedProperty('System.Music.Artist')
            $aa = $item.ExtendedProperty('System.Music.AlbumArtist'); $al = $item.ExtendedProperty('System.Music.AlbumTitle')
            $d = $item.ExtendedProperty('System.Media.Duration')
            if ($t) { $Song.Title = [string]$t }
            if ($a) { $Song.Artist = (@($a) | ForEach-Object { [string]$_ }) -join ', ' } elseif ($aa) { $Song.Artist = [string]$aa }
            if ($al) { $Song.Album = [string]$al }
            if ($d) { $Song.Length = [double][uint64]$d / 10000000 }
            if ($Song.Kind -ne 'Video' -and [IO.Path]::GetExtension($Song.Path) -eq '.webm') {
                $fw = $item.ExtendedProperty('System.Video.FrameWidth')
                if ($fw -and [int]$fw -gt 0) { $Song.Kind = 'Video' }
            }
        }
    } catch { Write-AppLog "Tags of $($Song.Path): $($_.Exception.Message)" }
    if ($Song.Kind -eq 'Video') {
        $v = ConvertFrom-VideoName $Song.Path
        if ($v.Artist -and $v.Title) { $Song.Artist = $v.Artist; $Song.Title = $v.Title }
        elseif (-not $Song.Title) { $Song.Title = $v.Title }
    }
}

# ---- Music videos: matching a song to its video (the same rules as Music Video Finder) ----
function Get-MainArtist([string]$Artist) {
    <# "Artist feat. Someone" -> "Artist" (ft., featuring, with, vs. and x too; and the first of "A; B" or "A / B"). #>
    $a = ([regex]::Split([string]$Artist, '\s+(?:feat\.?|ft\.?|featuring|with|vs\.?|x)\s+', 'IgnoreCase'))[0]
    return ([regex]::Split($a, '\s*[;/]\s*'))[0].Trim()
}

function Remove-Accent([string]$Text) {
    return ([string]$Text).Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', ''
}

function Get-ArtistKey([string]$Artist) {
    <# "The Beatles" and "Beatles", "Simon & Garfunkel" and "Simon and Garfunkel" give the same key. #>
    $s = (Remove-Accent (Get-MainArtist $Artist)).ToLowerInvariant()
    $s = $s -replace '&', ' and ' -replace '\+', ' and '
    $s = $s -replace '^the\s+', '' -replace ',\s*the$', ''
    return $s -replace '[^a-z0-9]+', ''
}

function Get-TitleKey([string]$Title) {
    <# "Don't Stop Me Now (Remastered 2011)" and "Don't Stop Me Now" give the same key: version and upload notes are left out. #>
    $s = Remove-Accent $Title
    $s = $s -replace '\s*[(\[{][^)\]}]*(remaster|official|video|audio|lyric|hd|hq|4k|1080p|720p|single|edit|version|mono|stereo|explicit|clean|bonus|deluxe|live|mix)[^)\]}]*[)\]}]', ''
    $s = $s -replace '\s*[(\[]?\s*(?:feat\.?|ft\.?|featuring)\s+[^)\]]*[)\]]?', ''
    $s = $s -replace '\s+-\s+.*(remaster|version|edit|mix|mono|stereo|live).*$', ''
    $s = $s.ToLowerInvariant() -replace '&', ' and '
    return $s -replace '[^a-z0-9]+', ''
}

function Get-MatchKey([string]$Artist, [string]$Title) { return "$(Get-ArtistKey $Artist)|$(Get-TitleKey $Title)" }

function ConvertFrom-VideoName([string]$Path, [string]$Root) {
    <# A music video's artist and title from its name: "Artist - Title.mp4", usually in an "Artist" folder (whose spelling wins).
       With -Root (the music videos folder), a file in an artist folder with no " - " takes the folder's name as its artist. #>
    $base = [IO.Path]::GetFileNameWithoutExtension($Path)
    $dir = [IO.Path]::GetDirectoryName($Path)
    $folder = [IO.Path]::GetFileName($dir)
    $inArtist = -not $Root -or -not $dir.TrimEnd('\').Equals($Root.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
    $dash = $base.IndexOf(' - ')
    if ($dash -gt 0) {
        $a = $base.Substring(0, $dash).Trim(); $t = $base.Substring($dash + 3).Trim()
        if ($inArtist -and $folder -and (Get-ArtistKey $a) -eq (Get-ArtistKey $folder)) { $a = $folder }
        return @{ Artist = $a; Title = $t }
    }
    if ($Root -and $inArtist) { return @{ Artist = $folder; Title = $base.Trim() } }
    return @{ Artist = ''; Title = $base.Trim() }
}

function Update-VideoIndex([switch]$Quiet) {
    <# Looks through the music videos folder (and the folders inside it) and remembers each video by its artist and title. #>
    $root = [string]$script:Settings.VideoFolder
    $script:VideoIndex = @{}; $script:VideoIndexFolder = $root; $script:VideoFailed = @{}
    if (-not $root) { return 0 }
    if (-not (Test-Path -LiteralPath $root -PathType Container)) {
        if (-not $Quiet) { Set-Status "The music videos folder ($root) can't be found. Is the drive plugged in? Settings has the folder." 'Warn' }
        return 0
    }
    $cursor = if ($script:Window) { $script:Window.Cursor }
    if ($script:Window) { $script:Window.Cursor = [Windows.Input.Cursors]::Wait }
    try {
        $files = Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $script:VideoExtensions -contains $_.Extension.ToLowerInvariant() -and $_.FullName -notmatch '\\_(Replaced|Playlists)\\' }
        foreach ($f in $files) {
            $v = ConvertFrom-VideoName $f.FullName $root
            if (-not $v.Title) { continue }
            $k = Get-MatchKey $v.Artist $v.Title
            # Two copies of one video: the bigger file is usually the better one.
            if (-not $script:VideoIndex.ContainsKey($k) -or $f.Length -gt $script:VideoIndex[$k].Length) { $script:VideoIndex[$k] = $f }
        }
    } finally { if ($script:Window) { $script:Window.Cursor = $cursor } }
    $n = $script:VideoIndex.Count
    Write-AppLog "Music videos folder ${root}: $n videos"
    if (-not $Quiet) { Set-Status $(if ($n) { "Found $n music video$(if ($n -ne 1) { 's' }) in $(Split-Path -Leaf $root)." } else { "No music videos were found in $(Split-Path -Leaf $root)." }) }
    return $n
}

function Get-SongVideo($Song) {
    <# The music video to play for a song, when "Play the music video when there is one" is ticked and there is one; otherwise $null. #>
    if (-not $script:Settings.PreferVideo -or $Song.Kind -eq 'Video' -or -not $script:VideoIndex.Count) { return $null }
    $artist = $Song.Artist; $title = $Song.Title
    if (-not $artist -or -not $title) { $v = ConvertFrom-VideoName $Song.Path; if (-not $artist) { $artist = $v.Artist }; if (-not $title) { $title = $v.Title } }
    if (-not $artist -or -not $title) { return $null }
    $f = $script:VideoIndex[(Get-MatchKey $artist $title)]
    if (-not $f -or $script:VideoFailed[$f.FullName]) { return $null }
    return $f.FullName
}


function Read-SongTagLater {
    <# Called by the timer: reads the tags of a few more songs in the list, so their titles and artists show. #>
    $n = $script:Songs.Count
    $done = 0
    while ($script:TagNext -lt $n -and $done -lt 6) {
        $i = $script:TagNext++
        if ($script:Songs[$i].Tagged) { continue }
        Read-SongTag $script:Songs[$i]; Update-SongLine $i; $done++
    }
}

function Get-SongCover([string]$Path, [switch]$Video) {
    <# The song's cover: the picture inside the file (as Windows' own music thumbnail gives it), or the folder's cover picture.
       For a music video, a picture from the video (Windows' own video thumbnail). #>
    try {
        if (-not $script:WinRt) {
            Add-Type -AssemblyName System.Runtime.WindowsRuntime
            $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
                $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
            $inputType = [Windows.Storage.Streams.IInputStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
            $script:WinRt = @{
                AsTask   = $asTask
                File     = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
                Thumb    = [Windows.Storage.FileProperties.StorageItemThumbnail, Windows.Storage, ContentType = WindowsRuntime]
                Mode     = [Windows.Storage.FileProperties.ThumbnailMode, Windows.Storage, ContentType = WindowsRuntime]
                AsStream = [System.IO.WindowsRuntimeStreamExtensions].GetMethod('AsStreamForRead', [type[]]@($inputType))
            }
        }
        $w = $script:WinRt
        $t1 = $w.AsTask.MakeGenericMethod($w.File).Invoke($null, @($w.File::GetFileFromPathAsync($Path)))
        if (-not $t1.Wait(3000)) { throw 'Windows took too long to open the file.' }
        $mode = if ($Video) { $w.Mode::VideosView } else { $w.Mode::MusicView }
        $t2 = $w.AsTask.MakeGenericMethod($w.Thumb).Invoke($null, @($t1.Result.GetThumbnailAsync($mode, 600)))
        if (-not $t2.Wait(4000)) { throw 'Windows took too long to find the cover.' }
        $th = $t2.Result
        if ($th -and "$($th.Type)" -eq 'Image') {
            $ns = $w.AsStream.Invoke($null, @($th))
            try { $ms = New-Object IO.MemoryStream; $ns.CopyTo($ms); return , $ms.ToArray() } finally { $ns.Dispose() }
        }
    } catch { Write-AppLog "Cover of ${Path}: $($_.Exception.Message)" }
    $dir = [IO.Path]::GetDirectoryName($Path)
    foreach ($n in 'cover.jpg', 'folder.jpg', 'front.jpg', 'cover.png', 'folder.png', 'front.png', 'AlbumArtSmall.jpg') {
        $p = Join-Path $dir $n
        if (Test-Path -LiteralPath $p) { try { return , [IO.File]::ReadAllBytes($p) } catch { Write-Verbose 'cover' } }
    }
    return $null
}

function Add-Song([string[]]$Paths, [string]$Kind) {
    <# Adds music files (or, with -Kind Video, music videos; with -Kind Any, either, as in a playlist) to the end of the list
       (not twice, and only kinds the TV can play). Returns how many were added. #>
    $have = @{}
    foreach ($s in $script:Songs) { $have[$s.Path.ToLowerInvariant()] = $true }
    $ok = switch ($Kind) { 'Video' { $script:VideoExtensions } 'Any' { $script:AudioExtensions + $script:VideoExtensions } default { $script:AudioExtensions } }
    $added = 0
    foreach ($p in $Paths) {
        if (-not $p) { continue }
        if ($ok -notcontains [IO.Path]::GetExtension($p).ToLowerInvariant()) { continue }
        if ($have[$p.ToLowerInvariant()]) { continue }
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        $k = if ($Kind -eq 'Video') { 'Video' } else { '' }
        [void]$script:Songs.Add((New-SongItem $p $k)); $have[$p.ToLowerInvariant()] = $true; $added++
    }
    if ($added) {
        if ($script:Cur -lt 0) { $script:Cur = 0; Start-Song 0 -Play:$false }
        $script:Order = @()
        Update-SongList
        Save-AppSetting
    }
    return $added
}

function Get-PlaylistSong([string]$Playlist) {
    <# The music files in an .m3u or .m3u8 playlist (lines that aren't # notes; relative to the playlist's folder). #>
    $base = [IO.Path]::GetDirectoryName($Playlist)
    $enc = if ([IO.Path]::GetExtension($Playlist) -eq '.m3u8') { 'UTF8' } else { 'Default' }
    $raw = [IO.File]::ReadAllBytes($Playlist)
    if ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF) { $enc = 'UTF8' }
    foreach ($line in (Get-Content -LiteralPath $Playlist -Encoding $enc)) {
        $l = $line.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        if ($l -match '^file:///') { try { $l = ([Uri]$l).LocalPath } catch { Write-AppLog "Skipped a playlist line that isn't a usable file address ($l): $($_.Exception.Message)"; continue } }
        elseif ($l -match '^[a-z][a-z0-9+.-]*://') { continue }   # internet streams aren't music files
        try { if (-not [IO.Path]::IsPathRooted($l)) { $l = Join-Path $base $l }; [IO.Path]::GetFullPath($l) } catch { Write-Verbose "bad line $l" }
    }
}

function Get-StartFolder {
    $f = [string]$script:Settings.MusicFolder
    if ($f -and (Test-Path -LiteralPath $f)) { return $f }
    return [Environment]::GetFolderPath('MyMusic')
}

function Add-SongFile {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = 'Add songs'; $d.Multiselect = $true; $d.InitialDirectory = Get-StartFolder
    $d.Filter = 'Music files|' + (($script:AudioExtensions | ForEach-Object { "*$_" }) -join ';') + '|All files|*.*'
    if (-not $d.ShowDialog($script:Window)) { return }
    $script:Settings.MusicFolder = [IO.Path]::GetDirectoryName($d.FileNames[0])
    $n = Add-Song $d.FileNames
    Set-Status $(if ($n) { "Added $n song$(if ($n -ne 1) { 's' })." } else { 'No songs were added: they''re in the list already, or the TV can''t play that kind of file.' })
}

function Add-SongFolder {
    $d = New-Object HomeTools.FolderDialog
    $d.Description = 'Add every music file in a folder'
    $d.SelectedPath = Get-StartFolder
    if ($d.ShowDialog($script:Window) -ne 'OK') { return }
    $script:Settings.MusicFolder = $d.SelectedPath
    Set-Status 'Looking for music files...'
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        $files = @(Get-ChildItem -LiteralPath $d.SelectedPath -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $script:AudioExtensions -contains $_.Extension.ToLowerInvariant() } | Sort-Object FullName | ForEach-Object { $_.FullName })
        $n = Add-Song $files
    } finally { $script:Window.Cursor = $null }
    Set-Status $(if ($n) { "Added $n song$(if ($n -ne 1) { 's' }) from $(Split-Path -Leaf $d.SelectedPath)." } elseif ($files.Count) { 'Those songs are in the list already.' } else { 'No music files the TV can play were found in that folder.' })
}

function Add-SongPlaylist {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = 'Add a playlist'; $d.InitialDirectory = Get-StartFolder
    $d.Filter = 'Playlists (*.m3u, *.m3u8)|*.m3u;*.m3u8|All files|*.*'
    if (-not $d.ShowDialog($script:Window)) { return }
    $script:Settings.MusicFolder = [IO.Path]::GetDirectoryName($d.FileName)
    $list = @(Get-PlaylistSong $d.FileName)
    $n = Add-Song $list -Kind Any
    $missing = @($list | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
    $msg = if ($n) { "Added $n song$(if ($n -ne 1) { 's' }) from the playlist." } else { 'No songs were added from the playlist.' }
    if ($missing) { $msg += " $missing couldn't be found (moved or renamed?)." }
    Set-Status $msg
}

function Get-VideoStartFolder {
    foreach ($f in @([string]$script:Settings.VideoLook, [string]$script:Settings.VideoFolder)) { if ($f -and (Test-Path -LiteralPath $f)) { return $f } }
    return [Environment]::GetFolderPath('MyVideos')
}

function Add-VideoFile {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = 'Add music videos'; $d.Multiselect = $true; $d.InitialDirectory = Get-VideoStartFolder
    $d.Filter = 'Music videos|' + (($script:VideoExtensions | ForEach-Object { "*$_" }) -join ';') + '|All files|*.*'
    if (-not $d.ShowDialog($script:Window)) { return }
    $script:Settings.VideoLook = [IO.Path]::GetDirectoryName($d.FileNames[0])
    $n = Add-Song $d.FileNames -Kind Video
    Set-Status $(if ($n) { "Added $n music video$(if ($n -ne 1) { 's' })." } else { 'No videos were added: they''re in the list already, or the TV can''t play that kind of file.' })
}

function Add-VideoFolder {
    $d = New-Object HomeTools.FolderDialog
    $d.Description = 'Add every music video in a folder'
    $d.SelectedPath = Get-VideoStartFolder
    if ($d.ShowDialog($script:Window) -ne 'OK') { return }
    $script:Settings.VideoLook = $d.SelectedPath
    Set-Status 'Looking for music videos...'
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        $files = @(Get-ChildItem -LiteralPath $d.SelectedPath -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $script:VideoExtensions -contains $_.Extension.ToLowerInvariant() -and $_.FullName -notmatch '\\_(Replaced|Playlists)\\' } |
            Sort-Object FullName | ForEach-Object { $_.FullName })
        $n = Add-Song $files -Kind Video
    } finally { $script:Window.Cursor = $null }
    Set-Status $(if ($n) { "Added $n music video$(if ($n -ne 1) { 's' }) from $(Split-Path -Leaf $d.SelectedPath)." } elseif ($files.Count) { 'Those videos are in the list already.' } else { 'No music videos the TV can play were found in that folder (MP4, M4V, MOV, MKV or WebM).' })
}

function Set-PreferVideo([bool]$On) {
    <# The "Play the music video when there is one" tick. The first time, it asks where the music videos are. #>
    if ($On -and -not $script:Settings.VideoFolder) {
        $d = New-Object HomeTools.FolderDialog
        $d.Description = 'Where are your music videos? (Pick the folder with them in, such as Music Videos)'
        $d.SelectedPath = [Environment]::GetFolderPath('MyVideos')
        if ($d.ShowDialog($script:Window) -ne 'OK') { $script:UI.ChkVideo.IsChecked = $false; return }
        $script:Settings.VideoFolder = $d.SelectedPath
    }
    $script:Settings.PreferVideo = $On
    Save-AppSetting
    if ($On) {
        # Looked through afresh each time it's ticked, so videos added since are found.
        $n = Update-VideoIndex -Quiet
        Set-Status $(if ($n) { "Songs with a music video play the video: $n video$(if ($n -ne 1) { 's' }) found in $(Split-Path -Leaf $script:Settings.VideoFolder)." }
                     elseif (Test-Path -LiteralPath $script:Settings.VideoFolder) { "No music videos were found in $(Split-Path -Leaf $script:Settings.VideoFolder). Settings has the folder." }
                     else { "The music videos folder ($($script:Settings.VideoFolder)) can't be found. Is the drive plugged in? Settings has the folder." }) $(if ($n) { 'Soft' } else { 'Warn' })
    } else { Set-Status 'Songs play as songs again.' }

    for ($i = 0; $i -lt $script:Songs.Count; $i++) { Update-SongLine $i }
    # The song waiting to play changes straight away; one already playing carries on, and the next one follows the tick.
    if ($script:Cur -ge 0 -and -not ($script:FilePlaying -and $script:CastState -eq 'On')) { Start-Song $script:Cur }
}

function Get-PickedSong {
    <# The positions of the songs picked in the list, lowest first. #>
    return @($script:UI.LstSongs.SelectedItems | ForEach-Object { $script:SongView.IndexOf($_) } | Where-Object { $_ -ge 0 } | Sort-Object)
}

function Remove-SongAt([int[]]$Indexes) {
    <# Takes songs out of the list (never deletes files). If the one playing goes, the next one in the list takes its place. #>
    if (-not $Indexes.Count) { return }
    $wasCur = $script:Cur
    $curGone = $Indexes -contains $wasCur
    $before = @($Indexes | Where-Object { $_ -lt $wasCur }).Count
    foreach ($i in ($Indexes | Sort-Object -Descending)) { $script:Songs.RemoveAt($i) }
    $script:Order = @()
    if (-not $script:Songs.Count) {
        $script:Cur = -1; $script:FilePlaying = $false; $script:SongSeq++; [NowPlayingTV.CastServer]::SetSong($null)
        $script:CurVideo = $false; $script:SubVideo = $null
        $script:FileCover = $null; $script:FileCoverVer = 0
    } elseif ($curGone) {
        $script:Cur = [Math]::Min($wasCur - $before, $script:Songs.Count - 1)
        Start-Song $script:Cur -Play:($script:FilePlaying -and $script:CastState -eq 'On')
    } else { $script:Cur = $wasCur - $before }
    $script:Settings.SongIndex = [Math]::Max(0, $script:Cur)
    Update-SongList
    Update-PlayButton
    Save-AppSetting
}

function Reset-PlayOrder {
    <# The order the list plays in: as it is, or shuffled (starting from the song playing now). #>
    $n = $script:Songs.Count
    if (-not $n) { $script:Order = @(); return }
    $all = 0..($n - 1)
    if (-not $script:Settings.Shuffle) { $script:Order = $all; return }
    $rest = @($all | Where-Object { $_ -ne $script:Cur } | Sort-Object { Get-Random })
    $script:Order = if ($script:Cur -ge 0 -and $script:Cur -lt $n) { @($script:Cur) + $rest } else { $rest }
}

function Get-NextSong([int]$Step) {
    <# The song before or after the one playing (in the shuffled order if Shuffle is ticked), or -1 at either end. #>
    if (-not $script:Songs.Count) { return -1 }
    if (@($script:Order).Count -ne $script:Songs.Count) { Reset-PlayOrder }
    $at = [array]::IndexOf([int[]]$script:Order, [int]$script:Cur)
    if ($at -lt 0) { Reset-PlayOrder; $at = [array]::IndexOf([int[]]$script:Order, [int]$script:Cur) }
    $j = $at + $Step
    if ($j -lt 0 -or $j -ge $script:Order.Count) { return -1 }
    return [int]$script:Order[$j]
}

function Start-Song([int]$Index, [switch]$Play) {
    <# Makes a song the one the TV plays (from the start); with -Play it starts playing straight away. #>
    if ($Index -lt 0 -or $Index -ge $script:Songs.Count) { return }
    $old = $script:Cur
    $script:Cur = $Index; $script:Settings.SongIndex = $Index
    $s = $script:Songs[$Index]
    Read-SongTag $s
    $script:SongSeq++
    # A music video in the list, or a song played as its music video (when the tick's on and there is one).
    $script:SubVideo = Get-SongVideo $s
    $script:CurVideo = $s.Kind -eq 'Video' -or [bool]$script:SubVideo
    $file = if ($script:SubVideo) { $script:SubVideo } else { $s.Path }
    $script:FilePos = 0.0; $script:FilePosAt = [DateTime]::UtcNow; $script:FileLen = $(if ($script:SubVideo) { 0.0 } else { $s.Length })
    $script:FilePlaying = [bool]$Play
    $script:FileCover = if ($s.Kind -eq 'Video') { Get-SongCover $s.Path -Video } else { Get-SongCover $s.Path }
    $script:FileCoverVer = if ($script:FileCover) { 100000 + $script:SongSeq } else { 0 }
    [NowPlayingTV.CastServer]::SetSong($file)
    if ($script:SubVideo) { Write-AppLog "Playing the music video for $($s.Path): $file" }

    if ($old -ne $Index) { Update-SongLine $old }
    Update-SongLine $Index
    if ($script:UI) { $script:UI.LstSongs.ScrollIntoView($script:SongView[$Index]) }
    Update-PlayButton
}

function Move-Song([int]$Step, [switch]$Auto) {
    <# Next (1) or Previous (-1). Previous goes back to the start of the song first, if it's been playing a few seconds. #>
    if ($Step -lt 0 -and (Get-SongPosition (Get-FilesNow)) -gt 4) { Start-Song $script:Cur -Play:($script:CastState -eq 'On'); return }
    $i = Get-NextSong $Step
    if ($i -lt 0) {
        if ($Auto) { $script:FilePlaying = $false; Update-PlayButton; Set-Status 'That was the last song in the list.' }
        elseif ($Step -lt 0) { Start-Song $script:Cur -Play:($script:CastState -eq 'On') }
        else { Set-Status 'That''s the last song in the list.' }
        return
    }
    Start-Song $i -Play:($script:CastState -eq 'On')
}

function Switch-Play {
    <# Play / Pause. Play shows the song on the TV first if it isn't there yet (and starts playing once it is). #>
    if (-not $script:Songs.Count) { return }
    if ((Get-SoundMode) -ne 'Files') { $script:UI.RbFiles.IsChecked = $true }
    if ($script:CastState -ne 'On') {
        $script:PlayWhenOn = $true
        if ($script:CastState -notin 'Checking', 'Asking', 'Connecting') { Start-Show }
        return
    }
    if (-not $script:FilePlaying -and $script:EndedSeq -eq $script:SongSeq) { Start-Song $script:Cur -Play; return }
    $script:FilePlaying = -not $script:FilePlaying
    Update-PlayButton
}

function Update-PlayButton {
    $ui = $script:UI
    if (-not $ui) { return }
    $playing = $script:FilePlaying -and $script:CastState -eq 'On' -and (Get-SoundMode) -eq 'Files'
    $ui.BtnPlay.Content = if ($playing) { [string][char]0xE769 } else { [string][char]0xE768 }
    $ui.BtnPlay.ToolTip = if ($playing) { 'Pause' } else { 'Play on the TV' }
}

function Get-FilesNow {
    <# My music files' song in the same shape as the reader's snapshot of what's playing on the PC. #>
    $i = $script:Cur
    if ($i -lt 0 -or $i -ge $script:Songs.Count) { return @{ Has = $false; At = [DateTime]::UtcNow } }
    $s = $script:Songs[$i]
    $len = if ($script:FileLen -gt 0) { $script:FileLen } else { $s.Length }
    return @{
        Has = $true; Title = $(if ($s.Title) { $s.Title } else { $s.Name }); Artist = $s.Artist; Album = $(if ($s.Kind -eq 'Video') { '' } else { $s.Album }); AlbumArtist = ''; App = ''
        Video = [bool]$script:CurVideo
        Status = $(if ($script:FilePlaying -and $script:CastState -eq 'On') { 'Playing' } else { 'Paused' })
        Length = [double]$len; Pos = [double]$script:FilePos; PosAt = $script:FilePosAt
        Cover = $script:FileCover; CoverVer = $script:FileCoverVer; At = [DateTime]::UtcNow
    }
}

function Get-Now {
    if ((Get-SoundMode) -eq 'Files') { return (Get-FilesNow) }
    return $script:Sync.Now
}

function Update-FileFromReport($Report) {
    <# Follows the music file on the TV: where it's got to, and on to the next song when it ends (or can't be played). Returns a note for the card. #>
    if ([int](ConvertTo-Number $Report.fs) -ne $script:SongSeq -or -not $script:SongSeq) { return '' }
    $pos = ConvertTo-Number $Report.ft
    if ($pos -gt 0 -or -not $script:FilePlaying) { $script:FilePos = $pos; $script:FilePosAt = New-Object DateTime ([NowPlayingTV.CastServer]::ReportAt), ([DateTimeKind]::Utc) }
    $len = ConvertTo-Number $Report.fd
    if ($len -gt 0) { $script:FileLen = $len }
    if ($Report.fx -and $Report.fx -ne '0' -and $script:ErrorSeq -ne $script:SongSeq) {
        $script:ErrorSeq = $script:SongSeq
        $it = $script:Songs[$script:Cur]
        $name = if ($it.Title) { $it.Title } else { $it.Name }

        $why = if ($Report.fx -eq '5') { 'no picture' } else { "error $($Report.fx)" }
        if ($script:SubVideo) {
            # The song's music video wouldn't play: play the song itself instead (and don't try that video again).
            Write-AppLog "The TV couldn't play the music video $script:SubVideo ($why), so the song plays instead"
            $script:VideoFailed[$script:SubVideo] = $true
            Set-Status "The TV couldn't play the music video for $name, so the song is playing instead." 'Warn'
            Start-Song $script:Cur -Play:$script:FilePlaying
            Update-SongLine $script:Cur
            return ''
        }
        $script:Errors++
        Write-AppLog "The TV couldn't play $($script:Songs[$script:Cur].Path) ($why)"

        if ($script:Errors -ge [Math]::Min(5, $script:Songs.Count)) { $script:FilePlaying = $false; Update-PlayButton; Set-Status "The TV couldn't play $name, or the songs before it. Help, MY MUSIC FILES, says which kinds it plays." 'Warn'; return '' }
        Set-Status "The TV couldn't play $name, so it's been skipped." 'Warn'
        Move-Song 1 -Auto
        return ''
    }
    if ($Report.fe -eq '1' -and $script:EndedSeq -ne $script:SongSeq -and $script:FilePlaying) {
        $script:EndedSeq = $script:SongSeq; $script:Errors = 0
        Move-Song 1 -Auto
        return ''
    }
    if ($pos -gt 0) { $script:Errors = 0 }
    # A music video with no sound in the file itself (ad: the sound the TV has played, 0 = none after several seconds; -1 = the TV can't say).
    if ($script:CurVideo -and $pos -gt 6 -and $Report.ad -eq '0' -and $script:NoSoundSeq -ne $script:SongSeq) {
        $script:NoSoundSeq = $script:SongSeq
        $it = $script:Songs[$script:Cur]
        $name = if ($it.Title) { $it.Title } else { $it.Name }
        if ($script:SubVideo) {
            Write-AppLog "The music video $script:SubVideo has no sound, so the song plays instead"
            $script:VideoFailed[$script:SubVideo] = $true
            Set-Status "The music video for $name has no sound, so the song is playing instead." 'Warn'
            Start-Song $script:Cur -Play:$script:FilePlaying
            Update-SongLine $script:Cur
            return ''
        }
        Write-AppLog "The music video $($it.Path) has no sound"
        Set-Status "$name has no sound: the video file itself has none." 'Warn'
    }

    if ($Report.pb -and $script:FilePlaying -and $pos -eq 0) { return "The TV wouldn't start the song ($($Report.pb))." }
    return ''
}
#endregion SOUND

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="900" Height="760" MinWidth="720" MinHeight="660" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,16,22,14">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,14">
      <Image x:Name="ImgLogo" Width="40" Height="40" RenderOptions.BitmapScalingMode="HighQuality" VerticalAlignment="Center"/>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
        <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}" ToolTip="The look, your music videos folder, and a Chromecast's address if it isn't found by itself"/>
        <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}" ToolTip="How it works (F1)"/>
        <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
      </StackPanel>
      <StackPanel VerticalAlignment="Center" Margin="12,0,0,0">
        <TextBlock Text="Now Playing on the TV" FontSize="21" FontWeight="SemiBold"/>
        <TextBlock Text="The song playing on this PC, full screen on your TV" Foreground="{Soft}" FontSize="12.5"/>
      </StackPanel>
    </DockPanel>

    <TextBlock x:Name="TxtStatus" DockPanel.Dock="Bottom" Foreground="{Soft}" FontSize="12.5" Margin="2,10,0,0" TextTrimming="CharacterEllipsis"/>

    <Border DockPanel.Dock="Bottom" Style="{StaticResource Card}" Padding="20,16" Margin="0,14,0,0">
      <StackPanel>
        <TextBlock Text="ON THE TV" Style="{StaticResource Label}" Margin="0,0,0,10"/>
        <DockPanel>
          <TextBlock Text="Show it on:" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <Button x:Name="BtnLookAgain" DockPanel.Dock="Right" Content="Look again" Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Look for Chromecasts on your network again"/>
          <ComboBox x:Name="CmbCast" ToolTip="The TV or Chromecast to show the song on"/>
        </DockPanel>
        <WrapPanel Margin="0,12,0,0">
          <TextBlock Text="Sound on the TV:" VerticalAlignment="Center" Margin="0,0,14,0"/>
          <RadioButton x:Name="RbNone" Content="Picture only" GroupName="Sound" Margin="0,0,20,0" ToolTip="Only the picture goes to the TV: the sound stays on this PC"/>
          <RadioButton x:Name="RbPc" Content="This PC's sound" GroupName="Sound" Margin="0,0,20,0" ToolTip="Whatever this PC plays comes out of the TV too, about a second behind"/>
          <RadioButton x:Name="RbFiles" Content="My music files" GroupName="Sound" Margin="0" ToolTip="The TV plays songs and music videos from your list (on the right) itself"/>
        </WrapPanel>
        <CheckBox x:Name="ChkMute" Content="Mute this PC's speakers while the TV plays the sound" Margin="0,10,0,0" Visibility="Collapsed"
                  ToolTip="So you don't hear it twice. They're turned back on when you click Stop, pick another sound choice or close the app"/>
        <WrapPanel Margin="0,14,0,0">
          <Button x:Name="BtnShow" Content="Show on TV" Style="{StaticResource Accent}" MinWidth="130" ToolTip="Show the song full screen on the TV you picked"/>
          <Button x:Name="BtnTryAgain" Content="Try again" MinWidth="100" Visibility="Collapsed" ToolTip="Put the song back on the TV"/>
          <Button x:Name="BtnStop" Content="Stop" MinWidth="90" IsEnabled="False" ToolTip="Put the TV back to its usual screen"/>
          <Button x:Name="BtnPreview" Content="Preview in browser" ToolTip="Open the TV page in your web browser on this PC"/>
        </WrapPanel>
        <DockPanel Margin="0,14,0,0">
          <Ellipse x:Name="CastDot" Width="10" Height="10" Margin="0,0,9,0" VerticalAlignment="Center" Fill="{Line}"/>
          <TextBlock x:Name="TxtCast" TextWrapping="Wrap" Foreground="{Soft}" VerticalAlignment="Center"/>
        </DockPanel>
        <WrapPanel Margin="0,14,0,0">
          <CheckBox x:Name="ChkKeep" Content="Keep showing the song while it's paused" Margin="0,0,26,4" ToolTip="Untick to show the clock on the TV once a song has been paused for a minute"/>
          <CheckBox x:Name="ChkClock" Content="Clock in the corner" Margin="0,0,0,4" ToolTip="Show the time in the top corner of the TV page"/>
        </WrapPanel>
      </StackPanel>
    </Border>

    <Border Style="{StaticResource Card}" Padding="20">
      <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <DockPanel>
        <Grid DockPanel.Dock="Left" Width="200" Height="200" Margin="0,0,24,0" VerticalAlignment="Center">
          <Viewbox x:Name="Record">
            <Canvas Width="200" Height="200">
              <Ellipse Width="196" Height="196" Canvas.Left="2" Canvas.Top="2" Fill="#14191B"/>
              <Ellipse Width="180" Height="180" Canvas.Left="10" Canvas.Top="10" Stroke="#2A3236" StrokeThickness="1"/>
              <Ellipse Width="160" Height="160" Canvas.Left="20" Canvas.Top="20" Stroke="#2A3236" StrokeThickness="1"/>
              <Ellipse Width="140" Height="140" Canvas.Left="30" Canvas.Top="30" Stroke="#2A3236" StrokeThickness="1"/>
              <Ellipse Width="118" Height="118" Canvas.Left="41" Canvas.Top="41" Stroke="#2A3236" StrokeThickness="1"/>
              <Path Data="M 40,52 A 75,75 0 0 1 100,25" Stroke="#3C474C" StrokeThickness="3" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
              <Ellipse Width="68" Height="68" Canvas.Left="66" Canvas.Top="66" Fill="{Fill}"/>
              <Ellipse Width="6" Height="6" Canvas.Left="97" Canvas.Top="97" Fill="#14191B"/>
              <Path Data="F1 M 87.5,113.1 A 9,7 -20 1 1 104.5,106.9 A 9,7 -20 1 1 87.5,113.1 Z M 102.5,76 L 106.1,76 L 106.1,108 L 102.5,108 Z M 106,76 C 111,81 121,83 118,97 C 116,90 112,87.5 106,86 Z" Fill="#FFFFFF"/>
            </Canvas>
          </Viewbox>
          <Border x:Name="CoverBox" CornerRadius="10" Visibility="Collapsed">
            <Border.Background><ImageBrush x:Name="CoverBrush" Stretch="UniformToFill"/></Border.Background>
          </Border>
        </Grid>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="TxtLabel" Text="PLAYING ON THIS PC" Style="{StaticResource Label}"/>
          <TextBlock x:Name="TxtTitle" FontSize="25" FontWeight="SemiBold" TextWrapping="Wrap" MaxHeight="70" TextTrimming="CharacterEllipsis" Margin="0,6,0,4"/>
          <TextBlock x:Name="TxtArtist" FontSize="17" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="TxtAlbum" Foreground="{Soft}" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
          <StackPanel x:Name="PanelProgress" Margin="0,16,0,0">
            <ProgressBar x:Name="PrgSong"/>
            <DockPanel Margin="0,6,0,0">
              <TextBlock x:Name="TxtLen" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12.5"/>
              <TextBlock x:Name="TxtPos" Foreground="{Soft}" FontSize="12.5"/>
            </DockPanel>
          </StackPanel>
          <TextBlock x:Name="TxtApp" Foreground="{Soft}" FontSize="12.5" Margin="0,10,0,0" TextWrapping="Wrap"/>
        </StackPanel>
      </DockPanel>
      <DockPanel x:Name="FilesPanel" Grid.Column="1" Width="390" Margin="22,0,0,0" Visibility="Collapsed">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
          <TextBlock x:Name="TxtSongCount" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center"/>
          <TextBlock Text="MY MUSIC FILES" Style="{StaticResource Label}" VerticalAlignment="Center"/>
        </DockPanel>
        <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,8">
          <Button x:Name="BtnPrev" Content="&#xE892;" FontFamily="Segoe MDL2 Assets" FontSize="13" Padding="12,7" Margin="0,0,6,0" ToolTip="Previous song (or back to the start of this one)"/>
          <Button x:Name="BtnPlay" Content="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="13" Padding="16,7" Margin="0,0,6,0" Style="{StaticResource Accent}" ToolTip="Play on the TV"/>
          <Button x:Name="BtnNext" Content="&#xE893;" FontFamily="Segoe MDL2 Assets" FontSize="13" Padding="12,7" Margin="0,0,14,0" ToolTip="Next song"/>
          <CheckBox x:Name="ChkShuffle" Content="Shuffle" VerticalAlignment="Center" ToolTip="Play the list in a random order"/>
        </StackPanel>
        <CheckBox x:Name="ChkVideo" DockPanel.Dock="Top" Content="Play the music video when there is one" Margin="0,0,0,8"
                  ToolTip="A song with a music video in your music videos folder (named Artist - Title) plays as its video on the TV. The folder is in Settings"/>
        <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
          <Button x:Name="BtnAddSongs" Content="Add songs" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Add music files to the end of the list"/>
          <Button x:Name="BtnAddFolder" Content="Add folder" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Add every music file in a folder (and the folders inside it)"/>
          <Button x:Name="BtnAddPlaylist" Content="Add playlist" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Add the songs (and videos) in a playlist (.m3u or .m3u8)"/>
          <Button x:Name="BtnAddVideos" Content="Add videos" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Add music videos to the end of the list (MP4, M4V, MOV, MKV or WebM)"/>
          <Button x:Name="BtnAddVideoFolder" Content="Add video folder" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Add every music video in a folder (and the folders inside it)"/>
          <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Take the picked songs out of the list (the files stay where they are)"/>
          <Button x:Name="BtnRemoveFolder" Content="Remove folder" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Take every song from the picked song's folder out of the list (the files stay where they are)"/>
          <Button x:Name="BtnClearList" Content="Clear list" Style="{StaticResource Small}" Margin="0,0,0,6" ToolTip="Empty the list (the files stay where they are)"/>
        </WrapPanel>
        <ListBox x:Name="LstSongs" SelectionMode="Extended" ToolTip="Double-click a song or video to play it on the TV">
          <ListBox.ItemTemplate>
            <DataTemplate>
              <DockPanel>
                <TextBlock Text="{Binding Icon}" FontFamily="Segoe MDL2 Assets" FontSize="12" Width="40" Foreground="{Soft}" VerticalAlignment="Center"/>

                <TextBlock Text="{Binding Text}" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
              </DockPanel>
            </DataTemplate>
          </ListBox.ItemTemplate>
        </ListBox>
      </DockPanel>
      </Grid>
    </Border>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        Set-Status "Something went wrong: $($_.Exception.Message)" 'Bad'
    }
}

# ---- The Chromecast list ----
function New-CastChoice([string]$Name, [string]$Address, [int]$Port, [string]$Note) {
    $item = New-Object Windows.Controls.ComboBoxItem
    $item.Content = if ($Note) { "$Name  ($Note)" } else { $Name }
    $item.Tag = [pscustomobject]@{ Name = $Name; Address = $Address; Port = $Port }
    return $item
}

function Update-CastList {
    <# The drop-down: the Chromecasts found, the one used last time (until it's found), and a typed-in address. #>
    $ui = $script:UI
    $keep = if ($ui.CmbCast.SelectedItem) { $ui.CmbCast.SelectedItem.Tag.Address } else { $script:Settings.CastAddress }
    $script:Filling = $true
    $ui.CmbCast.Items.Clear()
    $seen = @{}
    foreach ($d in @($script:Found)) {
        if (-not $d) { continue }
        [void]$ui.CmbCast.Items.Add((New-CastChoice $d.Name $d.Address $d.Port ''))
        $seen[$d.Address] = $true
    }
    $s = $script:Settings
    # The TV used last time, found at a new address (the router gave it another one): use the new one.
    $moved = @($script:Found) | Where-Object { $_ -and $_.Name -eq $s.CastName -and $_.Address -ne $s.CastAddress } | Select-Object -First 1
    if ($moved -and $keep -eq $s.CastAddress) { $keep = $moved.Address; $seen[$s.CastAddress] = $true }
    if ($s.CastAddress -and -not $seen[$s.CastAddress]) {
        $note = if ([NowPlayingTV.CastClient]::Searching) { 'used last time' } else { 'used last time, not found now' }
        [void]$ui.CmbCast.Items.Add((New-CastChoice $s.CastName $s.CastAddress $s.CastPort $note))
        $seen[$s.CastAddress] = $true
    }
    if ($s.ManualAddress -and -not $seen[$s.ManualAddress]) {
        [void]$ui.CmbCast.Items.Add((New-CastChoice "Chromecast at $($s.ManualAddress)" $s.ManualAddress 8009 ''))
    }
    $pick = $null
    foreach ($it in $ui.CmbCast.Items) { if ($it.Tag.Address -eq $keep) { $pick = $it } }
    if (-not $pick -and $ui.CmbCast.Items.Count) { $pick = $ui.CmbCast.Items[0] }
    $ui.CmbCast.SelectedItem = $pick
    $script:Filling = $false
    Update-CastUi
}

function Start-Search {
    $script:Found = @()
    [NowPlayingTV.CastClient]::BeginDiscover(3000)
    $script:Searching = $true
    $script:UI.BtnLookAgain.IsEnabled = $false
    Update-CastList
}

# ---- Showing it on the TV ----
function Get-PickedCast { if ($script:UI.CmbCast.SelectedItem) { return $script:UI.CmbCast.SelectedItem.Tag } return $null }

function Start-TvServer {
    if (-not [NowPlayingTV.CastServer]::Running) {
        [NowPlayingTV.CastServer]::Page = Get-TvPage
        [void][NowPlayingTV.CastServer]::Start(8781)
        Write-AppLog "TV page server on port $([NowPlayingTV.CastServer]::Port)"
    }
    Update-ServerState
}

function Start-Show {
    <# Show on TV: first ask the Chromecast what it's doing, so a film isn't closed without asking. #>
    $d = Get-PickedCast
    if (-not $d) { [void](Show-AppMessage "No TV to show it on yet. Switch the TV on and click Look again, or type its address in Settings."); return }
    $script:Settings.CastName = $d.Name; $script:Settings.CastAddress = $d.Address; $script:Settings.CastPort = $d.Port
    Save-AppSetting
    [NowPlayingTV.CastClient]::Close()
    $script:CastTarget = $d
    $script:CastState = 'Checking'
    [NowPlayingTV.CastClient]::BeginCheck($d.Address, $d.Port)
    Update-CastUi
}

function Get-RunningApp([string]$StatusJson) {
    <# The app the Chromecast is running, from its status: $null when it's idle (or showing our page). #>
    try { $j = $StatusJson | ConvertFrom-Json } catch { return $null }  # deliberate: an unreadable status counts as idle; this runs on every status check
    foreach ($a in @($j.status.applications)) {
        if (-not $a) { continue }
        if ($a.isIdleScreen -or $a.appId -eq [NowPlayingTV.CastClient]::DashCastApp -or $a.displayName -match '^(Backdrop|Ambient)') { continue }
        return [string]$a.displayName
    }
    return $null
}

function Complete-Check {
    <# The Chromecast has said what it's doing (or couldn't be reached): carry on, ask, or say why not. #>
    $d = $script:CastTarget
    if ([NowPlayingTV.CastClient]::CheckError) {
        $script:CastState = 'Failed'
        $script:CastError = [NowPlayingTV.CastClient]::CheckError
        Write-AppLog "Check failed: $script:CastError"
        Update-CastUi
        return
    }
    $json = [NowPlayingTV.CastClient]::CheckResult
    $app = Get-RunningApp $json
    $standby = $json -match '"isStandBy"\s*:\s*true'
    if ($app -or $standby) {
        $script:CastState = 'Asking'   # the timer keeps running while the question is open: this stops it asking twice
        $q = if ($app) { "$($d.Name) is showing $app right now. Showing the song closes it. Show the song instead?" }
             else { "$($d.Name) seems to be in standby. Showing the song may switch it on. Carry on?" }
        if (-not (Show-AppMessage $q -YesText 'Show the song' -NoText 'Cancel')) {
            $script:CastState = 'Off'
            Update-CastUi
            Set-Status 'Left the TV as it was.'
            return
        }
    }
    try { Start-TvServer }
    catch {
        $script:CastState = 'Failed'; $script:CastError = "The TV page couldn't be started on this PC: $($_.Exception.Message)"
        Update-CastUi; return
    }
    $url = "http://$([NowPlayingTV.CastServer]::LocalAddressFor($d.Address)):$([NowPlayingTV.CastServer]::Port)/"
    Write-AppLog "Casting $url to $($d.Name) at $($d.Address):$($d.Port)"
    [NowPlayingTV.CastServer]::LastRemoteAsk = 0
    [NowPlayingTV.CastClient]::BeginCast($d.Address, $d.Port, $url)
    $script:CastState = 'Connecting'
    $script:CastStarted = [DateTime]::UtcNow
    Update-CastUi
}

function Stop-Show {
    [NowPlayingTV.CastClient]::StopCasting()
    $script:CastState = 'Off'
    $script:FilePlaying = $false; $script:PlayWhenOn = $false
    Update-Sound
    Update-PlayButton
    if (-not $script:Previewing) { [NowPlayingTV.CastServer]::Stop() }
    Update-CastUi
    Set-Status 'The TV is back to its usual screen.'
}

function Update-CastUi {
    <# The ON THE TV card: buttons, the coloured dot and the line saying what's happening. #>
    $ui = $script:UI
    $state = $script:CastState
    $name = if ($script:CastTarget) { $script:CastTarget.Name } else { 'the TV' }
    $busy = $state -in 'Checking', 'Asking', 'Connecting'
    $ui.BtnShow.IsEnabled = (-not $busy) -and [bool]$ui.CmbCast.SelectedItem
    $ui.BtnStop.IsEnabled = $state -in 'Connecting', 'On'
    $ui.BtnTryAgain.Visibility = if ($state -in 'Failed', 'Dropped') { 'Visible' } else { 'Collapsed' }
    $ui.BtnLookAgain.IsEnabled = -not [NowPlayingTV.CastClient]::Searching
    $tone = 'Line'
    $text = switch ($state) {
        'Checking'   { $tone = 'Warn'; "Getting in touch with $name..." }
        'Asking'     { $tone = 'Warn'; "Waiting for your answer..." }
        'Connecting' { $tone = 'Warn'; "Opening the page on $name (this takes a few seconds)..." }
        'On'         {
            $tone = 'Good'
            switch (Get-SoundMode) {
                'PC' { "Showing on $name, with this PC's sound." }
                'Files' { "Playing your music files on $name." }
                default { "Showing on $name. It changes by itself when the song does." }
            }
            if ($script:SoundNote) { ' ' + $script:SoundNote; if ($script:SoundNote -match "wouldn't|can't|hasn't") { $tone = 'Warn' } }
        }
        'Failed'     { $tone = 'Bad'; "Couldn't show it on $name. $script:CastError" }
        'Dropped'    { $tone = 'Bad'; $script:CastError }
        default {
            if ([NowPlayingTV.CastClient]::Searching) { 'Looking for Chromecasts on your network...' }
            elseif ($ui.CmbCast.Items.Count -eq 0) { $tone = 'Warn'; 'No Chromecast was found. Is the TV switched on, and on the same network as this PC? Then click Look again. (Help has more.)' }
            else { $n = @($script:Found).Count; "Not showing on a TV. Found $n Chromecast$(if ($n -ne 1) { 's' }) on your network." }
        }
    }
    $ui.TxtCast.Text = (@($text) -join '')
    $ui.CastDot.Fill = Get-Brush $tone
}

function Update-CastState {
    <# Called by the timer: follows the check, the cast starting, and the TV dropping it. #>
    $state = $script:CastState
    if ($state -eq 'Checking' -and -not [NowPlayingTV.CastClient]::Checking) { Complete-Check; return }
    $cs = [NowPlayingTV.CastClient]::Status
    $name = if ($script:CastTarget) { $script:CastTarget.Name } else { 'The TV' }
    if ($state -eq 'Connecting') {
        if ($cs -eq 'Casting') {
            $script:CastState = 'On'; $script:OnSince = [DateTime]::UtcNow; $script:SoundNote = ''
            if ((Get-SoundMode) -eq 'Files' -and $script:Songs.Count) {
                if ($script:Cur -lt 0) { $script:Cur = 0 }
                Start-Song $script:Cur -Play
            }
            $script:PlayWhenOn = $false
            Update-CastUi; Update-PlayButton; Set-Status "Showing on $name." 'Good'; Write-AppLog 'Casting'; return
        }
        if ($cs -eq 'Failed') {
            $script:CastState = 'Failed'; $script:CastError = [NowPlayingTV.CastClient]::LastError; $script:FilePlaying = $false
            Write-AppLog "Cast failed: $script:CastError"; Update-CastUi; Update-PlayButton; return
        }
    }
    if ($state -eq 'On') {
        $why = $null
        if ($cs -eq 'Replaced') { $why = "$name is showing something else now (it was cast to, or the page was closed with the remote)." }
        elseif ($cs -in 'Disconnected', 'Failed', '') { $why = "$name stopped answering. It may have been switched off, or the network dropped." }
        elseif (([DateTime]::UtcNow.Ticks - [NowPlayingTV.CastClient]::LastHeard) -gt [TimeSpan]::FromSeconds(25).Ticks) { $why = "$name stopped answering. It may have been switched off, or the network dropped." }
        $asked = [NowPlayingTV.CastServer]::LastRemoteAsk
        if (-not $why -and $asked -eq 0 -and ([DateTime]::UtcNow - $script:OnSince).TotalSeconds -gt 15) {
            $why = "$name opened the page viewer but couldn't reach this PC. Windows Firewall may be blocking it: see Help, WINDOWS FIREWALL."
        }
        if (-not $why -and $asked -gt 0 -and ([DateTime]::UtcNow.Ticks - $asked) -gt [TimeSpan]::FromSeconds(30).Ticks) {
            $why = "$name stopped asking for the song. Something else may be on the TV now."
        }
        if ($why) {
            [NowPlayingTV.CastClient]::Close()
            $script:CastState = 'Dropped'; $script:CastError = "$why Click Try again to put it back."; $script:FilePlaying = $false
            Write-AppLog "Dropped: $why"
            Update-CastUi; Update-PlayButton; Update-Sound
            Set-Status 'The TV stopped showing the song.' 'Warn'
        }
    }
}

# ---- What's playing ----
function Get-CoverTint([byte[]]$Bytes) {
    <# The cover's average colour, as "r,g,b", kept fairly dark and not too grey, for the TV page's background. #>
    try {
        $img = New-Object Windows.Media.Imaging.BitmapImage
        $img.BeginInit(); $img.StreamSource = New-Object IO.MemoryStream (, $Bytes); $img.DecodePixelWidth = 24; $img.CacheOption = 'OnLoad'; $img.EndInit()
        $bgra = New-Object Windows.Media.Imaging.FormatConvertedBitmap $img, ([Windows.Media.PixelFormats]::Bgra32), $null, 0
        $w = $bgra.PixelWidth; $h = $bgra.PixelHeight
        $px = New-Object byte[] ($w * $h * 4)
        $bgra.CopyPixels($px, $w * 4, 0)
        $r = 0.0; $g = 0.0; $b = 0.0; $n = 0
        for ($i = 0; $i -lt $px.Length; $i += 4) { $b += $px[$i]; $g += $px[$i + 1]; $r += $px[$i + 2]; $n++ }
        if (-not $n) { return '' }
        $r /= $n; $g /= $n; $b /= $n
        $max = [Math]::Max($r, [Math]::Max($g, $b))
        if ($max -lt 1) { return '' }
        $scale = 170 / $max   # same hue, a fixed brightness
        return ('{0},{1},{2}' -f [int]($r * $scale), [int]($g * $scale), [int]($b * $scale))
    } catch { return '' }  # deliberate: no tint from this cover, so the plain background
}

function Get-SongPosition($Now) {
    <# Where the song has got to now, worked out from when the player last said. #>
    $pos = [double]$Now.Pos
    if ($Now.Status -eq 'Playing' -and $Now.PosAt) { $pos += ([DateTime]::UtcNow - [DateTime]$Now.PosAt).TotalSeconds }
    if ($Now.Length -gt 0) { $pos = [Math]::Min($pos, [double]$Now.Length) }
    return [Math]::Max(0, $pos)
}

function Get-FromText($Now) {
    <# The line under the song: the app playing it, or where it is in My music files. #>
    if ((Get-SoundMode) -eq 'Files') {
        if ($script:Cur -lt 0) { return '' }
        $at = "$($script:Cur + 1) of $($script:Songs.Count)"
        if ($script:Songs[$script:Cur].Kind -eq 'Video') { return "Music video, $at in your list" }
        if ($script:SubVideo) { return "Song $at in your list, playing its music video" }
        return "Song $at, from your music files"
    }
    $app = Get-AppDisplayName $Now.App
    if ($app) { return "From $app" }
    return ''
}

function Update-ServerState {
    <# What the TV page shows next time it asks. #>
    $n = Get-Now
    $mode = Get-SoundMode
    $has = [bool]$n.Has
    $playing = $has -and $n.Status -eq 'Playing'
    $pausedFor = if ($has -and -not $playing -and $script:PausedSince) { ([DateTime]::UtcNow - $script:PausedSince).TotalSeconds } else { 0 }
    $o = [ordered]@{
        has = $has; title = [string]$n.Title; artist = [string]$n.Artist; album = [string]$n.Album
        app = (Get-AppDisplayName $n.App); playing = $playing; pos = $(if ($has) { [Math]::Round((Get-SongPosition $n), 2) } else { 0 })
        len = $(if ($has) { [Math]::Round([double]$n.Length, 2) } else { 0 }); cover = [int]$script:ShownCoverVer; tint = [string]$script:Tint
        keep = [bool]$script:Settings.KeepPaused; clock = [bool]$script:Settings.ShowClock; pausedFor = [int]$pausedFor
        time = (Get-Date).ToString('t'); date = (Get-Date).ToString('dddd d MMMM')
        from = (Get-FromText $n); sound = $mode.ToLowerInvariant(); rate = [NowPlayingTV.PcSound]::Rate
        seq = $(if ($mode -eq 'Files' -and $script:Cur -ge 0) { $script:SongSeq } else { 0 })
        video = ($mode -eq 'Files' -and $has -and [bool]$n.Video)
        idle = $(if ($mode -eq 'Files') { 'Add some songs or music videos in the app on the PC' } else { 'Play some music on the PC and it shows here' })
    }
    [NowPlayingTV.CastServer]::SetState((ConvertTo-Json -InputObject $o -Compress))
}

function Update-NowPlaying {
    <# The PLAYING ON THIS PC card, from the reader's latest snapshot (or the music file the TV plays, with My music files). #>
    $ui = $script:UI
    $n = Get-Now
    $files = (Get-SoundMode) -eq 'Files'
    if ($n.Has -and $n.Status -ne 'Playing') { if (-not $script:PausedSince) { $script:PausedSince = [DateTime]::UtcNow } } else { $script:PausedSince = $null }
    $cv = if ($n.Has) { [int]$n.CoverVer } else { 0 }
    if ($cv -ne $script:ShownCoverVer) {
        $script:ShownCoverVer = $cv
        if ($cv -and $n.Cover) {
            try {
                $img = New-Object Windows.Media.Imaging.BitmapImage
                $img.BeginInit(); $img.StreamSource = New-Object IO.MemoryStream (, [byte[]]$n.Cover); $img.DecodePixelWidth = 400; $img.CacheOption = 'OnLoad'; $img.EndInit(); $img.Freeze()
                $ui.CoverBrush.ImageSource = $img
                $ui.CoverBox.Visibility = 'Visible'; $ui.Record.Visibility = 'Collapsed'
                [NowPlayingTV.CastServer]::SetCover([byte[]]$n.Cover)
                $script:Tint = Get-CoverTint ([byte[]]$n.Cover)
            } catch {
                Write-AppLog "Cover couldn't be shown: $($_.Exception.Message)"
                $script:ShownCoverVer = 0; $ui.CoverBox.Visibility = 'Collapsed'; $ui.Record.Visibility = 'Visible'; $script:Tint = ''
                [NowPlayingTV.CastServer]::SetCover($null)
            }
        } else {
            $ui.CoverBox.Visibility = 'Collapsed'; $ui.Record.Visibility = 'Visible'; $script:Tint = ''
            [NowPlayingTV.CastServer]::SetCover($null)
        }
    }
    if (-not $n.Has -and $files) {
        $ui.TxtLabel.Text = 'MY MUSIC FILES'
        $ui.TxtTitle.Text = 'No songs yet'
        $ui.TxtArtist.Text = 'Add songs, music videos, a folder or a playlist on the right.'
        $ui.TxtAlbum.Text = 'The TV plays them itself, so this PC is free for other things.'; $ui.TxtAlbum.Visibility = 'Visible'
        $ui.PanelProgress.Visibility = 'Collapsed'
        $ui.TxtApp.Text = ''
        return
    }
    if (-not $n.Has) {
        $ui.TxtAlbum.Visibility = 'Visible'
        $ui.TxtLabel.Text = 'PLAYING ON THIS PC'
        $ui.TxtTitle.Text = 'Nothing playing'
        $ui.TxtArtist.Text = 'Play some music on this PC and it shows here.'
        $ui.TxtAlbum.Text = 'Spotify, Media Player, music in a web browser and most other players work.'
        $ui.PanelProgress.Visibility = 'Collapsed'
        $ui.TxtApp.Text = if ($script:Sync.Error) { "Windows' media controls: $($script:Sync.Error)" } else { '' }
        return
    }
    $ui.TxtLabel.Text = if ($files) { if ($script:CastState -ne 'On') { 'READY FOR THE TV' } elseif ($n.Status -eq 'Playing') { 'PLAYING ON THE TV' } else { 'PAUSED ON THE TV' } }
                        elseif ($n.Status -eq 'Playing') { 'PLAYING ON THIS PC' } elseif ($n.Status -eq 'Paused') { 'PAUSED ON THIS PC' } else { 'ON THIS PC' }
    $ui.TxtTitle.Text = if ($n.Title) { $n.Title } else { 'Unknown song' }
    $ui.TxtArtist.Text = [string]$n.Artist
    $ui.TxtAlbum.Text = [string]$n.Album
    $ui.TxtAlbum.Visibility = if ($n.Album) { 'Visible' } else { 'Collapsed' }
    $ui.TxtApp.Text = Get-FromText $n
    if ($n.Length -gt 0) {
        $pos = Get-SongPosition $n
        $ui.PanelProgress.Visibility = 'Visible'
        $ui.PrgSong.Value = 100 * $pos / $n.Length
        $ui.TxtPos.Text = Format-Clock $pos
        $ui.TxtLen.Text = Format-Clock $n.Length
    } else { $ui.PanelProgress.Visibility = 'Collapsed' }
}

function Invoke-Tick {
    if ($script:Searching -and -not [NowPlayingTV.CastClient]::Searching) {
        $script:Searching = $false
        $script:Found = @([NowPlayingTV.CastClient]::Found)
        Write-AppLog "Found $(@($script:Found).Count) Chromecast(s)"
        Update-CastList
    }
    Update-NowPlaying
    if ([NowPlayingTV.CastServer]::Running) { Update-ServerState }
    Update-CastState
    Update-Sound
    if ($script:TagNext -lt $script:Songs.Count) { Read-SongTagLater }
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'CmbCast', 'BtnLookAgain', 'BtnShow', 'BtnTryAgain', 'BtnStop', 'BtnPreview',
                   'CastDot', 'TxtCast', 'ChkKeep', 'ChkClock', 'Record', 'CoverBox', 'CoverBrush', 'TxtLabel', 'TxtTitle', 'TxtArtist', 'TxtAlbum',
                   'PanelProgress', 'PrgSong', 'TxtLen', 'TxtPos', 'TxtApp', 'RbNone', 'RbPc', 'RbFiles', 'ChkMute', 'FilesPanel', 'TxtSongCount',
                   'BtnPrev', 'BtnPlay', 'BtnNext', 'ChkShuffle', 'ChkVideo', 'BtnAddSongs', 'BtnAddFolder', 'BtnAddPlaylist', 'BtnAddVideos', 'BtnAddVideoFolder', 'BtnRemove', 'BtnRemoveFolder',
                   'BtnClearList', 'LstSongs') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Now-Playing-on-the-TV.png'
    $script:CastState = 'Off'; $script:ShownCoverVer = -1; $script:Tint = ''; $script:Found = @()
    $ui.ChkKeep.IsChecked = [bool]$script:Settings.KeepPaused
    $ui.ChkClock.IsChecked = [bool]$script:Settings.ShowClock

    # Sound on the TV, and My music files (the list from last time; songs that have gone are left out).
    if ($script:Settings.MutedByApp) { Set-PcMute $false }   # the app was closed in a hurry while the speakers were muted
    foreach ($p in @($script:Settings.Songs)) { if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { [void]$script:Songs.Add((New-SongItem $p)) } }
    $ui.LstSongs.ItemsSource = $script:SongView
    if ($script:Songs.Count) { $script:Cur = [Math]::Min([Math]::Max(0, [int]$script:Settings.SongIndex), $script:Songs.Count - 1) }
    Update-SongList
    $ui.ChkMute.IsChecked = [bool]$script:Settings.MutePc
    $ui.ChkShuffle.IsChecked = [bool]$script:Settings.Shuffle
    $ui.ChkVideo.IsChecked = [bool]$script:Settings.PreferVideo
    if ($script:Settings.PreferVideo) { [void](Update-VideoIndex -Quiet) }
    switch (Get-SoundMode) {
        'PC' { $ui.RbPc.IsChecked = $true; $ui.ChkMute.Visibility = 'Visible' }
        'Files' {
            $ui.RbFiles.IsChecked = $true; $ui.FilesPanel.Visibility = 'Visible'
            if ($window.Width -lt 1240) { $script:NarrowWidth = $window.Width; $window.Width = [Math]::Min(1240, [Windows.SystemParameters]::WorkArea.Width) }
        }
        default { $ui.RbNone.IsChecked = $true }
    }
    if ((Get-SoundMode) -eq 'Files' -and $script:Cur -ge 0) { Start-Song $script:Cur }
    $ui.RbNone.Add_Checked({ Invoke-Safely { Set-SoundMode 'None' } })
    $ui.RbPc.Add_Checked({ Invoke-Safely { Set-SoundMode 'PC' } })
    $ui.RbFiles.Add_Checked({ Invoke-Safely { Set-SoundMode 'Files' } })
    $ui.ChkMute.Add_Click({ $script:Settings.MutePc = [bool]$script:UI.ChkMute.IsChecked; Save-AppSetting; Invoke-Safely { Update-Sound } })
    $ui.ChkShuffle.Add_Click({ $script:Settings.Shuffle = [bool]$script:UI.ChkShuffle.IsChecked; $script:Order = @(); Save-AppSetting })
    $ui.BtnPlay.Add_Click({ Invoke-Safely { Switch-Play } })
    $ui.BtnNext.Add_Click({ Invoke-Safely { Move-Song 1 } })
    $ui.BtnPrev.Add_Click({ Invoke-Safely { Move-Song -1 } })
    $ui.BtnAddSongs.Add_Click({ Invoke-Safely { Add-SongFile } })
    $ui.BtnAddFolder.Add_Click({ Invoke-Safely { Add-SongFolder } })
    $ui.BtnAddPlaylist.Add_Click({ Invoke-Safely { Add-SongPlaylist } })
    $ui.BtnAddVideos.Add_Click({ Invoke-Safely { Add-VideoFile } })
    $ui.BtnAddVideoFolder.Add_Click({ Invoke-Safely { Add-VideoFolder } })
    $ui.ChkVideo.Add_Click({ Invoke-Safely { Set-PreferVideo ([bool]$script:UI.ChkVideo.IsChecked) } })
    $ui.BtnRemove.Add_Click({
            Invoke-Safely {
                $picked = Get-PickedSong
                if (-not $picked.Count) { Set-Status 'Pick the songs to take out of the list first.'; return }
                Remove-SongAt $picked
                Set-Status "Took $($picked.Count) song$(if ($picked.Count -ne 1) { 's' }) out of the list. The files are still where they were."
            }
        })
    $ui.BtnRemoveFolder.Add_Click({
            Invoke-Safely {
                $picked = Get-PickedSong
                if (-not $picked.Count) { Set-Status 'Pick a song from the folder to take out of the list first.'; return }
                $dir = [IO.Path]::GetDirectoryName($script:Songs[$picked[0]].Path).TrimEnd('\') + '\'
                $gone = @(for ($i = 0; $i -lt $script:Songs.Count; $i++) { if ($script:Songs[$i].Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase)) { $i } })
                Remove-SongAt $gone
                Set-Status "Took $($gone.Count) song$(if ($gone.Count -ne 1) { 's' }) from $(Split-Path -Leaf $dir.TrimEnd('\')) out of the list. The files are still where they were."
            }
        })
    $ui.BtnClearList.Add_Click({
            Invoke-Safely {
                if (-not (Show-AppMessage "Take all $($script:Songs.Count) songs out of the list? The files stay where they are." -YesText 'Clear list' -NoText 'Cancel')) { return }
                Remove-SongAt @(0..($script:Songs.Count - 1))
                Set-Status 'The list is empty. The files are still where they were.'
            }
        })
    $ui.LstSongs.Add_MouseDoubleClick({
            Invoke-Safely {
                $i = $script:SongView.IndexOf($script:UI.LstSongs.SelectedItem)

                if ($i -lt 0) { return }
                if ($script:CastState -eq 'On') { Start-Song $i -Play }
                else { Start-Song $i; Switch-Play }
            }
        })
    $ui.LstSongs.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Delete') { $e.Handled = $true; Invoke-Safely { $p = Get-PickedSong; if ($p.Count) { Remove-SongAt $p } } } })
    Update-PlayButton

    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Invoke-Safely { Show-Help } })
    $ui.BtnAbout.Add_Click({ Invoke-Safely { Show-About -Owner $window } })
    $ui.BtnLookAgain.Add_Click({ Invoke-Safely { Start-Search } })
    $ui.BtnShow.Add_Click({ Invoke-Safely { Start-Show } })
    $ui.BtnTryAgain.Add_Click({ Invoke-Safely { Start-Show } })
    $ui.BtnStop.Add_Click({ Invoke-Safely { Stop-Show } })
    $ui.BtnPreview.Add_Click({
            Invoke-Safely {
                Start-TvServer
                $script:Previewing = $true
                Start-Process "http://localhost:$([NowPlayingTV.CastServer]::Port)/"
                Set-Status 'The TV page is open in your web browser (press F11 there for full screen).'
            }
        })
    $ui.CmbCast.Add_SelectionChanged({
            if ($script:Filling) { return }
            $d = Get-PickedCast
            if ($d) { $script:Settings.CastName = $d.Name; $script:Settings.CastAddress = $d.Address; $script:Settings.CastPort = $d.Port; Save-AppSetting }
            Update-CastUi
        })
    $ui.ChkKeep.Add_Click({ $script:Settings.KeepPaused = [bool]$ui.ChkKeep.IsChecked; Save-AppSetting })
    $ui.ChkClock.Add_Click({ $script:Settings.ShowClock = [bool]$ui.ChkClock.IsChecked; Save-AppSetting })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Invoke-Safely { Show-Help } } })

    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(500)
    $timer.Add_Tick({ try { Invoke-Tick } catch { Write-AppLog "Tick: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Start-Reader
                Update-CastList
                if (-not $env:NPTV_DEMO) { Start-Search }
                Invoke-Tick
                $timer.Start()
                if ($env:NPTV_TEST_HOOK) { . $env:NPTV_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            $timer.Stop()
            if ($script:CastState -in 'On', 'Connecting') { [NowPlayingTV.CastClient]::StopCasting() } else { [NowPlayingTV.CastClient]::Close() }
            [NowPlayingTV.PcSound]::Stop()
            Set-PcMute $false
            [NowPlayingTV.CastServer]::Stop()
            Stop-Reader
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not $env:NPTV_DEMO) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
