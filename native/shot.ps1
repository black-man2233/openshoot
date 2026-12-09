$ErrorActionPreference = 'Stop'

$source = @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Automation;

public static class OpenShootShot
{
    private const int VkLeftButton = 0x01;
    private const int VkRightButton = 0x02;
    private const ushort VkReturn = 0x0D;
    private const ushort VkControl = 0x11;
    private const ushort VkC = 0x43;
    private const uint InputKeyboard = 1;
    private const uint KeyUp = 0x0002;
    private const uint KeyUnicode = 0x0004;
    private const uint RootAncestor = 2;
    private const int SwapButtonMetric = 23;
    private static readonly int[] Modifiers = { 0x10, 0x11, 0x12, 0x5B, 0x5C };

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput
    {
        public int Dx;
        public int Dy;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput
    {
        public ushort Vk;
        public ushort Scan;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Keyboard;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Input
    {
        public uint Type;
        public InputUnion Data;
    }

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out NativePoint point);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(NativePoint point);
    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, Input[] inputs, int size);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();

    public static int Run(bool nudge)
    {
        EnableDpiAwareness();
        Emit("{\"ready\":true}");
        NativePoint click;
        bool clicked = WaitForClick(TimeSpan.FromSeconds(12), out click);
        if (!clicked)
        {
            return 0;
        }
        Emit("{\"shot\":true,\"x\":" + click.X + ",\"y\":" + click.Y + "}");
        if (!nudge)
        {
            return 0;
        }
        string reason = Nudge(click);
        if (reason == null)
        {
            Emit("{\"nudge\":\"sent\"}");
        }
        else
        {
            Emit("{\"nudge\":\"skipped\",\"reason\":\"" + reason + "\"}");
        }
        return 0;
    }

    private static string Nudge(NativePoint click)
    {
        WaitUntilReleased(ClickButton(), TimeSpan.FromSeconds(2));
        Thread.Sleep(150);
        IntPtr target = GetAncestor(GetForegroundWindow(), RootAncestor);
        string reason = CheckTarget(target, click);
        if (reason != null)
        {
            return reason;
        }
        if (!WaitForModifiersReleased(TimeSpan.FromSeconds(1.5)))
        {
            return "A modifier key was held down.";
        }
        if (!StillFocused(target))
        {
            return "Focus changed before sending.";
        }
        SendKeys(Chord(VkControl, VkC));
        Thread.Sleep(80);
        if (!StillFocused(target))
        {
            return "Focus changed after Ctrl+C.";
        }
        SendKeys(Text("FASTER"));
        Thread.Sleep(40);
        if (!StillFocused(target))
        {
            return "Focus changed before Enter.";
        }
        SendKeys(Tap(VkReturn));
        return null;
    }

    private static string CheckTarget(IntPtr target, NativePoint click)
    {
        if (target == IntPtr.Zero)
        {
            return "No window has focus.";
        }
        IntPtr clickedRoot = GetAncestor(WindowFromPoint(click), RootAncestor);
        if (clickedRoot != target)
        {
            return "The clicked window did not take focus.";
        }
        uint processId;
        GetWindowThreadProcessId(target, out processId);
        if (processId == (uint)Process.GetCurrentProcess().Id)
        {
            return "The click landed on OpenShoot.";
        }
        string windowClass = ClassOf(target);
        if (windowClass == "CASCADIA_HOSTING_WINDOW_CLASS" || windowClass == "ConsoleWindowClass")
        {
            return null;
        }
        return CheckTextField(processId, click);
    }

    private static string CheckTextField(uint processId, NativePoint click)
    {
        try
        {
            AutomationElement focused = AutomationElement.FocusedElement;
            if (focused == null)
            {
                return "Nothing is focused.";
            }
            AutomationElement.AutomationElementInformation info = focused.Current;
            bool isTextControl = info.ControlType == ControlType.Edit || info.ControlType == ControlType.Document;
            if ((uint)info.ProcessId != processId || !isTextControl)
            {
                return "Not a text field or terminal.";
            }
            if (info.IsPassword || !info.IsEnabled)
            {
                return "That field is protected.";
            }
            object pattern;
            bool hasValue = focused.TryGetCurrentPattern(ValuePattern.Pattern, out pattern);
            if (hasValue && ((ValuePattern)pattern).Current.IsReadOnly)
            {
                return "That field is read-only.";
            }
            System.Windows.Rect bounds = info.BoundingRectangle;
            if (!bounds.Contains(click.X, click.Y))
            {
                return "The click was outside the focused field.";
            }
            return null;
        }
        catch (ElementNotAvailableException)
        {
            return "The field could not be checked.";
        }
        catch (InvalidOperationException)
        {
            return "The field could not be checked.";
        }
        catch (COMException)
        {
            return "The field could not be checked.";
        }
    }

