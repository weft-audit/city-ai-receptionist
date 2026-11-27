using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("SAIG City AI Receptionist Setup")]
[assembly: AssemblyDescription("Per-user installer for SAIG City AI Receptionist")]
[assembly: AssemblyCompany("weft-audit")]
[assembly: AssemblyProduct("SAIG City AI Receptionist")]

namespace SaigSetup
{
    internal static class Program
    {
        private const string ProductName = "SAIG City AI Receptionist";
        private const string ProductVersion = BuildInfo.ProductVersion;
        private const string UninstallKey =
            @"Software\Microsoft\Windows\CurrentVersion\Uninstall\SAIGCityAgent";

        private static readonly string InstallRoot = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "Programs",
            "SAIG-City-Agent");

        private static readonly string LauncherPath =
            Path.Combine(InstallRoot, "SAIG-City-Agent.exe");

        private static readonly string UninstallerPath =
            Path.Combine(InstallRoot, "SAIG-Uninstall.exe");

        [STAThread]
        private static int Main(string[] args)
        {
            bool silent = HasArgument(args, "--silent");
            try
            {
                if (silent)
                {
                    InstallFiles();
                    return 0;
                }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                using (InstallerForm form = new InstallerForm())
                {
                    Application.Run(form);
                    return form.InstallSucceeded ? 0 : 1;
                }
            }
            catch (Exception error)
            {
                WriteLog("INSTALL_FAILED: " + error);
                if (!silent)
                {
                    MessageBox.Show(
                        error.Message,
                        ProductName + " 安装失败",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error);
                }
                return 1;
            }
        }

        internal static void InstallFiles()
        {
            StopInstalledLauncher();
            Directory.CreateDirectory(InstallRoot);
            ExtractPayload();
            ExtractUninstaller();
            CreateShortcuts();
            RegisterUninstaller();
            File.WriteAllText(
                Path.Combine(InstallRoot, "INSTALLATION.txt"),
                "product=" + ProductName + Environment.NewLine +
                "version=" + ProductVersion + Environment.NewLine +
                "scope=current-user" + Environment.NewLine,
                System.Text.Encoding.UTF8);
        }

        internal static void LaunchInstalledApp()
        {
            if (File.Exists(LauncherPath))
            {
                Process.Start(new ProcessStartInfo
                {
                    FileName = LauncherPath,
                    WorkingDirectory = InstallRoot,
                    UseShellExecute = true
                });
            }
        }

