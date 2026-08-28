using System;
using System.Diagnostics;
using System.IO;
using System.Text;

internal static class DwemerDistroPrereq
{
    private const int Success = 0;
    private const int RestartRequired = 10;
    private const int WslPrepareFailed = 20;
    private const int UnsupportedWindows = 21;
    private const int VirtualizationBlocked = 22;
    private const int InvalidArguments = 64;

    private static string _logPath;

    private sealed class CommandResult
    {
        public int ExitCode { get; set; }
        public string StandardOutput { get; set; }
        public string StandardError { get; set; }

        public CommandResult()
        {
            StandardOutput = string.Empty;
            StandardError = string.Empty;
        }

        public string CombinedOutput
        {
            get { return (StandardOutput + Environment.NewLine + StandardError).Trim(); }
        }
    }

    private static int Main(string[] args)
    {
        bool checkDistro = args.Length == 3 &&
            args[0].Equals("check-distro", StringComparison.OrdinalIgnoreCase) &&
            args[2].Equals("DwemerAI4Skyrim3", StringComparison.OrdinalIgnoreCase);
        if (!checkDistro && (args.Length != 2 || !args[0].Equals("prepare-wsl", StringComparison.OrdinalIgnoreCase)))
        {
            Console.Error.WriteLine("Usage: DwemerDistroPrereq.exe prepare-wsl <install-root>");
            Console.Error.WriteLine("       DwemerDistroPrereq.exe check-distro <install-root> DwemerAI4Skyrim3");
            return InvalidArguments;
        }

        try
        {
            InitLog(args[1]);
            if (checkDistro)
            {
                return CheckDistroRegistration(args[2]);
            }
            return PrepareWsl();
        }
        catch (Exception ex)
        {
            try
            {
                Log("Unexpected prerequisite failure: " + ex);
            }
            catch
            {
            }

            Console.Error.WriteLine(ex.Message);
            return WslPrepareFailed;
        }
    }

    // Return status to batch callers; never parse WSL's UTF-16 output with cmd.exe's for /f.
    private static int CheckDistroRegistration(string distroName)
    {
        CommandResult result = Run("wsl.exe", "--list --quiet");
        if (result.ExitCode != 0)
        {
            Log("ERROR: WSL registrations could not be read. No import or cleanup will be attempted.");
            return WslPrepareFailed;
        }

        foreach (string line in result.StandardOutput.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            if (line.Trim().Equals(distroName, StringComparison.OrdinalIgnoreCase))
            {
                return 10; // Registered, including a same-name distro at a different location.
            }
        }
        return Success; // Not registered.
    }

    private static int PrepareWsl()
    {
        Log("Starting WSL prerequisite preparation.");

        if (!Environment.Is64BitOperatingSystem)
        {
            Log("ERROR: 64-bit Windows is required for WSL2.");
            return UnsupportedWindows;
        }

        bool needsRestart = false;
        CommandResult installResult = Run("wsl.exe", "--install --no-distribution");
        needsRestart = RequiresRestart(installResult);

        if (LooksLikeVirtualizationBlocked(installResult.CombinedOutput))
        {
            Log("ERROR: WSL reported that virtualization is unavailable or disabled.");
            return VirtualizationBlocked;
        }

        if (!IsSuccessOrRestart(installResult.ExitCode))
        {
            if (!LooksLikeUnsupportedWslInstall(installResult.CombinedOutput) &&
                !LooksLikeMissingWslCommand(installResult))
            {
                Log("ERROR: wsl --install --no-distribution failed.");
                return WslPrepareFailed;
            }

            Log("wsl --install --no-distribution is unavailable. Falling back to Windows feature enablement.");
            CommandResult wslFeature = EnableFeature("Microsoft-Windows-Subsystem-Linux");
            CommandResult vmpFeature = EnableFeature("VirtualMachinePlatform");
            CommandResult hypervisorFeature = EnableFeature("HypervisorPlatform");

            needsRestart = needsRestart ||
                RequiresRestart(wslFeature) ||
                RequiresRestart(vmpFeature) ||
                RequiresRestart(hypervisorFeature);

            if (LooksLikeVirtualizationBlocked(wslFeature.CombinedOutput) ||
                LooksLikeVirtualizationBlocked(vmpFeature.CombinedOutput) ||
                LooksLikeVirtualizationBlocked(hypervisorFeature.CombinedOutput))
            {
                Log("ERROR: Windows feature enablement reported a virtualization problem.");
                return VirtualizationBlocked;
            }

            if (!IsSuccessOrRestart(wslFeature.ExitCode) || !IsSuccessOrRestart(vmpFeature.ExitCode))
            {
                Log("ERROR: Required WSL Windows features could not be enabled.");
                return WslPrepareFailed;
            }
        }

        if (needsRestart)
        {
            Log("WSL prerequisites were enabled, but Windows must restart before import can continue.");
            return RestartRequired;
        }

        CommandResult defaultVersionResult = Run("wsl.exe", "--set-default-version 2");
        if (!IsSuccessOrRestart(defaultVersionResult.ExitCode))
        {
            Log("WARNING: wsl --set-default-version 2 did not complete successfully.");
        }

        CommandResult updateResult = Run("wsl.exe", "--update");
        if (!IsSuccessOrRestart(updateResult.ExitCode))
        {
            Log("WARNING: wsl --update did not complete successfully. Continuing because distro import may still work.");
        }

        if (LooksLikeVirtualizationBlocked(updateResult.CombinedOutput))
        {
            Log("ERROR: wsl --update reported a virtualization problem.");
            return VirtualizationBlocked;
        }

        CommandResult statusResult = Run("wsl.exe", "--status");
        if (LooksLikeVirtualizationBlocked(statusResult.CombinedOutput))
        {
            Log("ERROR: wsl --status reported a virtualization problem.");
            return VirtualizationBlocked;
        }

        if (!IsSuccessOrRestart(statusResult.ExitCode))
        {
            Log("WARNING: wsl --status did not complete successfully. Continuing because wsl --import will perform the final compatibility check.");
        }

        Log("WSL prerequisite preparation complete.");
        return Success;
    }

