using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

internal static class UninstallLauncher
{
    private const string WindowTitle = "DwemerDistro Uninstaller";
    private const string DistroName = "DwemerAI4Skyrim3";

    private sealed class WslCommandResult
    {
        public int ExitCode { get; set; }
        public string StandardOutput { get; set; }
        public string StandardError { get; set; }

        public WslCommandResult()
        {
            StandardOutput = string.Empty;
            StandardError = string.Empty;
        }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            string appRoot = ResolveAppRoot();
            if (!UnregisterWslDistro(appRoot))
            {
                return 1;
            }

            string uninstallerPath = FindInnoUninstaller();
            if (string.IsNullOrWhiteSpace(uninstallerPath))
            {
                MessageBox.Show(
                    "The DwemerDistro uninstall program could not be found." + Environment.NewLine + Environment.NewLine +
                    BuildBatchFallbackMessage(appRoot),
                    WindowTitle,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return 1;
            }

            ProcessStartInfo startInfo = new ProcessStartInfo
            {
                FileName = uninstallerPath,
                Arguments = string.Join(" ", args.Select(QuoteArgument).ToArray()),
                WorkingDirectory = Path.GetDirectoryName(uninstallerPath),
                UseShellExecute = true
            };

            Process.Start(startInfo);
            return 0;
        }
        catch (Exception ex)
        {
            string appRoot;
            try
            {
                appRoot = ResolveAppRoot();
            }
            catch
            {
                appRoot = AppDomain.CurrentDomain.BaseDirectory;
            }

            MessageBox.Show(
                "DwemerDistro uninstall could not be started." + Environment.NewLine + Environment.NewLine +
                ex.Message + Environment.NewLine + Environment.NewLine +
                BuildBatchFallbackMessage(appRoot),
                WindowTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }
    }

    private static string ResolveAppRoot()
    {
        string baseDirectory = AppDomain.CurrentDomain.BaseDirectory.TrimEnd(
            Path.DirectorySeparatorChar,
            Path.AltDirectorySeparatorChar);

        string installerName = new DirectoryInfo(baseDirectory).Name;
        if (installerName.Equals("Installer", StringComparison.OrdinalIgnoreCase))
        {
            DirectoryInfo parent = Directory.GetParent(baseDirectory);
            if (parent != null)
            {
                return parent.FullName;
            }
        }

        return baseDirectory;
    }

    private static string FindInnoUninstaller()
    {
        string appRoot = ResolveAppRoot();
        string installerRuntimeRoot = Path.Combine(appRoot, "Installer", "InnoRuntime");
        string localRuntimeRoot = Path.Combine(appRoot, "InnoRuntime");

        string uninstallerPath = FindNewestUninstaller(installerRuntimeRoot);
        if (!string.IsNullOrWhiteSpace(uninstallerPath))
        {
            return uninstallerPath;
        }

        uninstallerPath = FindNewestUninstaller(localRuntimeRoot);
        if (!string.IsNullOrWhiteSpace(uninstallerPath))
        {
            return uninstallerPath;
        }

        uninstallerPath = FindNewestUninstaller(Path.Combine(appRoot, "Installer"));
        if (!string.IsNullOrWhiteSpace(uninstallerPath))
        {
            return uninstallerPath;
        }

        return FindNewestUninstaller(appRoot);
    }