        private static void ExtractPayload()
        {
            using (Stream payload = Assembly.GetExecutingAssembly()
                .GetManifestResourceStream("Payload.zip"))
            {
                if (payload == null)
                {
                    throw new InvalidOperationException(
                        "安装包缺少 Payload.zip 资源。");
                }
                using (ZipArchive archive = new ZipArchive(
                    payload,
                    ZipArchiveMode.Read))
                {
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        string relative = entry.FullName.Replace('\\', '/');
                        if (relative.StartsWith(
                            "SAIG-City-Agent-Windows/",
                            StringComparison.OrdinalIgnoreCase))
                        {
                            relative = relative.Substring(
                                "SAIG-City-Agent-Windows/".Length);
                        }
                        if (String.IsNullOrWhiteSpace(relative))
                        {
                            continue;
                        }
                        string target = SafeTarget(relative);
                        if (entry.FullName.EndsWith("/", StringComparison.Ordinal))
                        {
                            Directory.CreateDirectory(target);
                            continue;
                        }
                        Directory.CreateDirectory(
                            Path.GetDirectoryName(target));
                        using (Stream source = entry.Open())
                        using (FileStream destination = new FileStream(
                            target,
                            FileMode.Create,
                            FileAccess.Write,
                            FileShare.None))
                        {
                            source.CopyTo(destination);
                        }
                    }
                }
            }
        }

        private static void ExtractUninstaller()
        {
            using (Stream source = Assembly.GetExecutingAssembly()
                .GetManifestResourceStream("Uninstaller.exe"))
            {
                if (source == null)
                {
                    throw new InvalidOperationException(
                        "安装包缺少 Uninstaller.exe 资源。");
                }
                using (FileStream destination = new FileStream(
                    UninstallerPath,
                    FileMode.Create,
                    FileAccess.Write,
                    FileShare.None))
                {
                    source.CopyTo(destination);
                }
            }
        }

        private static string SafeTarget(string relative)
        {
            string normalizedRoot = InstallRoot.TrimEnd(
                Path.DirectorySeparatorChar,
                Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
            string target = Path.GetFullPath(
                Path.Combine(InstallRoot, relative));
            if (!target.StartsWith(
                normalizedRoot,
                StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException(
                    "安装包包含不安全路径：" + relative);
            }
            return target;
        }

        private static void CreateShortcuts()
        {
            string startMenuRoot = Environment.GetFolderPath(
                Environment.SpecialFolder.StartMenu);
            string desktop = Environment.GetFolderPath(
                Environment.SpecialFolder.DesktopDirectory);
            string startFolder = Path.Combine(
                startMenuRoot,
                "Programs",
                "SAIG City Agent");
            Directory.CreateDirectory(startFolder);
            CreateShortcut(
                Path.Combine(startFolder, "SAIG City Agent.lnk"),
                LauncherPath,
                InstallRoot,
                "打开 SAIG 城市 AI 接待员");
            CreateShortcut(
                Path.Combine(desktop, "SAIG City Agent.lnk"),
                LauncherPath,
                InstallRoot,
                "打开 SAIG 城市 AI 接待员");
        }

        private static void CreateShortcut(
            string shortcutPath,
            string targetPath,
            string workingDirectory,
            string description)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null)
            {
                throw new InvalidOperationException(
                    "当前系统无法创建快捷方式。");
            }
            dynamic shell = Activator.CreateInstance(shellType);
            dynamic shortcut = shell.CreateShortcut(shortcutPath);
            shortcut.TargetPath = targetPath;
            shortcut.WorkingDirectory = workingDirectory;
            shortcut.IconLocation = targetPath + ",0";
            shortcut.Description = description;
            shortcut.Save();
        }

        private static void RegisterUninstaller()
        {
            using (RegistryKey key = Registry.CurrentUser.CreateSubKey(
                UninstallKey))
            {
                if (key == null)
                {
                    throw new InvalidOperationException(
                        "无法写入卸载登记。");
                }
                key.SetValue("DisplayName", ProductName);
                key.SetValue("DisplayVersion", ProductVersion);
                key.SetValue("Publisher", "weft-audit");
                key.SetValue("InstallLocation", InstallRoot);
                key.SetValue("DisplayIcon", LauncherPath + ",0");
                key.SetValue(
                    "UninstallString",
                    "\"" + UninstallerPath + "\"");
                key.SetValue(
                    "QuietUninstallString",
                    "\"" + UninstallerPath + "\" --silent");
                key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                key.SetValue("EstimatedSize", 60000, RegistryValueKind.DWord);
            }
        }

        private static void StopInstalledLauncher()
        {
            if (!File.Exists(LauncherPath))
            {
                return;
            }
            try
            {
                using (Process process = Process.Start(new ProcessStartInfo
                {
                    FileName = LauncherPath,
                    Arguments = "--stop",
                    WorkingDirectory = InstallRoot,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                }))
                {
                    if (process != null)
                    {
                        process.WaitForExit(5000);
                    }
                }
            }
            catch
            {
            }
        }

        private static bool HasArgument(string[] args, string expected)
        {
            foreach (string value in args)
            {
                if (String.Equals(
                    value,
                    expected,
                    StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            return false;
        }

        private static void WriteLog(string text)
        {
            try
            {
                File.AppendAllText(
                    Path.Combine(
                        Path.GetTempPath(),
                        "SAIG-City-Agent-Setup.log"),
                    DateTimeOffset.Now.ToString("O") + " " + text +
                    Environment.NewLine,
                    System.Text.Encoding.UTF8);
            }
            catch
            {
            }
        }
    }

    internal sealed class InstallerForm : Form
    {
        private readonly Button installButton;
        private readonly CheckBox launchCheckBox;
        private readonly Label statusLabel;
        internal bool InstallSucceeded { get; private set; }

        internal InstallerForm()
        {
            Text = "SAIG City AI Receptionist 安装程序";
            ClientSize = new Size(560, 310);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            BackColor = Color.White;

            Label title = new Label
            {
                Text = "SAIG 城市 AI 接待员",
                Font = new Font("Microsoft YaHei UI", 18F, FontStyle.Bold),
                ForeColor = Color.FromArgb(36, 64, 116),
                AutoSize = true,
                Location = new Point(34, 30)
            };
            Label description = new Label
            {
                Text = "当前用户安装，不需要管理员权限。\n" +
                    "安装目录：%LOCALAPPDATA%\\Programs\\SAIG-City-Agent",
                Font = new Font("Microsoft YaHei UI", 9F),
                ForeColor = Color.FromArgb(80, 88, 102),
                AutoSize = true,
                Location = new Point(36, 82)
            };
            statusLabel = new Label
            {
                Text = "准备安装 " + ProductVersion,
                Font = new Font("Microsoft YaHei UI", 9F),
                ForeColor = Color.FromArgb(80, 88, 102),
                AutoSize = true,
                Location = new Point(36, 135)
            };
            launchCheckBox = new CheckBox
            {
                Text = "安装完成后立即启动",
                Checked = true,
                AutoSize = true,
                Location = new Point(36, 170)
            };
            installButton = new Button
            {
                Text = "安装",
                Size = new Size(110, 38),
                Location = new Point(404, 250),
                BackColor = Color.FromArgb(38, 103, 192),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat
            };
            installButton.FlatAppearance.BorderSize = 0;
            installButton.Click += InstallClicked;

            Button cancelButton = new Button
            {
                Text = "取消",
                Size = new Size(90, 38),
                Location = new Point(300, 250),
                DialogResult = DialogResult.Cancel
            };
            Controls.Add(title);
            Controls.Add(description);
            Controls.Add(statusLabel);
            Controls.Add(launchCheckBox);
            Controls.Add(installButton);
            Controls.Add(cancelButton);
            CancelButton = cancelButton;
        }

        private async void InstallClicked(object sender, EventArgs args)
        {
            installButton.Enabled = false;
            statusLabel.Text = "正在安装并校验文件…";
            try
            {
                await Task.Run(() => Program.InstallFiles());
                InstallSucceeded = true;
                statusLabel.Text = "安装完成";
                MessageBox.Show(
                    this,
                    "SAIG City AI Receptionist " + ProductVersion + " 已安装。",
                    "安装完成",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Information);
                if (launchCheckBox.Checked)
                {
                    Program.LaunchInstalledApp();
                }
                Close();
            }
            catch (Exception error)
            {
                statusLabel.Text = "安装失败";
                MessageBox.Show(
                    this,
                    error.Message,
                    "安装失败",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                installButton.Enabled = true;
            }
        }
    }
}
