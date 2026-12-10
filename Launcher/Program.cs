using System;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;

[assembly: AssemblyTitle("Windows Runtime Installer")]
[assembly: AssemblyProduct("Windows Runtime Installer")]

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        bool planOnly = args.Length == 1 && args[0] == "--plan";
        if (args.Length != 0 && !planOnly)
        {
            MessageBox.Show("Usage: Install.exe [--plan]", "Windows Runtime Installer", MessageBoxButtons.OK, MessageBoxIcon.Error);
            Environment.ExitCode = 1;
            return;
        }

        using (var window = new InstallerWindow(planOnly))
        {
            Application.Run(window);
        }
    }
}

internal sealed class InstallerWindow : Form
{
    private static readonly Regex PackageLine = new Regex(@"^\[(\d+)/(\d+)\] (.+)$");
    private readonly bool russian = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru";
    private readonly bool planOnly;
    private readonly Label status;
    private readonly ProgressBar progress;
    private readonly RichTextBox output;
    private readonly Button logs;
    private readonly Button close;
    private readonly string logsDirectory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WindowsRuntimeInstaller", "Logs");
    private bool running = true;

    internal InstallerWindow(bool planOnly)
    {
        this.planOnly = planOnly;
        Text = "Windows Runtime Installer";
        Font = new Font("Segoe UI", 10F);
        BackColor = SystemColors.Window;
        AutoScaleMode = AutoScaleMode.Font;
        ClientSize = new Size(740, 510);
        MinimumSize = new Size(590, 400);
        StartPosition = FormStartPosition.CenterScreen;

        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 4,
            Padding = new Padding(24, 20, 24, 16)
        };
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100F));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));

        status = new Label
        {
            AutoSize = true,
            Dock = DockStyle.Fill,
            Font = new Font(Font.FontFamily, 15F, FontStyle.Bold),
            Margin = new Padding(0, 0, 0, 12),
            Text = planOnly ? Local("Reading the installation plan…", "Читаю план установки…")
                            : Local("Preparing installation…", "Подготовка к установке…")
        };
        progress = new ProgressBar
        {
            Dock = DockStyle.Fill,
            Height = 8,
            Style = ProgressBarStyle.Marquee,
            MarqueeAnimationSpeed = 25,
            Margin = new Padding(0, 0, 0, 16),
            AccessibleName = Local("Installation progress", "Ход установки")
        };
        output = new RichTextBox
        {
            Dock = DockStyle.Fill,
            ReadOnly = true,
            BackColor = SystemColors.Control,
            BorderStyle = BorderStyle.FixedSingle,
            Font = new Font("Consolas", 10F),
            DetectUrls = false,
            Margin = Padding.Empty,
            AccessibleName = Local("Installation details", "Подробности установки")
        };
        close = new Button { AutoSize = true, Text = Local("Close", "Закрыть"), Enabled = false };
        close.Click += (sender, args) => Close();
        logs = new Button { AutoSize = true, Text = Local("Open logs", "Открыть журналы"), Enabled = false };
        logs.Click += (sender, args) => OpenLogs();
        var buttons = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill,
            FlowDirection = FlowDirection.RightToLeft,
            AutoSize = true,
            WrapContents = false,
            Margin = new Padding(0, 12, 0, 0)
        };
        buttons.Controls.Add(close);
        buttons.Controls.Add(logs);
        layout.Controls.Add(status, 0, 0);
        layout.Controls.Add(progress, 0, 1);
        layout.Controls.Add(output, 0, 2);
        layout.Controls.Add(buttons, 0, 3);
        Controls.Add(layout);

        FormClosing += (sender, args) =>
        {
            if (running && args.CloseReason == CloseReason.UserClosing)
                args.Cancel = true;
        };
        Shown += async (sender, args) => await RunAsync();
    }

    private async Task RunAsync()
    {
        int exitCode = 1;
        try
        {
            var logLines = new Progress<string>(AddLine);
            exitCode = await Task.Run(() => StartInstaller(logLines));
        }
        catch (Exception error)
        {
            AddLine(error.Message);
        }

        running = false;
        Environment.ExitCode = exitCode;
        progress.Style = ProgressBarStyle.Continuous;
        if (exitCode == 0 || exitCode == 3010 || exitCode == 1641)
            progress.Value = progress.Maximum;

        switch (exitCode)
        {
            case 0:
                status.Text = planOnly ? Local("Installation plan", "План установки") : Local("Installation complete", "Установка завершена");
                break;
            case 3010:
                status.Text = Local("Installation complete. Restart Windows.", "Установка завершена. Перезагрузите Windows.");
                break;
            case 1641:
                status.Text = Local("A component started a restart.", "Компонент запустил перезагрузку.");
                break;
            default:
                status.Text = Local("Finished with errors", "Завершено с ошибками");
                break;
        }
        logs.Enabled = !planOnly && Directory.Exists(logsDirectory);
        close.Enabled = true;
        AcceptButton = close;
        if (planOnly)
        {
            output.Select(0, 0);
            output.ScrollToCaret();
        }
    }

    private int StartInstaller(IProgress<string> lines)
    {
        string directory = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(directory, "Install.ps1");
        if (!File.Exists(script))
            throw new FileNotFoundException(Local("Extract the entire ZIP before opening Install.exe.", "Распакуйте ZIP целиком и запустите Install.exe."));

        string command = "[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false); "
            + "$ProgressPreference = 'SilentlyContinue'; & $env:WRI_INSTALL_SCRIPT"
            + (planOnly ? " -Plan" : "") + "; exit $LASTEXITCODE";

        var startInfo = new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \"" + command + "\"",
            WorkingDirectory = Path.GetDirectoryName(script),
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };
        startInfo.EnvironmentVariables["WRI_INSTALL_SCRIPT"] = script;

        using (var child = new Process { StartInfo = startInfo })
        {
            child.OutputDataReceived += (sender, args) => { if (args.Data != null) lines.Report(args.Data); };
            child.ErrorDataReceived += (sender, args) => { if (args.Data != null) lines.Report(args.Data); };
            child.Start();
            child.BeginOutputReadLine();
            child.BeginErrorReadLine();
            child.WaitForExit();
            return child.ExitCode;
        }
    }

    private void AddLine(string line)
    {
        output.AppendText(line.TrimEnd() + Environment.NewLine);
        output.ScrollToCaret();
        if (running)
        {
            Match match = PackageLine.Match(line);
            int current;
            int total;
            if (match.Success && int.TryParse(match.Groups[1].Value, out current) &&
                int.TryParse(match.Groups[2].Value, out total) && current > 0 && current <= total)
            {
                progress.Style = ProgressBarStyle.Continuous;
                progress.Maximum = total;
                progress.Value = current - 1;
                status.Text = match.Groups[3].Value + "   ·   " + current + " / " + total;
            }
        }
    }

    private void OpenLogs()
    {
        try
        {
            Process.Start(new ProcessStartInfo(logsDirectory) { UseShellExecute = true });
        }
        catch (Exception error)
        {
            AddLine(error.Message);
        }
    }

    private string Local(string english, string localized)
    {
        return russian ? localized : english;
    }
}