    private static CommandResult EnableFeature(string featureName)
    {
        return Run(
            "dism.exe",
            "/Online /Enable-Feature /FeatureName:" + featureName + " /All /NoRestart");
    }

    private static bool IsSuccessOrRestart(int exitCode)
    {
        return exitCode == 0 || exitCode == 3010;
    }

    private static bool RequiresRestart(CommandResult result)
    {
        if (result.ExitCode == 3010)
        {
            return true;
        }

        string text = result.CombinedOutput.ToUpperInvariant();
        if (text.Contains("NO RESTART") ||
            text.Contains("RESTART IS NOT REQUIRED") ||
            text.Contains("REBOOT IS NOT REQUIRED"))
        {
            return false;
        }

        return text.Contains("RESTART") ||
            text.Contains("REBOOT") ||
            text.Contains("CHANGES WILL NOT BE EFFECTIVE UNTIL THE SYSTEM IS REBOOTED");
    }

    private static bool LooksLikeUnsupportedWslInstall(string output)
    {
        string text = output.ToUpperInvariant();
        return text.Contains("INVALID COMMAND LINE OPTION") ||
            text.Contains("UNRECOGNIZED OPTION") ||
            text.Contains("UNKNOWN OPTION") ||
            text.Contains("IS NOT SUPPORTED") ||
            text.Contains("NOT RECOGNIZED") ||
            text.Contains("THE PARAMETER IS INCORRECT");
    }

    private static bool LooksLikeMissingWslCommand(CommandResult result)
    {
        string text = result.CombinedOutput.ToUpperInvariant();
        return result.ExitCode == -1 ||
            text.Contains("THE SYSTEM CANNOT FIND THE FILE SPECIFIED") ||
            text.Contains("COULD NOT START WSL.EXE");
    }

    private static bool LooksLikeVirtualizationBlocked(string output)
    {
        string text = output.ToUpperInvariant();
        return text.Contains("VIRTUALIZATION") ||
            text.Contains("VT-X") ||
            text.Contains("AMD-V") ||
            text.Contains("SVM") ||
            text.Contains("HYPERVISOR IS NOT RUNNING") ||
            text.Contains("HCS_E_HYPERV_NOT_INSTALLED") ||
            text.Contains("A REQUIRED HYPERVISOR FEATURE IS NOT INSTALLED") ||
            text.Contains("WSL2 IS NOT SUPPORTED WITH YOUR CURRENT MACHINE CONFIGURATION");
    }

    private static CommandResult Run(string fileName, string arguments)
    {
        Log("Running: " + fileName + " " + arguments);

        try
        {
            ProcessStartInfo startInfo = new ProcessStartInfo
            {
                FileName = fileName,
                Arguments = arguments,
                CreateNoWindow = true,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };

            if (fileName.Equals("wsl.exe", StringComparison.OrdinalIgnoreCase))
            {
                startInfo.StandardOutputEncoding = Encoding.Unicode;
                startInfo.StandardErrorEncoding = Encoding.Unicode;
            }

            using (Process process = Process.Start(startInfo))
            {
                if (process == null)
                {
                    Log("ERROR: Could not start " + fileName + ".");
                    return new CommandResult { ExitCode = -1 };
                }

                string stdout = process.StandardOutput.ReadToEnd();
                string stderr = process.StandardError.ReadToEnd();
                process.WaitForExit();

                CommandResult result = new CommandResult
                {
                    ExitCode = process.ExitCode,
                    StandardOutput = stdout ?? string.Empty,
                    StandardError = stderr ?? string.Empty
                };

                Log(fileName + " exit code: " + result.ExitCode);
                LogCommandOutput(result);
                return result;
            }
        }
        catch (Exception ex)
        {
            Log("ERROR: Could not start " + fileName + ": " + ex.Message);
            return new CommandResult
            {
                ExitCode = -1,
                StandardError = ex.Message
            };
        }
    }

    private static void LogCommandOutput(CommandResult result)
    {
        if (!string.IsNullOrWhiteSpace(result.StandardOutput))
        {
            LogMultiline(result.StandardOutput.Trim());
        }

        if (!string.IsNullOrWhiteSpace(result.StandardError))
        {
            LogMultiline(result.StandardError.Trim());
        }
    }

    private static void LogMultiline(string text)
    {
        string[] lines = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        foreach (string line in lines)
        {
            if (!string.IsNullOrWhiteSpace(line))
            {
                Log(line);
            }
        }
    }

    private static void InitLog(string installRoot)
    {
        string fullRoot = Path.GetFullPath(installRoot);
        string logDirectory = Path.Combine(fullRoot, "Logs");
        Directory.CreateDirectory(logDirectory);
        _logPath = Path.Combine(logDirectory, "install.log");
    }

    private static void Log(string message)
    {
        string line = "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + message + Environment.NewLine;
        File.AppendAllText(_logPath, line, Encoding.UTF8);
        Console.WriteLine(message);
    }
}