    private static bool StillFocused(IntPtr target)
    {
        IntPtr current = GetAncestor(GetForegroundWindow(), RootAncestor);
        return current == target && !AnyModifierDown();
    }

    private static bool WaitForClick(TimeSpan timeout, out NativePoint click)
    {
        int button = ClickButton();
        Stopwatch clock = Stopwatch.StartNew();
        bool released = !IsDown(button);
        while (clock.Elapsed < timeout)
        {
            bool down = IsDown(button);
            if (!down)
            {
                released = true;
            }
            else if (released && GetCursorPos(out click))
            {
                return true;
            }
            Thread.Sleep(8);
        }
        click = new NativePoint();
        return false;
    }

    private static void WaitUntilReleased(int button, TimeSpan timeout)
    {
        Stopwatch clock = Stopwatch.StartNew();
        while (IsDown(button) && clock.Elapsed < timeout)
        {
            Thread.Sleep(10);
        }
    }

    private static bool WaitForModifiersReleased(TimeSpan timeout)
    {
        Stopwatch clock = Stopwatch.StartNew();
        while (AnyModifierDown())
        {
            if (clock.Elapsed > timeout)
            {
                return false;
            }
            Thread.Sleep(10);
        }
        return true;
    }

    private static bool AnyModifierDown()
    {
        foreach (int key in Modifiers)
        {
            if (IsDown(key))
            {
                return true;
            }
        }
        return false;
    }

    private static int ClickButton()
    {
        bool swapped = GetSystemMetrics(SwapButtonMetric) != 0;
        if (swapped)
        {
            return VkRightButton;
        }
        return VkLeftButton;
    }

    private static bool IsDown(int key)
    {
        return (GetAsyncKeyState(key) & 0x8000) != 0;
    }

    private static string ClassOf(IntPtr window)
    {
        StringBuilder name = new StringBuilder(256);
        GetClassName(window, name, name.Capacity);
        return name.ToString();
    }

    private static Input Key(ushort vk, ushort scan, uint flags)
    {
        Input input = new Input();
        input.Type = InputKeyboard;
        input.Data.Keyboard.Vk = vk;
        input.Data.Keyboard.Scan = scan;
        input.Data.Keyboard.Flags = flags;
        return input;
    }

    private static Input[] Chord(ushort modifier, ushort key)
    {
        return new[] { Key(modifier, 0, 0), Key(key, 0, 0), Key(key, 0, KeyUp), Key(modifier, 0, KeyUp) };
    }

    private static Input[] Tap(ushort key)
    {
        return new[] { Key(key, 0, 0), Key(key, 0, KeyUp) };
    }

    private static Input[] Text(string text)
    {
        Input[] inputs = new Input[text.Length * 2];
        for (int i = 0; i < text.Length; i++)
        {
            inputs[i * 2] = Key(0, text[i], KeyUnicode);
            inputs[i * 2 + 1] = Key(0, text[i], KeyUnicode | KeyUp);
        }
        return inputs;
    }

    private static void SendKeys(Input[] inputs)
    {
        uint sent = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(Input)));
        if (sent != inputs.Length)
        {
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Windows blocked the keystrokes.");
        }
    }

    private static void EnableDpiAwareness()
    {
        try
        {
            SetProcessDpiAwarenessContext(new IntPtr(-4));
        }
        catch (EntryPointNotFoundException)
        {
            SetProcessDPIAware();
        }
    }

    private static void Emit(string line)
    {
        Console.Out.WriteLine(line);
        Console.Out.Flush();
    }
}
'@

try {
    Add-Type -TypeDefinition $source -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, WindowsBase
    $nudge = $env:OPENSHOOT_NUDGE -eq '1'
    $code = [OpenShootShot]::Run($nudge)
    exit $code
}
catch {
    $message = $_.Exception.Message -replace '[\r\n]+', ' '
    $line = @{ error = "Windows helper failed: $message" } | ConvertTo-Json -Compress
    [Console]::Out.WriteLine($line)
    [Console]::Out.Flush()
    exit 1
}
