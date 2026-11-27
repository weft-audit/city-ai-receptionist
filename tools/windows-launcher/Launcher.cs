using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("SAIG City AI Receptionist")]
[assembly: AssemblyDescription("Windows launcher for the local SAIG Host")]
[assembly: AssemblyCompany("weft-audit")]
[assembly: AssemblyProduct("SAIG City AI Receptionist")]
[assembly: AssemblyCopyright("Copyright weft-audit")]
[assembly: AssemblyVersion("1.1.74.0")]
[assembly: AssemblyFileVersion("1.1.74.0")]

namespace SaigLauncher
{
    internal sealed class TrayApplicationContext : ApplicationContext
    {
        private const string AppUrl = "http://127.0.0.1:8766/";
        private const string HealthUrl = "http://127.0.0.1:8766/health";
        internal const string StopEventName =
            "Local\\SAIGCityAgentWindowsStop";
        private readonly string appRoot;
        private readonly string productVersion;
        private readonly SynchronizationContext uiContext;
        private readonly NotifyIcon trayIcon;
        private readonly EventWaitHandle stopEvent;
        private Process backend;
        private bool exiting;

        public TrayApplicationContext()
        {
            appRoot = AppDomain.CurrentDomain.BaseDirectory;
            productVersion = ReadProductVersion(appRoot);
            uiContext = SynchronizationContext.Current;
            if (uiContext == null)
            {
                uiContext = new WindowsFormsSynchronizationContext();
            }

            Icon icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            if (icon == null)
            {
                icon = SystemIcons.Application;
            }

            ContextMenuStrip menu = new ContextMenuStrip();
            ToolStripMenuItem openItem = new ToolStripMenuItem(
                "\u6253\u5f00 SAIG");
            openItem.Click += delegate { OpenBrowser(); };
            ToolStripMenuItem shortcutItem = new ToolStripMenuItem(
                "\u521b\u5efa\u684c\u9762\u5feb\u6377\u65b9\u5f0f");
            shortcutItem.Click += delegate { CreateDesktopShortcut(); };
            ToolStripMenuItem exitItem = new ToolStripMenuItem(
                "\u9000\u51fa\u5e76\u505c\u6b62\u670d\u52a1");
            exitItem.Click += delegate { ExitApplication(); };
            menu.Items.Add(openItem);
            menu.Items.Add(shortcutItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(exitItem);

            trayIcon = new NotifyIcon();
            trayIcon.Icon = icon;
            trayIcon.Text = "SAIG \u57ce\u5e02 AI \u63a5\u5f85\u5458";
            trayIcon.ContextMenuStrip = menu;
            trayIcon.Visible = true;
            trayIcon.DoubleClick += delegate { OpenBrowser(); };

            Application.ApplicationExit += delegate { StopBackend(); };
            bool stopEventCreated;
            stopEvent = new EventWaitHandle(
                false,
                EventResetMode.AutoReset,
                StopEventName,
                out stopEventCreated);
            ThreadPool.QueueUserWorkItem(delegate
            {
                stopEvent.WaitOne();
                uiContext.Post(delegate { ExitApplication(); }, null);
            });
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    StartBackend();
                }
                catch (Exception error)
                {
                    uiContext.Post(delegate
                    {
                        ShowFatal(
                            "\u542f\u52a8\u5668\u5f02\u5e38\uff1a" +
                            error.Message);
                    }, null);
                }
            });
        }

        private void StartBackend()
        {
            string runningVersion;
            if (TryGetHealthyVersion(out runningVersion))
            {
                if (String.Equals(
                    runningVersion,
                    productVersion,
                    StringComparison.OrdinalIgnoreCase))
                {
                    uiContext.Post(delegate { OnBackendReady(); }, null);
                }
                else
                {
                    uiContext.Post(delegate
                    {
                        ShowFatal(
                            "\u7aef\u53e3 8766 \u4e0a\u8fd0\u884c\u7684\u662f\u53e6\u4e00\u4e2a SAIG \u7248\u672c (" +
                            runningVersion +
                            ")\uff0c\u5f53\u524d\u8fd0\u884c\u5305\u662f " +
                            productVersion +
                            "\u3002\u8bf7\u5148\u4ece\u65e7\u7248\u6258\u76d8\u9000\u51fa\u6216\u6267\u884c --stop\u3002");
                    }, null);
                }
                return;
            }

            string pythonPath = Path.Combine(
                appRoot, "python", "python.exe");
            string releaseScript = Path.Combine(
                appRoot, "tools", "release", "run_release.py");
            if (!File.Exists(pythonPath) || !File.Exists(releaseScript))
            {
                uiContext.Post(delegate
                {
                    ShowFatal(
                        "\u8fd0\u884c\u5305\u4e0d\u5b8c\u6574\u3002" +
                        "\u8bf7\u91cd\u65b0\u89e3\u538b\u6574\u4e2a\u538b\u7f29\u5305\u3002");
                }, null);
                return;
            }

            try
            {
                ProcessStartInfo info = new ProcessStartInfo();
                info.FileName = pythonPath;
                info.Arguments = "\"" + releaseScript + "\"";
                info.WorkingDirectory = appRoot;
                info.UseShellExecute = false;
                info.CreateNoWindow = true;
                info.WindowStyle = ProcessWindowStyle.Hidden;
                info.EnvironmentVariables["PYTHONHOME"] =
                    Path.Combine(appRoot, "python");
                info.EnvironmentVariables["PYTHONPATH"] = "";
                info.EnvironmentVariables["PYTHONNOUSERSITE"] = "1";
                info.EnvironmentVariables["PYTHONUTF8"] = "1";
                info.EnvironmentVariables["SAIG_NO_BROWSER"] = "1";
                info.EnvironmentVariables["SAIG_HOST"] = "127.0.0.1";
                info.EnvironmentVariables["SAIG_PORT"] = "8766";
                info.EnvironmentVariables["SAIG_PRODUCT_VERSION"] =
                    productVersion;

                backend = Process.Start(info);
                if (backend == null)
                {
                    throw new InvalidOperationException("BACKEND_NOT_STARTED");
                }
                backend.EnableRaisingEvents = true;
                backend.Exited += delegate
                {
                    uiContext.Post(delegate { OnBackendExited(); }, null);
                };
            }
            catch (Exception error)
            {
                uiContext.Post(delegate
                {
                    ShowFatal(
                        "\u65e0\u6cd5\u542f\u52a8\u672c\u5730\u670d\u52a1\uff1a" +
                        error.Message);
                }, null);
                return;
            }

            DateTime deadline = DateTime.UtcNow.AddSeconds(45);
            while (DateTime.UtcNow < deadline && !exiting)
            {
                string startedVersion;
                if (
                    TryGetHealthyVersion(out startedVersion) &&
                    String.Equals(
                        startedVersion,
                        productVersion,
                        StringComparison.OrdinalIgnoreCase)
                )
                {
                    uiContext.Post(delegate { OnBackendReady(); }, null);
                    return;
                }
                if (backend == null || backend.HasExited)
                {
                    uiContext.Post(delegate
                    {
                        ShowFatal(
                            "\u672c\u5730\u670d\u52a1\u5df2\u9000\u51fa\u3002" +
                            "\u8bf7\u786e\u8ba4 8766 \u7aef\u53e3\u6ca1\u6709\u88ab\u5360\u7528\u3002");
                    }, null);
                    return;
                }
                Thread.Sleep(250);
            }

            if (!exiting)
            {
                uiContext.Post(delegate
                {
                    ShowFatal(
                        "\u672c\u5730\u670d\u52a1\u542f\u52a8\u8d85\u65f6\u3002" +
                        "\u8bf7\u91cd\u8bd5\u6216\u68c0\u67e5 8766 \u7aef\u53e3\u3002");
                }, null);
            }
        }

        private void OnBackendReady()
        {
            if (exiting)
            {
                return;
            }
            OpenBrowser();
            MaybePromptShortcut();
            trayIcon.BalloonTipTitle =
                "SAIG \u57ce\u5e02 AI \u63a5\u5f85\u5458";
            trayIcon.BalloonTipText =
                "\u670d\u52a1\u5df2\u5728\u672c\u673a\u8fd0\u884c\u3002" +
                "\u53f3\u952e\u6258\u76d8\u56fe\u6807\u53ef\u9000\u51fa\u3002";
            trayIcon.ShowBalloonTip(3000);
        }

        private void OnBackendExited()
        {
            if (!exiting)
            {
                trayIcon.Text = "SAIG \u670d\u52a1\u5df2\u505c\u6b62";
            }
        }

        internal static string ReadProductVersion(string root)
        {
            try
            {
                string path = Path.Combine(root, "VERSION.txt");
                if (!File.Exists(path))
                {
                    return "unknown";
                }
                foreach (string line in File.ReadAllLines(path))
                {
                    if (line.StartsWith(
                        "version=",
                        StringComparison.OrdinalIgnoreCase))
                    {
                        string value = line.Substring("version=".Length).Trim();
                        return value.Length > 0 ? value : "unknown";
                    }
                }
            }
            catch
            {
            }
            return "unknown";
        }

        internal static bool TryGetHealthyVersion(out string productVersion)
        {
            productVersion = "unknown";
            try
            {
                HttpWebRequest request =
                    (HttpWebRequest)WebRequest.Create(HealthUrl);
                request.Proxy = null;
                request.Timeout = 1200;
                request.ReadWriteTimeout = 1200;
                using (HttpWebResponse response =
                    (HttpWebResponse)request.GetResponse())
                using (StreamReader reader = new StreamReader(
                    response.GetResponseStream()))
                {
                    string body = reader.ReadToEnd();
                    if (
                        response.StatusCode != HttpStatusCode.OK ||
                        body.IndexOf(
                            "\"status\":\"ok\"",
                            StringComparison.OrdinalIgnoreCase) < 0
                    )
                    {
                        return false;
                    }
                    int marker = body.IndexOf(
                        "\"product_version\"",
                        StringComparison.OrdinalIgnoreCase);
                    if (marker >= 0)
                    {
                        int colon = body.IndexOf(':', marker);
                        int firstQuote = colon >= 0 ? body.IndexOf('"', colon + 1) : -1;
                        int secondQuote =
                            firstQuote >= 0 ? body.IndexOf('"', firstQuote + 1) : -1;
                        if (firstQuote >= 0 && secondQuote > firstQuote)
                        {
                            productVersion = body.Substring(
                                firstQuote + 1,
                                secondQuote - firstQuote - 1);
                        }
                    }
                    return true;
                }
            }
            catch
            {
                return false;
            }
        }

        private static void OpenBrowser()
        {
            try
            {
                ProcessStartInfo info = new ProcessStartInfo(AppUrl);
                info.UseShellExecute = true;
                Process.Start(info);
            }
            catch (Exception error)
            {
                MessageBox.Show(
                    "\u65e0\u6cd5\u6253\u5f00\u6d4f\u89c8\u5668\uff1a" +
                    error.Message,
                    "SAIG",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
            }
        }

        private void MaybePromptShortcut()
        {
            string shortcutPath = DesktopShortcutPath();
            string markerDirectory = Path.Combine(
                Environment.GetFolderPath(
                    Environment.SpecialFolder.LocalApplicationData),
                "SAIGCityAgent");
            string markerPath = Path.Combine(
                markerDirectory, "shortcut-prompted.flag");
            if (File.Exists(shortcutPath) || File.Exists(markerPath))
            {
                return;
            }

            DialogResult answer = MessageBox.Show(
                "\u662f\u5426\u5728\u684c\u9762\u521b\u5efa " +
                "SAIG \u57ce\u5e02 AI \u63a5\u5f85\u5458\u5feb\u6377\u65b9\u5f0f\uff1f",
                "SAIG",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Question);
            try
            {
                Directory.CreateDirectory(markerDirectory);
                File.WriteAllText(markerPath, DateTime.UtcNow.ToString("o"));
            }
            catch
            {
            }
            if (answer == DialogResult.Yes)
            {
                CreateDesktopShortcut();
            }
        }

        internal static string DesktopShortcutPath()
        {
            return Path.Combine(
                Environment.GetFolderPath(
                    Environment.SpecialFolder.DesktopDirectory),
                "\u57ce\u5e02 AI \u63a5\u5f85\u5458.lnk");
        }

        internal static void CreateDesktopShortcut()
        {
            object shell = null;
            object shortcut = null;
            try
            {
                Type shellType = Type.GetTypeFromProgID("WScript.Shell");
                if (shellType == null)
                {
                    throw new InvalidOperationException(
                        "WINDOWS_SCRIPT_HOST_UNAVAILABLE");
                }
                shell = Activator.CreateInstance(shellType);
                string shortcutPath = DesktopShortcutPath();
                shortcut = shellType.InvokeMember(
                    "CreateShortcut",
                    BindingFlags.InvokeMethod,
                    null,
                    shell,
                    new object[] { shortcutPath });
                Type shortcutType = shortcut.GetType();
                shortcutType.InvokeMember(
                    "TargetPath",
                    BindingFlags.SetProperty,
                    null,
                    shortcut,
                    new object[] { Application.ExecutablePath });
                shortcutType.InvokeMember(
                    "WorkingDirectory",
                    BindingFlags.SetProperty,
                    null,
                    shortcut,
                    new object[] { AppDomain.CurrentDomain.BaseDirectory });
                shortcutType.InvokeMember(
                    "IconLocation",
                    BindingFlags.SetProperty,
                    null,
                    shortcut,
                    new object[] { Application.ExecutablePath + ",0" });
                shortcutType.InvokeMember(
                    "Description",
                    BindingFlags.SetProperty,
                    null,
                    shortcut,
                    new object[] { "SAIG \u57ce\u5e02 AI \u63a5\u5f85\u5458" });
                shortcutType.InvokeMember(
                    "Save",
                    BindingFlags.InvokeMethod,
                    null,
                    shortcut,
                    null);
            }
            catch (Exception error)
            {
                MessageBox.Show(
                    "\u521b\u5efa\u684c\u9762\u5feb\u6377\u65b9\u5f0f\u5931\u8d25\uff1a" +
                    error.Message,
                    "SAIG",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
            }
            finally
            {
                if (shortcut != null && Marshal.IsComObject(shortcut))
                {
                    Marshal.FinalReleaseComObject(shortcut);
                }
                if (shell != null && Marshal.IsComObject(shell))
                {
                    Marshal.FinalReleaseComObject(shell);
                }
            }
        }

        private void ShowFatal(string message)
        {
            MessageBox.Show(
                message,
                "SAIG",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            ExitApplication();
        }

        private void ExitApplication()
        {
            if (exiting)
            {
                return;
            }
            exiting = true;
            StopBackend();
            trayIcon.Visible = false;
            trayIcon.Dispose();
            stopEvent.Dispose();
            ExitThread();
        }

        private void StopBackend()
        {
            try
            {
                if (backend != null && !backend.HasExited)
                {
                    backend.Kill();
                    backend.WaitForExit(5000);
                }
            }
            catch
            {
            }
        }
    }

    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            if (args.Length > 0 &&
                String.Equals(
                    args[0],
                    "--create-shortcut",
                    StringComparison.OrdinalIgnoreCase))
            {
                TrayApplicationContext.CreateDesktopShortcut();
                return;
            }
            if (args.Length > 0 &&
                String.Equals(
                    args[0],
                    "--stop",
                    StringComparison.OrdinalIgnoreCase))
            {
                bool stopEventCreated;
                using (EventWaitHandle stopEvent = new EventWaitHandle(
                    false,
                    EventResetMode.AutoReset,
                    TrayApplicationContext.StopEventName,
                    out stopEventCreated))
                {
                    if (!stopEventCreated)
                    {
                        stopEvent.Set();
                    }
                }
                return;
            }

            bool createdNew;
            using (Mutex mutex = new Mutex(
                true,
                "Local\\SAIGCityAgentWindowsLauncher",
                out createdNew))
            {
                if (!createdNew)
                {
                    string expectedVersion = TrayApplicationContext.ReadProductVersion(
                        AppDomain.CurrentDomain.BaseDirectory);
                    string runningVersion;
                    if (
                        TrayApplicationContext.TryGetHealthyVersion(
                            out runningVersion) &&
                        String.Equals(
                            runningVersion,
                            expectedVersion,
                            StringComparison.OrdinalIgnoreCase)
                    )
                    {
                        try
                        {
                            ProcessStartInfo info =
                                new ProcessStartInfo("http://127.0.0.1:8766/");
                            info.UseShellExecute = true;
                            Process.Start(info);
                        }
                        catch
                        {
                        }
                    }
                    else
                    {
                        MessageBox.Show(
                            "\u5df2\u6709\u53e6\u4e00\u4e2a SAIG \u7248\u672c\u5728\u8fd0\u884c (" +
                            runningVersion +
                            ")\uff0c\u5f53\u524d\u8fd0\u884c\u5305\u662f " +
                            expectedVersion +
                            "\u3002\u8bf7\u5148\u4ece\u65e7\u7248\u6258\u76d8\u9000\u51fa\u6216\u6267\u884c --stop\u3002",
                            "SAIG \u7248\u672c\u51b2\u7a81",
                            MessageBoxButtons.OK,
                            MessageBoxIcon.Warning);
                    }
                    return;
                }

                Application.Run(new TrayApplicationContext());
            }
        }
    }
}
