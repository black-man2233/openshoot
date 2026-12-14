$ErrorActionPreference = 'Stop'

$source = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Automation;

public sealed class OpenShootShot
{
    private const int KeyboardHook = 13;
    private const int MouseHook = 14;
    private const int MouseMove = 0x0200;
    private const int LeftDown = 0x0201;
    private const int LeftUp = 0x0202;
    private const int RightDown = 0x0204;
    private const int RightUp = 0x0205;
    private const int LastMouseMessage = 0x020E;
    private const uint InputKeyboard = 1;
    private const uint KeyUp = 2;
    private const uint KeyUnicode = 4;
    private const ushort ReturnKey = 0x0D;
    private const ushort ReturnScanCode = 0x1C;
    private const uint RootAncestor = 2;
    private const uint AllInput = 0x04FF;
    private const uint InputAvailable = 4;
    private const int LoopMs = 8;
    private const int StaleButtonMs = 500;
    private static readonly IntPtr SyntheticTag = new IntPtr(0x4F534854);
    private static readonly int[] ModifiersAndEnter = { 0x0D, 0x10, 0x11, 0x12, 0x5B, 0x5C };
    private static readonly int[] MouseButtons = { 0x01, 0x02, 0x04, 0x05, 0x06 };

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiInfo
    {
        public int Size;
        public uint Flags;
        public IntPtr Active;
        public IntPtr Focus;
        public IntPtr Capture;
        public IntPtr MenuOwner;
        public IntPtr MoveSize;
        public IntPtr Caret;
        public NativeRect CaretRect;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseHookData
    {
        public NativePoint Point;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardHookData
    {
        public uint Key;
        public uint Scan;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Message
    {
        public IntPtr Window;
        public uint Id;
        public IntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public NativePoint Point;
        public uint Private;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput
    {
        public ushort Key;
        public ushort Scan;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput
    {
        public int X;
        public int Y;
        public uint Data;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputData
    {
        [FieldOffset(0)] public KeyboardInput Keyboard;
        [FieldOffset(0)] public MouseInput Mouse;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Input
    {
        public uint Type;
        public InputData Data;
    }

    private sealed class NudgeRequest
    {
        public NativePoint Point { get; private set; }
        public IntPtr Window { get; private set; }
        public IntPtr Root { get; private set; }
        public uint ThreadId { get; private set; }
        public uint ProcessId { get; private set; }
        public int Generation { get; private set; }
        public long? ReleasedAt { get; set; }

        public NudgeRequest(NativePoint point, int generation)
        {
            Point = point;
            Generation = generation;
            Window = WindowFromPoint(point);
            Root = GetAncestor(Window, RootAncestor);
            uint processId;
            ThreadId = GetWindowThreadProcessId(Window, out processId);
            ProcessId = processId;
        }
    }

    private delegate IntPtr HookCallback(int code, IntPtr message, IntPtr data);

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out NativePoint point);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] private static extern uint GetDoubleClickTime();
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(NativePoint point);
    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint threadId, ref GuiInfo info);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, Input[] inputs, int size);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern IntPtr SetWindowsHookEx(int type, HookCallback callback, IntPtr module, uint threadId);
    [DllImport("user32.dll")] private static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] private static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr message, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool PeekMessage(out Message message, IntPtr window, uint first, uint last, uint remove);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr DispatchMessage(ref Message message);
    [DllImport("user32.dll")] private static extern uint MsgWaitForMultipleObjectsEx(uint count, IntPtr[] handles, uint milliseconds, uint wakeMask, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandle(string name);
    [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr CreateCursor(IntPtr instance, int hotX, int hotY, int width, int height, byte[] andPlane, byte[] xorPlane);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetSystemCursor(IntPtr cursor, uint id);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SystemParametersInfo(uint action, uint parameter, IntPtr value, uint flags);

    private const uint ReloadCursors = 0x0057;
    private static readonly uint[] PointerCursors = { 32512, 32513, 32515, 32649, 32650 };
    private static volatile bool outputClosed;
    private static volatile bool stopRequested;

    private readonly Process parent;
    private readonly bool nudge;
    private readonly string[] lines;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Queue<NativePoint> shots = new Queue<NativePoint>();
    private readonly Random random = new Random();
    private int primaryDownMessage;
    private int primaryUpMessage;
    private int primaryKey;
    private int dragX;
    private int dragY;
    private uint settleMs;
    private bool primaryDown;
    private long primaryDownAt;
    private NudgeRequest pending;
    private int cancelled;
    private int generation;
    private int busy;
    private int lastLine = -1;

    private OpenShootShot(Process parent, bool nudge, string[] lines)
    {
        this.parent = parent;
        this.nudge = nudge;
        this.lines = lines;
    }

    public static void Run(bool nudge, string[] lines, int parentId)
    {
        if (lines == null)
        {
            throw new ArgumentNullException("lines");
        }
        using (Process parent = Process.GetProcessById(parentId))
        {
            if (parent.Handle != IntPtr.Zero && !parent.HasExited)
            {
                OpenShootShot session = new OpenShootShot(parent, nudge, lines);
                session.Listen();
            }
        }
    }

    private void Listen()
    {
        EnableDpiAwareness();
        bool swapped = GetSystemMetrics(23) != 0;
        primaryDownMessage = swapped ? RightDown : LeftDown;
        primaryUpMessage = swapped ? RightUp : LeftUp;
        primaryKey = swapped ? 0x02 : 0x01;
        primaryDown = IsDown(primaryKey);
        primaryDownAt = clock.ElapsedMilliseconds;
        dragX = Math.Max(1, GetSystemMetrics(68));
        dragY = Math.Max(1, GetSystemMetrics(69));
        settleMs = GetDoubleClickTime();
        IntPtr module = GetModuleHandle(null);
        HookCallback mouseCallback = OnMouse;
        HookCallback keyboardCallback = OnKeyboard;
        IntPtr mouseHook = SetWindowsHookEx(MouseHook, mouseCallback, module, 0);
        if (mouseHook == IntPtr.Zero)
        {
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not monitor desktop clicks.");
        }
        IntPtr keyboardHook = IntPtr.Zero;
        Thread inputWatcher = new Thread(WatchInput);
        inputWatcher.IsBackground = true;
        inputWatcher.Start();
        RestoreCursors();
        try
        {
            HideCursors();
            if (nudge && lines.Length > 0)
            {
                keyboardHook = SetWindowsHookEx(KeyboardHook, keyboardCallback, module, 0);
                if (keyboardHook == IntPtr.Zero)
                {
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not monitor keyboard changes for nudges.");
                }
            }
            Emit("{\"ready\":true}");
            Pump();
        }
        finally
        {
            RestoreCursors();
            Interlocked.Increment(ref generation);
            if (keyboardHook != IntPtr.Zero)
            {
                UnhookWindowsHookEx(keyboardHook);
            }
            UnhookWindowsHookEx(mouseHook);
            GC.KeepAlive(keyboardCallback);
            GC.KeepAlive(mouseCallback);
        }
    }

    private static void WatchInput()
    {
        try
        {
            Console.In.ReadToEnd();
        }
        catch (IOException)
        {
        }
        stopRequested = true;
    }

    private static void HideCursors()
    {
        byte[] andPlane = new byte[128];
        byte[] xorPlane = new byte[128];
        for (int i = 0; i < andPlane.Length; i++)
        {
            andPlane[i] = 0xFF;
        }
        foreach (uint id in PointerCursors)
        {
            IntPtr blank = CreateCursor(IntPtr.Zero, 0, 0, 32, 32, andPlane, xorPlane);
            if (blank == IntPtr.Zero || !SetSystemCursor(blank, id))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not swap the mouse pointer.");
            }
        }
    }

    private static void RestoreCursors()
    {
        SystemParametersInfo(ReloadCursors, 0, IntPtr.Zero, 0);
    }

    private void Pump()
    {
        NativePoint? lastPosition = null;
        long lastMoveAt = -LoopMs;
        while (!parent.HasExited && !outputClosed && !stopRequested)
        {
            Message message;
            while (PeekMessage(out message, IntPtr.Zero, 0, 0, 1))
            {
                DispatchMessage(ref message);
            }
            long now = clock.ElapsedMilliseconds;
            NativePoint position;
            bool moved = GetCursorPos(out position) && (!lastPosition.HasValue || !SamePoint(lastPosition.Value, position));
            if (moved && now - lastMoveAt >= LoopMs)
            {
                EmitPoint("move", position);
                lastPosition = position;
                lastMoveAt = now;
            }
            while (shots.Count != 0)
            {
                EmitPoint("shot", shots.Dequeue());
            }
            while (cancelled > 0)
            {
                EmitNudge(false);
                cancelled--;
            }
            if (primaryDown && now - primaryDownAt > StaleButtonMs && !IsDown(primaryKey))
            {
                primaryDown = false;
                CancelPending();
            }
            StartPendingNudge();
            MsgWaitForMultipleObjectsEx(0, null, LoopMs, AllInput, InputAvailable);
        }
    }

    private IntPtr OnMouse(int code, IntPtr message, IntPtr data)
    {
        if (code == 0)
        {
            int id = message.ToInt32();
            bool primary = id == primaryDownMessage || id == primaryUpMessage;
            bool interesting = nudge && id >= MouseMove && id <= LastMouseMessage;
            if (primary || interesting)
            {
                MouseHookData mouse = (MouseHookData)Marshal.PtrToStructure(data, typeof(MouseHookData));
                HandleMouse(id, mouse);
            }
        }
        return CallNextHookEx(IntPtr.Zero, code, message, data);
    }

    private void HandleMouse(int id, MouseHookData mouse)
    {
        bool physical = (mouse.Flags & 3) == 0;
        if (id == primaryDownMessage && physical && !primaryDown)
        {
            primaryDown = true;
            primaryDownAt = clock.ElapsedMilliseconds;
            CancelPending();
            shots.Enqueue(mouse.Point);
            if (nudge && lines.Length > 0 && !AnyDown(ModifiersAndEnter))
            {
                pending = new NudgeRequest(mouse.Point, Volatile.Read(ref generation));
            }
            else if (nudge)
            {
                cancelled++;
            }
        }
        else if (id == primaryUpMessage && physical && primaryDown)
        {
            primaryDown = false;
            FinishClick(mouse.Point);
        }
        else if (nudge && id == MouseMove)
        {
            if (primaryDown && pending != null && !WithinDragThreshold(pending.Point, mouse.Point))
            {
                CancelPending();
            }
        }
        else if (nudge && id != primaryDownMessage && id != primaryUpMessage)
        {
            CancelPending();
        }
        else if (nudge && !physical)
        {
            CancelPending();
        }
    }

    private void FinishClick(NativePoint releasedAt)
    {
        if (pending == null)
        {
            return;
        }
        if (WithinDragThreshold(pending.Point, releasedAt))
        {
            pending.ReleasedAt = clock.ElapsedMilliseconds;
        }
        else
        {
            CancelPending();
        }
    }

    private IntPtr OnKeyboard(int code, IntPtr message, IntPtr data)
    {
        if (code == 0)
        {
            KeyboardHookData key = (KeyboardHookData)Marshal.PtrToStructure(data, typeof(KeyboardHookData));
            if (key.ExtraInfo != SyntheticTag)
            {
                CancelPending();
            }
        }
        return CallNextHookEx(IntPtr.Zero, code, message, data);
    }

    private bool WithinDragThreshold(NativePoint first, NativePoint second)
    {
        return Math.Abs(first.X - second.X) < dragX && Math.Abs(first.Y - second.Y) < dragY;
    }

    private void CancelPending()
    {
        Interlocked.Increment(ref generation);
        if (pending != null)
        {
            pending = null;
            cancelled++;
        }
    }

    private void StartPendingNudge()
    {
        NudgeRequest request = pending;
        if (request == null || !request.ReleasedAt.HasValue || clock.ElapsedMilliseconds - request.ReleasedAt.Value < settleMs)
        {
            return;
        }
        if (Interlocked.CompareExchange(ref busy, 1, 0) != 0)
        {
            CancelPending();
            return;
        }
        pending = null;
        if (!ThreadPool.QueueUserWorkItem(Nudge, request))
        {
            Interlocked.Exchange(ref busy, 0);
            EmitNudge(false);
        }
    }

    private void Nudge(object state)
    {
        bool sent = false;
        try
        {
            sent = TryNudge((NudgeRequest)state);
        }
        catch (ElementNotAvailableException)
        {
        }
        catch (InvalidOperationException)
        {
        }
        catch (COMException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
        catch (Win32Exception)
        {
        }
        finally
        {
            Interlocked.Exchange(ref busy, 0);
            EmitNudge(sent);
        }
    }

    private bool TryNudge(NudgeRequest request)
    {
        AutomationElement target = Verify(request, null);
        if (target == null)
        {
            return false;
        }
        string line = ChooseLine();
        if (!SendText(line))
        {
            return false;
        }
        if (Verify(request, target) == null)
        {
            return false;
        }
        return SendEnter();
    }

    private string ChooseLine()
    {
        int choiceCount = lines.Length;
        if (lastLine >= 0 && lines.Length > 1)
        {
            choiceCount--;
        }
        int choice = random.Next(choiceCount);
        if (choiceCount != lines.Length && choice >= lastLine)
        {
            choice++;
        }
        lastLine = choice;
        return lines[choice];
    }

    private AutomationElement Verify(NudgeRequest request, AutomationElement expected)
    {
        if (!StillCurrent(request))
        {
            return null;
        }
        AutomationElement target = WritableTarget(request);
        if (target == null || (expected != null && !expected.Equals(target)))
        {
            return null;
        }
        if (!StillCurrent(request))
        {
            return null;
        }
        return target;
    }

    private bool StillCurrent(NudgeRequest request)
    {
        if (parent.HasExited || outputClosed || request.Window == IntPtr.Zero || request.Generation != Volatile.Read(ref generation))
        {
            return false;
        }
        if (AnyDown(ModifiersAndEnter) || AnyDown(MouseButtons))
        {
            return false;
        }
        IntPtr hit = WindowFromPoint(request.Point);
        uint processId;
        uint threadId = GetWindowThreadProcessId(hit, out processId);
        if (hit != request.Window || threadId != request.ThreadId || processId != request.ProcessId || processId == parent.Id)
        {
            return false;
        }
        IntPtr foreground = GetForegroundWindow();
        if (foreground == IntPtr.Zero || foreground != request.Root || GetAncestor(hit, RootAncestor) != foreground)
        {
            return false;
        }
        GuiInfo gui = new GuiInfo();
        gui.Size = Marshal.SizeOf(typeof(GuiInfo));
        if (!GetGUIThreadInfo(0, ref gui))
        {
            return false;
        }
        return gui.Active == foreground && gui.Capture == IntPtr.Zero && (gui.Flags & 0x1E) == 0;
    }

    private static AutomationElement WritableTarget(NudgeRequest request)
    {
        AutomationElement focused = AutomationElement.FocusedElement;
        AutomationElement hit = AutomationElement.FromPoint(new Point(request.Point.X, request.Point.Y));
        if (focused == null || hit == null || !focused.Equals(hit))
        {
            return null;
        }
        AutomationElement.AutomationElementInformation info = focused.Current;
        bool usable = info.ProcessId == request.ProcessId && info.HasKeyboardFocus && info.IsEnabled && !info.IsPassword && !info.IsOffscreen;
        if (!usable || !info.BoundingRectangle.Contains(request.Point.X, request.Point.Y))
        {
            return null;
        }
        string hostClass = ClassOf(request.Root);
        bool accepted;
        if (hostClass == "CASCADIA_HOSTING_WINDOW_CLASS")
        {
            accepted = IsTerminalPane(focused, info, "TermControl", ControlType.Text);
        }
        else if (hostClass == "ConsoleWindowClass")
        {
            accepted = IsTerminalPane(focused, info, string.Empty, ControlType.Document) && info.AutomationId == "Text Area";
        }
        else
        {
            accepted = IsWritableField(focused, info);
        }
        if (accepted)
        {
            return focused;
        }
        return null;
    }

    private static bool IsTerminalPane(AutomationElement element, AutomationElement.AutomationElementInformation info, string className, ControlType type)
    {
        object pattern;
        bool classMatches = className.Length == 0 || info.ClassName == className;
        return classMatches && info.ControlType == type && info.IsKeyboardFocusable && element.TryGetCurrentPattern(TextPattern.Pattern, out pattern);
    }

    private static bool IsWritableField(AutomationElement element, AutomationElement.AutomationElementInformation info)
    {
        bool textual = info.ControlType == ControlType.Edit || info.ControlType == ControlType.Document;
        bool addressBar = info.ClassName == "OmniboxViewViews" || info.AutomationId == "urlbar-input";
        if (!textual || addressBar || !info.IsKeyboardFocusable)
        {
            return false;
        }
        object pattern;
        if (!element.TryGetCurrentPattern(ValuePattern.Pattern, out pattern))
        {
            return false;
        }
        return !((ValuePattern)pattern).Current.IsReadOnly;
    }

    private static bool SendText(string text)
    {
        Input[] inputs = new Input[text.Length * 2];
        for (int i = 0; i < text.Length; i++)
        {
            inputs[i * 2] = Key(0, text[i], KeyUnicode);
            inputs[i * 2 + 1] = Key(0, text[i], KeyUnicode | KeyUp);
        }
        return Dispatch(inputs);
    }

    private static bool SendEnter()
    {
        Input[] inputs = { Key(ReturnKey, ReturnScanCode, 0), Key(ReturnKey, ReturnScanCode, KeyUp) };
        return Dispatch(inputs);
    }

    private static bool Dispatch(Input[] inputs)
    {
        uint sent = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(Input)));
        return sent == inputs.Length;
    }

    private static Input Key(ushort key, ushort scan, uint flags)
    {
        Input input = new Input();
        input.Type = InputKeyboard;
        input.Data.Keyboard.Key = key;
        input.Data.Keyboard.Scan = scan;
        input.Data.Keyboard.Flags = flags;
        input.Data.Keyboard.ExtraInfo = SyntheticTag;
        return input;
    }

    private static bool SamePoint(NativePoint first, NativePoint second)
    {
        return first.X == second.X && first.Y == second.Y;
    }

    private static bool AnyDown(int[] keys)
    {
        foreach (int key in keys)
        {
            if (IsDown(key))
            {
                return true;
            }
        }
        return false;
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

    private static void EmitPoint(string kind, NativePoint point)
    {
        Emit(string.Format(CultureInfo.InvariantCulture, "{{\"{0}\":true,\"x\":{1},\"y\":{2}}}", kind, point.X, point.Y));
    }

    private static void EmitNudge(bool sent)
    {
        Emit(sent ? "{\"nudge\":\"sent\"}" : "{\"nudge\":\"skipped\"}");
    }

    private static void Emit(string line)
    {
        try
        {
            Console.Out.WriteLine(line);
            Console.Out.Flush();
        }
        catch (IOException)
        {
            outputClosed = true;
        }
    }
}
'@

try {
    $parentId = 0
    if (-not [int]::TryParse($env:OPENSHOOT_PARENT_PID, [ref]$parentId) -or $parentId -le 0) {
        throw 'Missing or invalid desktop app process ID.'
    }
    $nudge = $env:OPENSHOOT_NUDGE -eq '1'
    [string[]]$lines = @()
    $whitespace = '[ \t\r\n]*'
    $quotedString = '"(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*"'
    $moreStrings = '(?:{0},{0}{1})*' -f $whitespace, $quotedString
    $arrayPattern = '\A{0}\[{0}{1}{2}{0}\]{0}\z' -f $whitespace, $quotedString, $moreStrings
    if ($nudge -and $env:OPENSHOOT_LINES -cmatch $arrayPattern) {
        $json = '{"lines":' + $env:OPENSHOOT_LINES + '}'
        $parsed = ConvertFrom-Json -InputObject $json
        $valid = $true
        foreach ($line in $parsed.lines) {
            if ($line -isnot [string] -or $line.Length -gt 120 -or $line -cnotmatch '\A[a-z]+( [a-z]+)*\z') {
                $valid = $false
                break
            }
        }
        if ($valid) {
            $lines = @($parsed.lines | Select-Object -Unique)
        }
    }
    Add-Type -TypeDefinition $source -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, WindowsBase
    [OpenShootShot]::Run($nudge, $lines, $parentId)
    exit 0
}
catch {
    $message = $_.Exception.Message -replace '[\r\n]+', ' '
    $line = @{ error = "Windows helper failed: $message" } | ConvertTo-Json -Compress
    [Console]::Out.WriteLine($line)
    [Console]::Out.Flush()
    exit 1
}
