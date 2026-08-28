using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;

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
            if (args.Length == 1 && args[0] == "--check-distro")
            {
                Ownership ownership = InspectOwnership(appRoot);
                Log(appRoot, "Ownership check: " + ownership.State + ". " + ownership.Detail);
                return ownership.State == OwnershipState.Owned ? 10 :
                    ownership.State == OwnershipState.Unknown ? 20 : 0;
            }
            if (args.Length == 1 && args[0] == "--remove-distro")
            {
                return UnregisterWslDistro(appRoot, ConfirmDistroRemoval);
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

            // Inno owns confirmation and invokes this helper only after its final cancel point.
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

            if (args.Length == 1 && args[0] == "--check-distro")
            {
                return 20;
            }
            MessageBox.Show(
                BuildFailureMessage(appRoot, ex, args.Length == 1 && args[0] == "--remove-distro"),
                WindowTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }
    }

    // Persist the actual failure before displaying it; a failed removal may already have changed WSL.
    private static string BuildFailureMessage(string appRoot, Exception exception, bool removingDistro)
    {
        string heading = removingDistro ? "Distro removal did not finish." :
            "DwemerDistro uninstall could not be started.";
        string message = heading + Environment.NewLine + Environment.NewLine + exception.Message;
        if (removingDistro)
        {
            message += Environment.NewLine + Environment.NewLine + "Some parts may already have been removed.";
        }
        try
        {
            Log(appRoot, heading + " " + exception.Message);
            string logPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "DwemerDistro", "uninstall.log");
            message += Environment.NewLine + Environment.NewLine +
                "Check the uninstall log before trying again:" + Environment.NewLine + logPath;
        }
        catch
        {
            message += Environment.NewLine + Environment.NewLine + "The uninstall log could not be written.";
        }
        if (!removingDistro)
        {
            message += Environment.NewLine + Environment.NewLine + BuildBatchFallbackMessage(appRoot);
        }
        return message;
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

    private enum OwnershipState { Absent, Foreign, Owned, Unknown }

    private sealed class Ownership
    {
        public OwnershipState State;
        public string RegistrationId;
        public string BasePath;
        public string Detail;
    }

    // Names alone are not ownership: only this user's exact, non-redirected install path qualifies.
    private static Ownership InspectOwnership(string appRoot)
    {
        try
        {
            string expectedPath = CanonicalLocalPath(Path.Combine(appRoot, "WSL", DistroName));
            RejectReparseAncestors(expectedPath);
            Ownership found = null;
            using (RegistryKey user = RegistryKey.OpenBaseKey(RegistryHive.CurrentUser, RegistryView.Registry64))
            using (RegistryKey lxss = user.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Lxss"))
            {
                if (lxss != null)
                {
                    foreach (string keyName in lxss.GetSubKeyNames())
                    {
                        using (RegistryKey key = lxss.OpenSubKey(keyName))
                        {
                            if (key == null) throw new IOException("A WSL registration changed during inspection.");
                            if (!string.Equals(key.GetValue("DistributionName") as string, DistroName, StringComparison.OrdinalIgnoreCase))
                                continue;
                            Guid id;
                            if (found != null || !Guid.TryParse(keyName, out id))
                                throw new IOException("The WSL registration is ambiguous.");
                            string basePath = CanonicalLocalPath(key.GetValue("BasePath") as string);
                            RejectReparseAncestors(basePath);
                            found = new Ownership {
                                State = string.Equals(basePath, expectedPath, StringComparison.OrdinalIgnoreCase)
                                    ? OwnershipState.Owned : OwnershipState.Foreign,
                                RegistrationId = id.ToString(),
                                BasePath = basePath,
                                Detail = "Registered storage: " + basePath
                            };
                            if (found.State == OwnershipState.Owned)
                            {
                                string vhdName = key.GetValue("VhdFileName", "ext4.vhdx") as string;
                                if (Convert.ToInt32(key.GetValue("Version", 0)) != 2 ||
                                    string.IsNullOrWhiteSpace(vhdName) || vhdName != Path.GetFileName(vhdName) ||
                                    vhdName == "." || vhdName == ".." || vhdName.IndexOf(':') >= 0)
                                    throw new IOException("The registered WSL storage layout could not be verified.");
                                string vhdPath = Path.Combine(basePath, vhdName);
                                RejectReparseAncestors(vhdPath);
                                if (!File.Exists(vhdPath))
                                    throw new IOException("The registered WSL disk is missing or inaccessible.");
                            }
                        }
                    }
                }
            }

            WslCommandResult list = ExecuteWsl("-l -q");
            if (list.ExitCode != 0) throw new IOException("WSL registration lookup failed.");
            bool listed = list.StandardOutput.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
                .Any(line => string.Equals(line.Trim(), DistroName, StringComparison.OrdinalIgnoreCase));
            if (listed != (found != null))
                throw new IOException("WSL and the current user's registry disagree.");
            if (found != null)
            {
                if (found.State == OwnershipState.Foreign && Directory.Exists(expectedPath) &&
                    Directory.EnumerateFileSystemEntries(expectedPath).Any())
                    throw new IOException("Local WSL files exist, but this Windows user's registration points elsewhere.");
                return found;
            }
            if (Directory.Exists(expectedPath) && Directory.EnumerateFileSystemEntries(expectedPath).Any())
                throw new IOException("Local WSL files exist without a matching registration for this Windows user.");
            return new Ownership { State = OwnershipState.Absent, Detail = "No matching distro or local distro data." };
        }
        catch (Exception ex)
        {
            return new Ownership { State = OwnershipState.Unknown, Detail = ex.Message };
        }
    }

    private static string CanonicalLocalPath(string path)
    {
        if (path != null && path.StartsWith(@"\\?\", StringComparison.Ordinal)) path = path.Substring(4);
        if (string.IsNullOrWhiteSpace(path) || !Regex.IsMatch(path, @"^[A-Za-z]:\\") ||
            path.Substring(2).IndexOf(':') >= 0)
            throw new IOException("WSL storage must use an absolute local drive path.");
        string full = Path.GetFullPath(path).TrimEnd('\\');
        if (full.Length <= 3) throw new IOException("A drive root cannot be a distro storage folder.");
        return full;
    }

    private static void RejectReparseAncestors(string path)
    {
        for (string current = path; !string.IsNullOrEmpty(current); current = Path.GetDirectoryName(current))
        {
            try
            {
                if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("A redirected or linked storage path cannot be removed automatically.");
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }

    private static bool SameOwnedRegistration(Ownership before, Ownership after)
    {
        return before.State == OwnershipState.Owned && after.State == OwnershipState.Owned &&
            before.RegistrationId == after.RegistrationId &&
            string.Equals(before.BasePath, after.BasePath, StringComparison.OrdinalIgnoreCase);
    }

    private static bool ConfirmDistroRemoval(string path)
    {
        return MessageBox.Show("Delete this DwemerDistro and all its data?" +
            Environment.NewLine + Environment.NewLine + path +
            Environment.NewLine + Environment.NewLine +
            "This permanently deletes all installed mods, settings, databases, and files inside this distro.",
            WindowTitle, MessageBoxButtons.YesNo, MessageBoxIcon.Warning,
            MessageBoxDefaultButton.Button2) == DialogResult.Yes;
    }

    // Keep the decision callback separate so cancellation and revalidation can be regression-tested.
    private static int UnregisterWslDistro(string appRoot, Func<string, bool> confirmRemoval)
    {
        Ownership ownership = InspectOwnership(appRoot);
        Log(appRoot, "Uninstall ownership: " + ownership.State + ". " + ownership.Detail);
        if (ownership.State == OwnershipState.Unknown)
        {
            MessageBox.Show("Uninstall stopped because this copy's WSL ownership could not be verified." +
                Environment.NewLine + Environment.NewLine + ownership.Detail +
                Environment.NewLine + Environment.NewLine +
                "No distro was removed. Run the uninstaller from the Windows account that installed it.",
                WindowTitle, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return 1;
        }
        if (ownership.State == OwnershipState.Foreign)
        {
            MessageBox.Show("Your existing DwemerDistro is stored outside this installation and will be kept." +
                Environment.NewLine + Environment.NewLine + ownership.BasePath,
                WindowTitle, MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
        if (ownership.State == OwnershipState.Absent) return 0;

        if (!confirmRemoval(ownership.BasePath))
        {
            Log(appRoot, "Distro removal canceled. Nothing was removed.");
            return 2;
        }

        if (!SameOwnedRegistration(ownership, InspectOwnership(appRoot)))
            throw new IOException("WSL ownership changed after confirmation. Nothing was removed.");

        // Never shut down other distributions. Recheck again after stopping only our verified distro.
        WslCommandResult terminate = ExecuteWsl("--terminate " + QuoteArgument(DistroName));
        Log(appRoot, "Owned distro terminate exit code: " + terminate.ExitCode);
        if (!SameOwnedRegistration(ownership, InspectOwnership(appRoot)))
            throw new IOException("WSL ownership changed before removal. Unregister was not run.");

        WslCommandResult unregister = ExecuteWsl("--unregister " + QuoteArgument(DistroName));
        Log(appRoot, "Owned distro unregister exit code: " + unregister.ExitCode);
        Ownership remaining = InspectOwnership(appRoot);
        if (unregister.ExitCode != 0 || remaining.State != OwnershipState.Absent)
            throw new IOException("WSL removal could not be confirmed. Remaining files were kept.");

        // WSL removes its own disk. Do not recursively delete leftover or unrecognized user files.
        foreach (string directory in new[] { ownership.BasePath, Path.GetDirectoryName(ownership.BasePath) })
        {
            RejectReparseAncestors(directory);
            if (Directory.Exists(directory) && !Directory.EnumerateFileSystemEntries(directory).Any())
                Directory.Delete(directory, false);
        }
        Log(appRoot, "Verified owned distro removed. No other WSL distro was stopped or removed.");
        return 0;
    }

    private static string BuildBatchFallbackMessage(string appRoot)
    {
        return "For guarded WSL-only removal, run:" + Environment.NewLine +
            Path.Combine(appRoot, "Uninstall Distro.bat");
    }

    private static WslCommandResult ExecuteWsl(string arguments)
    {
        string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        string system = Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess ? "Sysnative" : "System32";
        ProcessStartInfo startInfo = new ProcessStartInfo {
            FileName = Path.Combine(windows, system, "wsl.exe"),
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
            if (process == null) throw new IOException("Could not start WSL.");
            // Drain both pipes concurrently so an error stream cannot block the safety check.
            var stdout = process.StandardOutput.ReadToEndAsync();
            var stderr = process.StandardError.ReadToEndAsync();
            process.WaitForExit();
            return new WslCommandResult {
                ExitCode = process.ExitCode,
                StandardOutput = stdout.Result,
                StandardError = stderr.Result
            };
        }
    }

    private static void Log(string appRoot, string message)
    {
        // Keep ownership decisions after Inno removes the application folder and its install log.
        string logDirectory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DwemerDistro");
        Directory.CreateDirectory(logDirectory);
        string logPath = Path.Combine(logDirectory, "uninstall.log");
        string line = "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] [" + appRoot + "] " + message + Environment.NewLine;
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
