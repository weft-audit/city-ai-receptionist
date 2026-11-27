using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("SAIG City AI Receptionist Uninstall")]
[assembly: AssemblyDescription("Per-user uninstaller for SAIG City AI Receptionist")]
[assembly: AssemblyCompany("weft-audit")]
[assembly: AssemblyProduct("SAIG City AI Receptionist")]

namespace SaigUninstall
{
    internal static class Program
    {
        private const string UninstallKey =
            @"Software\Microsoft\Windows\CurrentVersion\Uninstall\SAIGCityAgent";
        private const int MoveFileDelayUntilReboot = 0x4;

        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length >= 3 &&
                String.Equals(
                    args[0],
                    "--cleanup",
                    StringComparison.OrdinalIgnoreCase))
            {
                return Cleanup(args[1], args[2]);
            }

            string installRoot = AppDomain.CurrentDomain.BaseDirectory
                .TrimEnd(
                    Path.DirectorySeparatorChar,
                    Path.AltDirectorySeparatorChar);
            bool silent = HasArgument(args, "--silent");
            if (!silent)
            {
                DialogResult answer = MessageBox.Show(
                    "将删除 SAIG City AI Receptionist 当前用户安装，\n" +
                    "包括安装目录内的本机 Host 会话和审计日志。是否继续？",
                    "卸载 SAIG City AI Receptionist",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Warning);
                if (answer != DialogResult.Yes)
                {
                    return 0;
                }
            }
            try
            {
                string tempPath = Path.Combine(
                    Path.GetTempPath(),
                    "SAIG-Uninstall-" + Guid.NewGuid().ToString("N") + ".exe");
                File.Copy(Application.ExecutablePath, tempPath, true);
                int currentPid = Process.GetCurrentProcess().Id;
                Process.Start(new ProcessStartInfo
                {
                    FileName = tempPath,
                    Arguments =
                        "--cleanup " + Quote(installRoot) + " " + currentPid,
                    WorkingDirectory = Path.GetTempPath(),
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                });
                return 0;
            }
            catch (Exception error)
            {
                WriteLog("UNINSTALL_LAUNCH_FAILED: " + error);
                if (!silent)
                {
                    MessageBox.Show(
                        error.Message,
                        "卸载失败",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error);
                }
                return 1;
            }
        }

        private static int Cleanup(string installRoot, string originalPid)
        {
            try
            {
                int pid;
                if (Int32.TryParse(originalPid, out pid))
                {
                    WaitForExit(pid, 10000);
                }
                string launcher = Path.Combine(
                    installRoot,
                    "SAIG-City-Agent.exe");
                StopLauncher(launcher, installRoot);
                RemoveShortcuts();
                Registry.CurrentUser.DeleteSubKeyTree(
                    UninstallKey,
                    false);

                for (int attempt = 0; attempt < 30; attempt++)
                {
                    try
                    {
                        if (Directory.Exists(installRoot))
                        {
                            Directory.Delete(installRoot, true);
                        }
                        ScheduleSelfDelete(Application.ExecutablePath);
                        return 0;
                    }
                    catch (IOException)
                    {
                        Thread.Sleep(200);
                    }
                    catch (UnauthorizedAccessException)
                    {
                        Thread.Sleep(200);
                    }
                }
                throw new IOException(
                    "卸载器无法删除安装目录，可能有文件仍被占用。");
            }
            catch (Exception error)
            {
                WriteLog("UNINSTALL_FAILED: " + error);
                ScheduleSelfDelete(Application.ExecutablePath);
                return 1;
            }
        }

        private static void StopLauncher(string launcher, string installRoot)
        {
            if (!File.Exists(launcher))
            {
                return;
            }
            try
            {
                using (Process process = Process.Start(new ProcessStartInfo
                {
                    FileName = launcher,
                    Arguments = "--stop",
                    WorkingDirectory = installRoot,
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
                Thread.Sleep(500);
            }
            catch
            {
            }
        }

        private static void RemoveShortcuts()
        {
            string startFolder = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
                "Programs",
                "SAIG City Agent");
            string desktopShortcut = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
                "SAIG City Agent.lnk");
            TryDelete(Path.Combine(startFolder, "SAIG City Agent.lnk"));
            TryDelete(startFolder);
            TryDelete(desktopShortcut);
        }

        private static void TryDelete(string path)
        {
            try
            {
                if (File.Exists(path))
                {
                    File.Delete(path);
                }
                else if (Directory.Exists(path))
                {
                    Directory.Delete(path, true);
                }
            }
            catch
            {
            }
        }

        private static void WaitForExit(int pid, int timeoutMs)
        {
            try
            {
                using (Process process = Process.GetProcessById(pid))
                {
                    process.WaitForExit(timeoutMs);
                }
            }
            catch (ArgumentException)
            {
            }
        }

        private static string Quote(string value)
        {
            return "\"" + value.Replace("\"", "\\\"") + "\"";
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

        private static void ScheduleSelfDelete(string path)
        {
            try
            {
                MoveFileEx(path, null, MoveFileDelayUntilReboot);
            }
            catch
            {
            }
        }

        private static void WriteLog(string text)
        {
            try
            {
                File.AppendAllText(
                    Path.Combine(
                        Path.GetTempPath(),
                        "SAIG-City-Agent-Uninstall.log"),
                    DateTimeOffset.Now.ToString("O") + " " + text +
                    Environment.NewLine,
                    System.Text.Encoding.UTF8);
            }
            catch
            {
            }
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool MoveFileEx(
            string existingFileName,
            string newFileName,
            int flags);
    }
}