    private static bool UnregisterWslDistro(string appRoot)
    {
        try
        {
            string distroPath = Path.Combine(appRoot, "WSL", DistroName);
            bool distroPathExists = Directory.Exists(distroPath);
            bool distroRegistered = IsDistroRegistered();

            Log(appRoot, "Uninstall wrapper started.");
            Log(appRoot, "Resolved app root: " + appRoot);
            Log(appRoot, "WSL distro path exists: " + distroPathExists);
            Log(appRoot, "WSL distro registered: " + distroRegistered);

            if (!distroPathExists && !distroRegistered)
            {
                Log(appRoot, "WSL distro path and registration are both absent. Continuing uninstall.");
                return true;
            }

            RunWsl(appRoot, "--shutdown", tolerateFailure: true);
            RunWsl(appRoot, "--terminate \"" + DistroName + "\"", tolerateFailure: true);

            WslCommandResult unregisterResult = ExecuteWsl(appRoot, "--unregister \"" + DistroName + "\"");
            if (unregisterResult.ExitCode != 0 && !ContainsDistroNotFound(unregisterResult))
            {
                MessageBox.Show(
                    "The WSL distro \"" + DistroName + "\" could not be unregistered automatically." + Environment.NewLine + Environment.NewLine +
                    "Close any DwemerDistro windows and run the uninstaller again." + Environment.NewLine + Environment.NewLine +
                    BuildBatchFallbackMessage(appRoot),
                    WindowTitle,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return false;
            }

            if (IsDistroRegistered())
            {
                Log(appRoot, "WSL distro is still registered after unregister returned success.");
                MessageBox.Show(
                    "The WSL distro \"" + DistroName + "\" is still registered after the uninstall attempt." + Environment.NewLine + Environment.NewLine +
                    "The uninstall has been stopped so the distro is not left behind." + Environment.NewLine + Environment.NewLine +
                    BuildBatchFallbackMessage(appRoot),
                    WindowTitle,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return false;
            }

            Log(appRoot, "WSL distro unregistered successfully.");
            DeleteWslFolder(appRoot);
            return true;
        }
        catch (Exception ex)
        {
            try
            {
                Log(appRoot, "Unexpected uninstall wrapper failure: " + ex);
            }
            catch
            {
            }

            MessageBox.Show(
                "The WSL distro cleanup step failed before the main uninstall started." + Environment.NewLine + Environment.NewLine +
                ex.Message + Environment.NewLine + Environment.NewLine +
                BuildBatchFallbackMessage(appRoot),
                WindowTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return false;
        }
    }

    private static string BuildBatchFallbackMessage(string appRoot)
    {
        string batchPath = Path.Combine(appRoot, "Uninstall Distro.bat");
        return "If the automatic uninstall fails, run:" + Environment.NewLine + batchPath;
    }

    private static void DeleteWslFolder(string appRoot)
    {
        string wslRoot = Path.Combine(appRoot, "WSL");
        string distroRoot = Path.Combine(wslRoot, DistroName);

        if (Directory.Exists(distroRoot))
        {
            try
            {
                Directory.Delete(distroRoot, recursive: true);
                Log(appRoot, "Deleted WSL distro folder: " + distroRoot);
            }
            catch (Exception ex)
            {
                Log(appRoot, "Could not delete WSL distro folder: " + ex.Message);
            }
        }

        if (Directory.Exists(wslRoot))
        {
            try
            {
                if (!Directory.EnumerateFileSystemEntries(wslRoot).Any())
                {
                    Directory.Delete(wslRoot, recursive: false);
                    Log(appRoot, "Deleted empty WSL root folder: " + wslRoot);
                }
            }
            catch (Exception ex)
            {
                Log(appRoot, "Could not delete empty WSL root folder: " + ex.Message);
            }
        }
    }

    private static bool IsDistroRegistered()
    {
        WslCommandResult result = ExecuteWsl(null, "-l -q");
        if (result.ExitCode != 0)
        {
            return false;
        }

        return result.StandardOutput
            .Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
            .Any(line => string.Equals(line.Trim(), DistroName, StringComparison.OrdinalIgnoreCase));
    }

    private static bool RunWsl(string appRoot, string arguments, bool tolerateFailure)
    {
        WslCommandResult result = ExecuteWsl(appRoot, arguments);
        return tolerateFailure || result.ExitCode == 0;
    }

    private static WslCommandResult ExecuteWsl(string appRoot, string arguments)
    {
        ProcessStartInfo startInfo = new ProcessStartInfo
        {
            FileName = "wsl.exe",
            Arguments = arguments,
            CreateNoWindow = true,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.Unicode,
            StandardErrorEncoding = Encoding.Unicode
        };

        using (Process process = Process.Start(startInfo))
        {
            if (process == null)
            {
                if (!string.IsNullOrWhiteSpace(appRoot))
                {
                    Log(appRoot, "Failed to start wsl.exe " + arguments);
                }

                return new WslCommandResult { ExitCode = -1 };
            }

            string stdout = process.StandardOutput.ReadToEnd();
            string stderr = process.StandardError.ReadToEnd();
            process.WaitForExit();

            if (!string.IsNullOrWhiteSpace(appRoot))
            {
                Log(appRoot, "wsl.exe " + arguments + " exit code: " + process.ExitCode);
                if (!string.IsNullOrWhiteSpace(stdout))
                {
                    Log(appRoot, stdout.Trim());
                }

                if (!string.IsNullOrWhiteSpace(stderr))
                {
                    Log(appRoot, stderr.Trim());
                }
            }

            return new WslCommandResult
            {
                ExitCode = process.ExitCode,
                StandardOutput = stdout ?? string.Empty,
                StandardError = stderr ?? string.Empty
            };
        }
    }

    private static bool ContainsDistroNotFound(WslCommandResult result)
    {
        string combined = (result.StandardOutput + Environment.NewLine + result.StandardError)
            .ToUpperInvariant();
        return combined.Contains("WSL_E_DISTRO_NOT_FOUND") ||
               combined.Contains("THERE IS NO DISTRIBUTION WITH THE SUPPLIED NAME");
    }

    private static void Log(string appRoot, string message)
    {
        string logDirectory = Path.Combine(appRoot, "Logs");
        Directory.CreateDirectory(logDirectory);
        string logPath = Path.Combine(logDirectory, "install.log");
        string line = "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + message + Environment.NewLine;
        File.AppendAllText(logPath, line);
    }

    private static string FindNewestUninstaller(string directory)
    {
        if (string.IsNullOrWhiteSpace(directory) || !Directory.Exists(directory))
        {
            return null;
        }

        return Directory
            .GetFiles(directory, "unins*.exe")
            .Where(IsInnoUninstallerPath)
            .OrderByDescending(File.GetLastWriteTimeUtc)
            .FirstOrDefault();
    }

    private static bool IsInnoUninstallerPath(string path)
    {
        string fileNameWithoutExtension = Path.GetFileNameWithoutExtension(path);
        if (!Regex.IsMatch(fileNameWithoutExtension ?? string.Empty, @"^unins\d+$", RegexOptions.IgnoreCase))
        {
            return false;
        }

        string dataPath = Path.ChangeExtension(path, ".dat");
        return File.Exists(dataPath);
    }

    private static string QuoteArgument(string argument)
    {
        if (string.IsNullOrEmpty(argument))
        {
            return "\"\"";
        }

        if (argument.IndexOfAny(new[] { ' ', '\t', '"' }) < 0)
        {
            return argument;
        }

        StringBuilder quoted = new StringBuilder();
        quoted.Append('"');

        int pendingBackslashes = 0;
        foreach (char character in argument)
        {
            if (character == '\\')
            {
                pendingBackslashes++;
                continue;
            }

            if (character == '"')
            {
                quoted.Append('\\', pendingBackslashes * 2 + 1);
                quoted.Append(character);
                pendingBackslashes = 0;
                continue;
            }

            quoted.Append('\\', pendingBackslashes);
            pendingBackslashes = 0;
            quoted.Append(character);
        }

        quoted.Append('\\', pendingBackslashes * 2);
        quoted.Append('"');
        return quoted.ToString();
    }
}
