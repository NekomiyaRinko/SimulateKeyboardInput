param(
    [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Windows.Forms

if (-not ('SimulateKeyboardInput.KeyboardInput' -as [type])) {
    $source = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Threading;

namespace SimulateKeyboardInput
{
    using System.Windows.Forms;
    public sealed class Stroke
    {
        public ushort VirtualKey { get; private set; }
        public ushort ScanCode { get; private set; }
        public uint Flags { get; private set; }

        internal Stroke(ushort virtualKey, ushort scanCode, uint flags)
        {
            VirtualKey = virtualKey;
            ScanCode = scanCode;
            Flags = flags;
        }
    }

    public sealed class ShortcutConfiguration
    {
        public const uint ModifierAlt = 0x0001;
        public const uint ModifierControl = 0x0002;
        public const uint ModifierShift = 0x0004;

        public uint Modifiers { get; private set; }
        public uint VirtualKey { get; private set; }

        private static string SettingsPath
        {
            get
            {
                return Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                    "SimulateKeyboardInput",
                    "shortcut.conf");
            }
        }

        internal ShortcutConfiguration(uint modifiers, uint virtualKey)
        {
            if (!IsValid(modifiers, virtualKey))
                throw new ArgumentException("The shortcut must include a modifier and a non-modifier key.");
            Modifiers = modifiers;
            VirtualKey = virtualKey;
        }

        public static ShortcutConfiguration CreateDefault()
        {
            return new ShortcutConfiguration(ModifierControl | ModifierAlt, (uint)Keys.I);
        }

        public static ShortcutConfiguration Load()
        {
            return LoadFrom(SettingsPath);
        }

        public static ShortcutConfiguration LoadFrom(string path)
        {
            try
            {
                if (File.Exists(path))
                {
                    ShortcutConfiguration saved = Parse(File.ReadAllText(path));
                    if (saved != null)
                        return saved;
                }
            }
            catch
            {
                // A missing or unreadable settings file falls back to the default shortcut.
            }
            return CreateDefault();
        }

        public static ShortcutConfiguration Parse(string value)
        {
            if (String.IsNullOrWhiteSpace(value))
                return null;
            string[] parts = value.Trim().Split('|');
            uint modifiers;
            uint virtualKey;
            if (parts.Length != 2 ||
                !UInt32.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out modifiers) ||
                !UInt32.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out virtualKey) ||
                !IsValid(modifiers, virtualKey))
                return null;
            return new ShortcutConfiguration(modifiers, virtualKey);
        }

        public void Save()
        {
            SaveTo(SettingsPath);
        }

        public void SaveTo(string path)
        {
            if (String.IsNullOrWhiteSpace(path))
                throw new ArgumentException("A settings path is required.", "path");
            path = Path.GetFullPath(path);
            string directory = Path.GetDirectoryName(path);
            Directory.CreateDirectory(directory);
            string temporaryPath = path + ".tmp";
            try
            {
                string value = Modifiers.ToString(CultureInfo.InvariantCulture) + "|" +
                    VirtualKey.ToString(CultureInfo.InvariantCulture);
                File.WriteAllText(temporaryPath, value, new UTF8Encoding(false));
                if (File.Exists(path))
                    File.Replace(temporaryPath, path, null);
                else
                    File.Move(temporaryPath, path);
            }
            finally
            {
                if (File.Exists(temporaryPath))
                    File.Delete(temporaryPath);
            }
        }

        public string DisplayText()
        {
            List<string> parts = new List<string>();
            if ((Modifiers & ModifierControl) != 0)
                parts.Add("Ctrl");
            if ((Modifiers & ModifierAlt) != 0)
                parts.Add("Alt");
            if ((Modifiers & ModifierShift) != 0)
                parts.Add("Shift");
            parts.Add(FormatKey((Keys)VirtualKey));
            return String.Join("+", parts.ToArray());
        }

        private static string FormatKey(Keys key)
        {
            int value = (int)key;
            if (value >= (int)Keys.D0 && value <= (int)Keys.D9)
                return ((char)('0' + value - (int)Keys.D0)).ToString();
            switch (value)
            {
                case 0xBA: return ";";
                case 0xBB: return "+";
                case 0xBC: return ",";
                case 0xBD: return "-";
                case 0xBE: return ".";
                case 0xBF: return "/";
                case 0xC0: return "`";
                case 0xDB: return "[";
                case 0xDC: return "\\";
                case 0xDD: return "]";
                case 0xDE: return "'";
                default: return key.ToString();
            }
        }

        private static bool IsValid(uint modifiers, uint virtualKey)
        {
            uint validModifiers = ModifierAlt | ModifierControl | ModifierShift;
            if (modifiers == 0 || (modifiers & ~validModifiers) != 0 || virtualKey == 0 || virtualKey > 255)
                return false;

            Keys key = (Keys)virtualKey;
            return key != Keys.ControlKey && key != Keys.ShiftKey && key != Keys.Menu &&
                key != Keys.LControlKey && key != Keys.RControlKey &&
                key != Keys.LShiftKey && key != Keys.RShiftKey &&
                key != Keys.LMenu && key != Keys.RMenu;
        }
    }

    public static class KeyboardInput
    {
        public const uint KeyEventExtended = 0x0001;
        public const uint KeyEventKeyUp = 0x0002;
        public const uint KeyEventUnicode = 0x0004;
        public const uint KeyEventScanCode = 0x0008;
        private const uint MapVirtualKeyToScanCodeEx = 4;
        private const uint InputKeyboard = 1;
        private const ushort VkTab = 0x09;
        private const ushort VkReturn = 0x0D;
        private const int BatchSize = 512;

        [StructLayout(LayoutKind.Sequential)]
        private struct NativeInput
        {
            public uint Type;
            public InputUnion Union;
        }

        [StructLayout(LayoutKind.Explicit)]
        private struct InputUnion
        {
            [FieldOffset(0)]
            public MouseData Mouse;

            [FieldOffset(0)]
            public KeyboardData Keyboard;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MouseData
        {
            public int X;
            public int Y;
            public uint MouseDataValue;
            public uint Flags;
            public uint Time;
            public UIntPtr ExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct KeyboardData
        {
            public ushort VirtualKey;
            public ushort ScanCode;
            public uint Flags;
            public uint Time;
            public UIntPtr ExtraInfo;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint inputCount, NativeInput[] inputs, int inputSize);

        [DllImport("user32.dll")]
        private static extern uint MapVirtualKey(uint virtualKey, uint mapType);

        public static string ReadText(string path)
        {
            return DecodeBytes(File.ReadAllBytes(path));
        }

        public static string DecodeBytes(byte[] bytes)
        {
            if (bytes == null)
                throw new ArgumentNullException("bytes");

            if (StartsWith(bytes, 0xFF, 0xFE, 0x00, 0x00))
                return Encoding.UTF32.GetString(bytes, 4, bytes.Length - 4);
            if (StartsWith(bytes, 0x00, 0x00, 0xFE, 0xFF))
                return new UTF32Encoding(true, false, true).GetString(bytes, 4, bytes.Length - 4);
            if (StartsWith(bytes, 0xEF, 0xBB, 0xBF))
                return new UTF8Encoding(false, true).GetString(bytes, 3, bytes.Length - 3);
            if (StartsWith(bytes, 0xFF, 0xFE))
                return Encoding.Unicode.GetString(bytes, 2, bytes.Length - 2);
            if (StartsWith(bytes, 0xFE, 0xFF))
                return Encoding.BigEndianUnicode.GetString(bytes, 2, bytes.Length - 2);

            try
            {
                return new UTF8Encoding(false, true).GetString(bytes);
            }
            catch (DecoderFallbackException)
            {
                return Encoding.Default.GetString(bytes);
            }
        }

        private static bool StartsWith(byte[] bytes, params byte[] prefix)
        {
            if (bytes.Length < prefix.Length)
                return false;
            for (int i = 0; i < prefix.Length; i++)
            {
                if (bytes[i] != prefix[i])
                    return false;
            }
            return true;
        }

        public static string ReadClipboardText()
        {
            ExternalException lastError = null;
            for (int attempt = 0; attempt < 5; attempt++)
            {
                try
                {
                    if (Clipboard.ContainsText(TextDataFormat.UnicodeText))
                        return Clipboard.GetText(TextDataFormat.UnicodeText);
                    if (Clipboard.ContainsText())
                        return Clipboard.GetText();
                    return String.Empty;
                }
                catch (ExternalException ex)
                {
                    lastError = ex;
                    Thread.Sleep(20);
                }
            }
            throw new IOException("\u526A\u8D34\u677F\u5F53\u524D\u88AB\u5176\u4ED6\u7A0B\u5E8F\u5360\u7528\uFF0C\u8BF7\u7A0D\u540E\u91CD\u8BD5\u3002", lastError);
        }

        public static List<Stroke> BuildStrokes(string text)
        {
            List<Stroke> result = new List<Stroke>();
            ForEachKey(text, delegate(ushort virtualKey, ushort scanCode, uint flags)
            {
                result.Add(new Stroke(virtualKey, scanCode, flags));
                result.Add(new Stroke(virtualKey, scanCode, flags | KeyEventKeyUp));
            });
            return result;
        }

        public static void SendText(string text)
        {
            List<NativeInput> batch = new List<NativeInput>(BatchSize);
            ForEachKey(text, delegate(ushort virtualKey, ushort scanCode, uint flags)
            {
                batch.Add(CreateInput(virtualKey, scanCode, flags));
                batch.Add(CreateInput(virtualKey, scanCode, flags | KeyEventKeyUp));
                if (batch.Count >= BatchSize)
                    SendBatch(batch);
            });
            SendBatch(batch);
        }

        public static bool SendTextCancellable(string text, Func<bool> cancellationRequested)
        {
            if (cancellationRequested == null)
                cancellationRequested = delegate { return false; };

            List<NativeInput> batch = new List<NativeInput>(BatchSize);
            bool completed = ForEachCharacter(text, delegate(char first, char second, int codeUnitCount)
            {
                if (cancellationRequested())
                    return false;

                if (first == '\r')
                    AddKeyPair(batch, VkReturn, 0, 0);
                else if (first == '\t')
                    AddKeyPair(batch, VkTab, 0, 0);
                else
                {
                    for (int i = 0; i < codeUnitCount; i++)
                    {
                        char current = i == 0 ? first : second;
                        AddKeyPair(batch, 0, current, KeyEventUnicode);
                    }
                }

                if (batch.Count >= BatchSize)
                    SendBatch(batch);
                return true;
            });
            if (!completed || cancellationRequested())
                return false;
            SendBatch(batch);
            return true;
        }

        public static void SendKeyChord(string chord)
        {
            List<Stroke> strokes = BuildKeyChordStrokes(chord);
            List<NativeInput> inputs = new List<NativeInput>(strokes.Count);
            for (int i = 0; i < strokes.Count; i++)
                inputs.Add(CreateInput(strokes[i].VirtualKey, strokes[i].ScanCode, strokes[i].Flags));
            SendBatch(inputs);
        }

        public static List<Stroke> BuildKeyChordStrokes(string chord)
        {
            List<Keys> keys = ManualProgramValidator.ParseKeyChord(chord);
            List<Stroke> strokes = new List<Stroke>(keys.Count * 2);
            for (int i = 0; i < keys.Count; i++)
                strokes.Add(BuildKeyStroke((ushort)keys[i], false));
            for (int i = keys.Count - 1; i >= 0; i--)
                strokes.Add(BuildKeyStroke((ushort)keys[i], true));
            return strokes;
        }

        private static Stroke BuildKeyStroke(ushort virtualKey, bool keyUp)
        {
            ushort extendedScanCode;
            if (TryGetExtendedScanCode(virtualKey, out extendedScanCode))
            {
                uint extendedFlags = KeyEventScanCode | KeyEventExtended;
                if (keyUp)
                    extendedFlags |= KeyEventKeyUp;
                return new Stroke(0, extendedScanCode, extendedFlags);
            }

            uint mappedScanCode = MapVirtualKey(virtualKey, MapVirtualKeyToScanCodeEx);
            uint prefix = mappedScanCode & 0xFF00;
            if (mappedScanCode != 0 && prefix == 0xE000)
            {
                uint flags = KeyEventScanCode | KeyEventExtended;
                if (keyUp)
                    flags |= KeyEventKeyUp;
                return new Stroke(0, (ushort)(mappedScanCode & 0xFF), flags);
            }

            uint virtualKeyFlags = IsExtendedVirtualKey(virtualKey) ? KeyEventExtended : 0;
            if (keyUp)
                virtualKeyFlags |= KeyEventKeyUp;
            return new Stroke(virtualKey, 0, virtualKeyFlags);
        }

        private static bool TryGetExtendedScanCode(ushort virtualKey, out ushort scanCode)
        {
            switch (virtualKey)
            {
                case 0x21: scanCode = 0x49; return true; // Page Up (E0 49)
                case 0x22: scanCode = 0x51; return true; // Page Down (E0 51)
                case 0x23: scanCode = 0x4F; return true; // End (E0 4F)
                case 0x24: scanCode = 0x47; return true; // Home (E0 47)
                case 0x25: scanCode = 0x4B; return true; // Left (E0 4B)
                case 0x26: scanCode = 0x48; return true; // Up (E0 48)
                case 0x27: scanCode = 0x4D; return true; // Right (E0 4D)
                case 0x28: scanCode = 0x50; return true; // Down (E0 50)
                case 0x2C: scanCode = 0x37; return true; // Print Screen (E0 37)
                case 0x2D: scanCode = 0x52; return true; // Insert (E0 52)
                case 0x2E: scanCode = 0x53; return true; // Delete (E0 53)
                case 0x5B: scanCode = 0x5B; return true; // Left Windows (E0 5B)
                case 0x5C: scanCode = 0x5C; return true; // Right Windows (E0 5C)
                case 0x5D: scanCode = 0x5D; return true; // Applications (E0 5D)
                case 0x6F: scanCode = 0x35; return true; // Keypad Divide (E0 35)
                case 0x90: scanCode = 0x45; return true; // Num Lock (E0 45)
                default:
                    scanCode = 0;
                    return false;
            }
        }

        private static bool IsExtendedVirtualKey(ushort virtualKey)
        {
            switch (virtualKey)
            {
                case 0x21: // Page Up
                case 0x22: // Page Down
                case 0x23: // End
                case 0x24: // Home
                case 0x25: // Left
                case 0x26: // Up
                case 0x27: // Right
                case 0x28: // Down
                case 0x2C: // Print Screen
                case 0x2D: // Insert
                case 0x2E: // Delete
                case 0x5B: // Left Windows
                case 0x5C: // Right Windows
                case 0x5D: // Applications
                case 0x6F: // Keypad Divide
                case 0x90: // Num Lock
                    return true;
                default:
                    return false;
            }
        }

        public static bool SendTextWithInterval(string text, int intervalMilliseconds, Func<bool> cancellationRequested)
        {
            return ForEachCharacterWithInterval(text, intervalMilliseconds, cancellationRequested,
                delegate(char first, char second, int codeUnitCount)
            {
                List<NativeInput> inputs = new List<NativeInput>(4);
                if (first == '\r')
                {
                    AddKeyPair(inputs, VkReturn, 0, 0);
                }
                else if (first == '\t')
                {
                    AddKeyPair(inputs, VkTab, 0, 0);
                }
                else
                {
                    for (int i = 0; i < codeUnitCount; i++)
                    {
                        char current = i == 0 ? first : second;
                        AddKeyPair(inputs, 0, current, KeyEventUnicode);
                    }
                }

                SendBatch(inputs);
            },
                delegate(int milliseconds) { Thread.Sleep(milliseconds); });
        }

        private static bool ForEachCharacterWithInterval(string text, int intervalMilliseconds,
            Func<bool> cancellationRequested, Action<char, char, int> emitCharacter, Action<int> wait)
        {
            if (intervalMilliseconds < 1 || intervalMilliseconds > 1000)
                throw new ArgumentOutOfRangeException("intervalMilliseconds", "The character interval must be between 1 and 1000 milliseconds.");
            if (cancellationRequested == null)
                cancellationRequested = delegate { return false; };
            if (emitCharacter == null)
                throw new ArgumentNullException("emitCharacter");
            if (wait == null)
                throw new ArgumentNullException("wait");

            int sentCharacters = 0;
            return ForEachCharacter(text, delegate(char first, char second, int codeUnitCount)
            {
                if (cancellationRequested())
                    return false;
                if (sentCharacters > 0)
                {
                    wait(intervalMilliseconds);
                    if (cancellationRequested())
                        return false;
                }

                emitCharacter(first, second, codeUnitCount);
                sentCharacters++;
                return true;
            });
        }

        private static void AddKeyPair(List<NativeInput> inputs, ushort virtualKey, ushort scanCode, uint flags)
        {
            inputs.Add(CreateInput(virtualKey, scanCode, flags));
            inputs.Add(CreateInput(virtualKey, scanCode, flags | KeyEventKeyUp));
        }

        private static bool ForEachCharacter(string text, Func<char, char, int, bool> emit)
        {
            if (text == null)
                throw new ArgumentNullException("text");

            for (int i = 0; i < text.Length; i++)
            {
                char current = text[i];
                if (current == '\r')
                {
                    if (i + 1 < text.Length && text[i + 1] == '\n')
                        i++;
                    if (!emit('\r', '\0', 1))
                        return false;
                }
                else if (current == '\n')
                {
                    if (!emit('\r', '\0', 1))
                        return false;
                }
                else if (current == '\t')
                {
                    if (!emit('\t', '\0', 1))
                        return false;
                }
                else if (Char.IsHighSurrogate(current) && i + 1 < text.Length && Char.IsLowSurrogate(text[i + 1]))
                {
                    if (!emit(current, text[++i], 2))
                        return false;
                }
                else if (!emit(current, '\0', 1))
                {
                    return false;
                }
            }
            return true;
        }

        private static int CountLogicalCharacters(string text)
        {
            int count = 0;
            ForEachCharacter(text, delegate(char first, char second, int codeUnitCount)
            {
                count++;
                return true;
            });
            return count;
        }

        private static void ForEachKey(string text, Action<ushort, ushort, uint> emit)
        {
            if (text == null)
                throw new ArgumentNullException("text");

            for (int i = 0; i < text.Length; i++)
            {
                char current = text[i];
                if (current == '\r')
                {
                    if (i + 1 < text.Length && text[i + 1] == '\n')
                        i++;
                    emit(VkReturn, 0, 0);
                }
                else if (current == '\n')
                {
                    emit(VkReturn, 0, 0);
                }
                else if (current == '\t')
                {
                    emit(VkTab, 0, 0);
                }
                else
                {
                    emit(0, current, KeyEventUnicode);
                }
            }
        }

        private static NativeInput CreateInput(ushort virtualKey, ushort scanCode, uint flags)
        {
            NativeInput input = new NativeInput();
            input.Type = InputKeyboard;
            input.Union.Keyboard = new KeyboardData
            {
                VirtualKey = virtualKey,
                ScanCode = scanCode,
                Flags = flags,
                Time = 0,
                ExtraInfo = UIntPtr.Zero
            };
            return input;
        }

        private static void SendBatch(List<NativeInput> batch)
        {
            if (batch.Count == 0)
                return;

            NativeInput[] inputs = batch.ToArray();
            uint inserted = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(NativeInput)));
            if (inserted != inputs.Length)
            {
                int error = Marshal.GetLastWin32Error();
                throw new Win32Exception(error,
                    "Windows did not accept all simulated keyboard input. The target may be elevated or may block injected input.");
            }
            batch.Clear();
        }

        public static string RunSelfTests()
        {
            int expectedInputSize = IntPtr.Size == 8 ? 40 : 28;
            Assert(Marshal.SizeOf(typeof(NativeInput)) == expectedInputSize,
                "Native INPUT structure has an unexpected size for this architecture.");

            List<Stroke> strokes = BuildStrokes("A\tB\r\nC\nD\rE");
            Assert(strokes.Count == 18, "CRLF must produce one Enter; LF and CR must each produce one Enter.");
            AssertKey(strokes, 0, 0, (ushort)'A', KeyEventUnicode);
            AssertKey(strokes, 1, VkTab, 0, 0);
            AssertKey(strokes, 2, 0, (ushort)'B', KeyEventUnicode);
            AssertKey(strokes, 3, VkReturn, 0, 0);
            AssertKey(strokes, 4, 0, (ushort)'C', KeyEventUnicode);
            AssertKey(strokes, 5, VkReturn, 0, 0);
            AssertKey(strokes, 6, 0, (ushort)'D', KeyEventUnicode);
            AssertKey(strokes, 7, VkReturn, 0, 0);
            AssertKey(strokes, 8, 0, (ushort)'E', KeyEventUnicode);

            string supplementaryCharacter = new string(new char[] { (char)0xD83D, (char)0xDE00 });
            List<Stroke> unicodeStrokes = BuildStrokes("A" + supplementaryCharacter + "Z");
            Assert(unicodeStrokes.Count == 8, "UTF-16 surrogate pairs must be preserved.");
            AssertKey(unicodeStrokes, 1, 0, 0xD83D, KeyEventUnicode);
            AssertKey(unicodeStrokes, 2, 0, 0xDE00, KeyEventUnicode);
            Assert(CountLogicalCharacters("A\tB\r\nC\nD\rE") == 9,
                "Tabs and line endings must each count as one delayed character.");
            Assert(CountLogicalCharacters("A" + supplementaryCharacter + "Z") == 3,
                "A surrogate pair must count as one delayed character.");
            int emittedCharacters = 0;
            List<int> requestedIntervals = new List<int>();
            bool intervalSendCompleted = ForEachCharacterWithInterval("A" + supplementaryCharacter + "B", 25,
                delegate { return false; },
                delegate(char first, char second, int codeUnitCount) { emittedCharacters++; },
                delegate(int milliseconds) { requestedIntervals.Add(milliseconds); });
            Assert(intervalSendCompleted && emittedCharacters == 3 && requestedIntervals.Count == 2 &&
                requestedIntervals[0] == 25 && requestedIntervals[1] == 25,
                "The configured delay must run exactly once between logical characters, not after the final character.");
            Assert(!SendTextWithInterval("A", 1, delegate { return true; }),
                "A cancellation request must stop before sending the first character.");
            bool invalidIntervalRejected = false;
            try
            {
                SendTextWithInterval("", 0, null);
            }
            catch (ArgumentOutOfRangeException)
            {
                invalidIntervalRejected = true;
            }
            Assert(invalidIntervalRejected, "Character intervals outside 1-1000 ms must be rejected.");

            string sample = "\u6587\u672c\t\u503c\r\n";
            Assert(DecodeBytes(Encoding.UTF8.GetBytes(sample)) == sample, "BOM-less UTF-8 decoding failed.");
            Assert(DecodeBytes(WithBom(Encoding.UTF8, sample)) == sample, "UTF-8 BOM decoding failed.");
            Assert(DecodeBytes(WithBom(Encoding.Unicode, sample)) == sample, "UTF-16 BOM decoding failed.");

            ShortcutConfiguration savedShortcut = ShortcutConfiguration.Parse("3|73");
            Assert(savedShortcut != null && savedShortcut.DisplayText() == "Ctrl+Alt+I",
                "Saved shortcut settings did not round-trip.");
            Assert(ShortcutConfiguration.Parse("0|73") == null,
                "A shortcut without a modifier must be rejected.");

            string temporarySettings = Path.Combine(Path.GetTempPath(),
                "SimulateKeyboardInput-selftest-" + Guid.NewGuid().ToString("N") + ".conf");
            try
            {
                savedShortcut.SaveTo(temporarySettings);
                ShortcutConfiguration updatedShortcut = new ShortcutConfiguration(
                    ShortcutConfiguration.ModifierControl | ShortcutConfiguration.ModifierShift,
                    (uint)Keys.K);
                updatedShortcut.SaveTo(temporarySettings);
                ShortcutConfiguration loadedShortcut = ShortcutConfiguration.LoadFrom(temporarySettings);
                Assert(loadedShortcut != null && loadedShortcut.DisplayText() == "Ctrl+Shift+K",
                    "Persisted shortcut settings did not survive a save and reload.");
            }
            finally
            {
                if (File.Exists(temporarySettings))
                    File.Delete(temporarySettings);
            }

            return "Self-test passed: native INPUT size, text decoding, Unicode, tabs, line endings, shortcut persistence, and character interval handling.";
        }

        private static byte[] WithBom(Encoding encoding, string text)
        {
            byte[] prefix = encoding.GetPreamble();
            byte[] content = encoding.GetBytes(text);
            byte[] result = new byte[prefix.Length + content.Length];
            Buffer.BlockCopy(prefix, 0, result, 0, prefix.Length);
            Buffer.BlockCopy(content, 0, result, prefix.Length, content.Length);
            return result;
        }

        private static void AssertKey(List<Stroke> strokes, int keyIndex, ushort virtualKey, ushort scanCode, uint flags)
        {
            int index = keyIndex * 2;
            Assert(strokes[index].VirtualKey == virtualKey, "Unexpected virtual key at index " + keyIndex + ".");
            Assert(strokes[index].ScanCode == scanCode, "Unexpected scan code at index " + keyIndex + ".");
            Assert(strokes[index].Flags == flags, "Unexpected key-down flags at index " + keyIndex + ".");
            Assert(strokes[index + 1].VirtualKey == virtualKey, "Unexpected key-up virtual key at index " + keyIndex + ".");
            Assert(strokes[index + 1].ScanCode == scanCode, "Unexpected key-up scan code at index " + keyIndex + ".");
            Assert(strokes[index + 1].Flags == (flags | KeyEventKeyUp), "Unexpected key-up flags at index " + keyIndex + ".");
        }

        private static void Assert(bool condition, string message)
        {
            if (!condition)
                throw new InvalidOperationException(message);
        }
    }

    [DataContract]
    public sealed class ManualProgram
    {
        [DataMember(Order = 1)]
        public int Version { get; set; }

        [DataMember(Order = 2)]
        public List<ManualBlock> Blocks { get; set; }

        public ManualProgram()
        {
            Version = 1;
            Blocks = new List<ManualBlock>();
        }
    }

    [DataContract]
    public sealed class ManualBlock
    {
        public const string Text = "text";
        public const string Key = "key";
        public const string Wait = "wait";
        public const string Loop = "loop";

        [DataMember(Order = 1)]
        public string Type { get; set; }

        [DataMember(Order = 2, EmitDefaultValue = false)]
        public string Value { get; set; }

        [DataMember(Order = 3, EmitDefaultValue = false)]
        public double Seconds { get; set; }

        [DataMember(Order = 4, EmitDefaultValue = false)]
        public int MaxIterations { get; set; }

        [DataMember(Order = 5, EmitDefaultValue = false)]
        public double MaxDurationSeconds { get; set; }

        [DataMember(Order = 6, EmitDefaultValue = false)]
        public List<ManualBlock> Children { get; set; }

        public ManualBlock()
        {
            Children = new List<ManualBlock>();
        }
    }

    public static class ManualProgramValidator
    {
        private const int MaximumBlocks = 1000;
        private const int MaximumDepth = 16;

        public static void Validate(ManualProgram program, bool forExecution)
        {
            if (program == null)
                throw new InvalidDataException("\u64cd\u4f5c\u6d41\u7a0b\u4e3a\u7a7a\u3002");
            if (program.Version != 1)
                throw new InvalidDataException("\u4e0d\u652f\u6301\u7684 JSON \u6d41\u7a0b\u7248\u672c\uff1a" + program.Version + "\u3002");
            if (program.Blocks == null)
                throw new InvalidDataException("JSON \u6d41\u7a0b\u7f3a\u5c11\u79ef\u6728\u5217\u8868\u3002");
            if (forExecution && program.Blocks.Count == 0)
                throw new InvalidDataException("\u8bf7\u5148\u6dfb\u52a0\u81f3\u5c11\u4e00\u4e2a\u64cd\u4f5c\u79ef\u6728\u3002");

            int blockCount = 0;
            ValidateBlocks(program.Blocks, 0, forExecution, ref blockCount);
        }

        private static void ValidateBlocks(List<ManualBlock> blocks, int depth, bool forExecution, ref int blockCount)
        {
            if (depth > MaximumDepth)
                throw new InvalidDataException("\u5faa\u73af\u5d4c\u5957\u4e0d\u80fd\u8d85\u8fc7 " + MaximumDepth + " \u5c42\u3002");

            for (int i = 0; i < blocks.Count; i++)
            {
                ManualBlock block = blocks[i];
                blockCount++;
                if (blockCount > MaximumBlocks)
                    throw new InvalidDataException("\u4e00\u4e2a\u6d41\u7a0b\u6700\u591a\u5305\u542b " + MaximumBlocks + " \u4e2a\u79ef\u6728\u3002");
                if (block == null)
                    throw new InvalidDataException("\u6d41\u7a0b\u4e2d\u5305\u542b\u7a7a\u79ef\u6728\u3002");

                if (block.Type == ManualBlock.Text)
                {
                    if (block.Value == null)
                        block.Value = String.Empty;
                    if (block.Value.Length > 100000)
                        throw new InvalidDataException("\u5355\u4e2a\u8f93\u5165\u5185\u5bb9\u4e0d\u80fd\u8d85\u8fc7 100000 \u4e2a\u5b57\u7b26\u3002");
                    if (forExecution && block.Value.Length == 0)
                        throw new InvalidDataException("\u8f93\u5165\u5185\u5bb9\u79ef\u6728\u4e0d\u80fd\u4e3a\u7a7a\u3002");
                    if (block.Children != null && block.Children.Count != 0)
                        throw new InvalidDataException("\u8f93\u5165\u5185\u5bb9\u79ef\u6728\u4e0d\u80fd\u5305\u542b\u5176\u4ed6\u79ef\u6728\u3002");
                }
                else if (block.Type == ManualBlock.Key)
                {
                    if (block.Value == null)
                        block.Value = String.Empty;
                    if (block.Value.Length > 100)
                        throw new InvalidDataException("\u6309\u952e\u7ec4\u5408\u5185\u5bb9\u8fc7\u957f\u3002");
                    if (forExecution || block.Value.Length > 0)
                    {
                        ParseKeyChord(block.Value);
                    }
                    if (block.Children != null && block.Children.Count != 0)
                        throw new InvalidDataException("\u6309\u952e\u79ef\u6728\u4e0d\u80fd\u5305\u542b\u5176\u4ed6\u79ef\u6728\u3002");
                }
                else if (block.Type == ManualBlock.Wait)
                {
                    if (Double.IsNaN(block.Seconds) || Double.IsInfinity(block.Seconds) ||
                        block.Seconds < 0.01 || block.Seconds > 3600)
                        throw new InvalidDataException("\u7b49\u5f85\u65f6\u95f4\u5fc5\u987b\u5728 0.01 \u5230 3600 \u79d2\u4e4b\u95f4\u3002");
                    if (block.Children != null && block.Children.Count != 0)
                        throw new InvalidDataException("\u7b49\u5f85\u79ef\u6728\u4e0d\u80fd\u5305\u542b\u5176\u4ed6\u79ef\u6728\u3002");
                }
                else if (block.Type == ManualBlock.Loop)
                {
                    if (block.MaxIterations < 0 || block.MaxIterations > 1000000)
                        throw new InvalidDataException("\u5faa\u73af\u6b21\u6570\u5fc5\u987b\u5728 0 \u5230 1000000 \u4e4b\u95f4\u3002");
                    if (Double.IsNaN(block.MaxDurationSeconds) || Double.IsInfinity(block.MaxDurationSeconds) ||
                        block.MaxDurationSeconds < 0 || block.MaxDurationSeconds > 86400)
                        throw new InvalidDataException("\u5faa\u73af\u8fd0\u884c\u65f6\u95f4\u5fc5\u987b\u5728 0 \u5230 86400 \u79d2\u4e4b\u95f4\u3002");
                    if (forExecution && block.MaxIterations == 0 && block.MaxDurationSeconds == 0)
                        throw new InvalidDataException("\u6bcf\u4e2a\u5faa\u73af\u81f3\u5c11\u8981\u8bbe\u7f6e\u5faa\u73af\u6b21\u6570\u6216\u6700\u957f\u8fd0\u884c\u65f6\u95f4\u3002");
                    if (forExecution && (block.Children == null || block.Children.Count == 0))
                        throw new InvalidDataException("\u5faa\u73af\u4f53\u4e0d\u80fd\u4e3a\u7a7a\uff0c\u8bf7\u5148\u628a\u79ef\u6728\u653e\u5165\u5faa\u73af\u4f53\u3002");
                    if (block.Children == null)
                        block.Children = new List<ManualBlock>();
                    ValidateBlocks(block.Children, depth + 1, forExecution, ref blockCount);
                }
                else
                    throw new InvalidDataException("\u9047\u5230\u4e0d\u652f\u6301\u7684\u79ef\u6728\u7c7b\u578b\u3002");
            }
        }

        public static List<Keys> ParseKeyChord(string value)
        {
            if (String.IsNullOrWhiteSpace(value))
                throw new InvalidDataException("\u8bf7\u586b\u5199\u6709\u6548\u7684\u6309\u952e\u6216\u7ec4\u5408\u952e\uff0c\u4f8b\u5982 Ctrl+C\u3002");

            string[] parts = value.Split('+');
            bool control = false;
            bool alt = false;
            bool shift = false;
            Keys mainKey = Keys.None;
            for (int i = 0; i < parts.Length; i++)
            {
                string part = parts[i].Trim();
                if (part.Length == 0)
                    throw new InvalidDataException("\u6309\u952e\u7ec4\u5408\u683c\u5f0f\u65e0\u6548\uff0c\u8bf7\u4f7f\u7528\u4f8b\u5982 Ctrl+Shift+A \u7684\u683c\u5f0f\u3002");
                if (String.Equals(part, "Ctrl", StringComparison.OrdinalIgnoreCase) ||
                    String.Equals(part, "Control", StringComparison.OrdinalIgnoreCase))
                {
                    if (control)
                        throw new InvalidDataException("\u6309\u952e\u7ec4\u5408\u4e2d\u4e0d\u80fd\u91cd\u590d Ctrl\u3002");
                    control = true;
                    continue;
                }
                if (String.Equals(part, "Alt", StringComparison.OrdinalIgnoreCase))
                {
                    if (alt)
                        throw new InvalidDataException("\u6309\u952e\u7ec4\u5408\u4e2d\u4e0d\u80fd\u91cd\u590d Alt\u3002");
                    alt = true;
                    continue;
                }
                if (String.Equals(part, "Shift", StringComparison.OrdinalIgnoreCase))
                {
                    if (shift)
                        throw new InvalidDataException("\u6309\u952e\u7ec4\u5408\u4e2d\u4e0d\u80fd\u91cd\u590d Shift\u3002");
                    shift = true;
                    continue;
                }

                Keys parsed;
                if (part.IndexOf(',') >= 0 || part.IndexOf('|') >= 0 ||
                    !Enum.TryParse<Keys>(part, true, out parsed) || parsed == Keys.None ||
                    !Enum.IsDefined(typeof(Keys), parsed) || (int)parsed < 1 || (int)parsed > 255 ||
                    (((int)parsed & (int)Keys.Modifiers) != 0) ||
                    parsed == Keys.ControlKey || parsed == Keys.ShiftKey || parsed == Keys.Menu ||
                    parsed == Keys.LControlKey || parsed == Keys.RControlKey ||
                    parsed == Keys.LShiftKey || parsed == Keys.RShiftKey ||
                    parsed == Keys.LMenu || parsed == Keys.RMenu || mainKey != Keys.None)
                    throw new InvalidDataException("\u65e0\u6cd5\u8bc6\u522b\u6309\u952e\u201c" + part + "\u201d\uff1b\u8bf7\u4f7f\u7528 A\u3001F1\u3001Enter\u3001Space \u7b49\u6309\u952e\u540d\u79f0\u3002");
                mainKey = parsed;
            }

            if (mainKey == Keys.None)
                throw new InvalidDataException("\u7ec4\u5408\u952e\u5fc5\u987b\u5305\u542b\u4e00\u4e2a\u975e\u4fee\u9970\u952e\u3002");

            List<Keys> result = new List<Keys>(4);
            if (control)
                result.Add(Keys.ControlKey);
            if (alt)
                result.Add(Keys.Menu);
            if (shift)
                result.Add(Keys.ShiftKey);
            result.Add(mainKey);
            return result;
        }
    }

    public static class ManualProgramStore
    {
        private const int MaximumJsonBytes = 1024 * 1024;

        private static DataContractJsonSerializer CreateSerializer()
        {
            return new DataContractJsonSerializer(typeof(ManualProgram),
                new DataContractJsonSerializerSettings { MaxItemsInObjectGraph = 10000 });
        }

        public static ManualProgram Load(string path)
        {
            if (String.IsNullOrWhiteSpace(path))
                throw new ArgumentException("JSON \u6587\u4ef6\u8def\u5f84\u4e0d\u80fd\u4e3a\u7a7a\u3002", "path");
            FileInfo info = new FileInfo(path);
            if (!info.Exists)
                throw new FileNotFoundException("\u627e\u4e0d\u5230 JSON \u6d41\u7a0b\u6587\u4ef6\u3002", path);
            if (info.Length > MaximumJsonBytes)
                throw new InvalidDataException("JSON \u6d41\u7a0b\u6587\u4ef6\u4e0d\u80fd\u8d85\u8fc7 1 MB\u3002");

            ManualProgram program;
            using (FileStream stream = File.OpenRead(path))
                program = CreateSerializer().ReadObject(stream) as ManualProgram;
            ManualProgramValidator.Validate(program, false);
            return program;
        }

        public static void Save(string path, ManualProgram program)
        {
            if (String.IsNullOrWhiteSpace(path))
                throw new ArgumentException("JSON \u6587\u4ef6\u8def\u5f84\u4e0d\u80fd\u4e3a\u7a7a\u3002", "path");
            ManualProgramValidator.Validate(program, false);
            byte[] bytes;
            using (MemoryStream stream = new MemoryStream())
            {
                CreateSerializer().WriteObject(stream, program);
                bytes = stream.ToArray();
            }
            if (bytes.Length > MaximumJsonBytes)
                throw new InvalidDataException("JSON \u6d41\u7a0b\u6587\u4ef6\u4e0d\u80fd\u8d85\u8fc7 1 MB\u3002");

            path = Path.GetFullPath(path);
            string directory = Path.GetDirectoryName(path);
            Directory.CreateDirectory(directory);
            string temporaryPath = null;
            try
            {
                for (int attempt = 0; attempt < 10 && temporaryPath == null; attempt++)
                {
                    string candidate = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                    FileStream temporaryStream;
                    try
                    {
                        temporaryStream = new FileStream(candidate, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                    }
                    catch (IOException)
                    {
                        if (File.Exists(candidate))
                            continue;
                        throw;
                    }

                    temporaryPath = candidate;
                    using (temporaryStream)
                        temporaryStream.Write(bytes, 0, bytes.Length);
                }
                if (temporaryPath == null)
                    throw new IOException("Could not create a unique temporary file for the JSON flow.");
                if (File.Exists(path))
                    File.Replace(temporaryPath, path, null);
                else
                    File.Move(temporaryPath, path);
                temporaryPath = null;
            }
            finally
            {
                if (temporaryPath != null && File.Exists(temporaryPath))
                    File.Delete(temporaryPath);
            }
        }
    }

    public static class ManualProgramRunner
    {
        private enum SignalKind { Completed, Cancelled, LoopTimeLimit }

        private sealed class LoopContext
        {
            public ManualBlock Block;
            public double StartedAt;
        }

        private sealed class RunSignal
        {
            public SignalKind Kind;
            public LoopContext Context;
        }

        private static readonly RunSignal Completed = new RunSignal { Kind = SignalKind.Completed };
        private static readonly RunSignal Cancelled = new RunSignal { Kind = SignalKind.Cancelled };

        public static bool Run(ManualProgram program, Func<string, Func<bool>, bool> sendText,
            Action<string> sendKey, Func<bool> cancellationRequested, Action<int> wait)
        {
            return Run(program, sendText, sendKey, cancellationRequested, wait,
                delegate { return (double)Stopwatch.GetTimestamp() / Stopwatch.Frequency; });
        }

        public static bool Run(ManualProgram program, Func<string, Func<bool>, bool> sendText,
            Action<string> sendKey, Func<bool> cancellationRequested, Action<int> wait, Func<double> clock)
        {
            ManualProgramValidator.Validate(program, true);
            if (sendText == null || sendKey == null || cancellationRequested == null || wait == null || clock == null)
                throw new ArgumentNullException("Runner callbacks cannot be null.");

            List<LoopContext> loops = new List<LoopContext>();
            RunSignal signal = ExecuteBlocks(program.Blocks, loops, sendText, sendKey,
                cancellationRequested, wait, clock);
            return signal.Kind == SignalKind.Completed;
        }

        private static RunSignal ExecuteBlocks(List<ManualBlock> blocks, List<LoopContext> loops,
            Func<string, Func<bool>, bool> sendText, Action<string> sendKey,
            Func<bool> cancellationRequested, Action<int> wait, Func<double> clock)
        {
            for (int i = 0; i < blocks.Count; i++)
            {
                RunSignal signal = GetInterruption(loops, cancellationRequested, clock);
                if (signal.Kind != SignalKind.Completed)
                    return signal;

                ManualBlock block = blocks[i];
                if (block.Type == ManualBlock.Text)
                {
                    bool sent = sendText(block.Value, delegate
                    {
                        return GetInterruption(loops, cancellationRequested, clock).Kind != SignalKind.Completed;
                    });
                    if (!sent)
                        return GetInterruption(loops, cancellationRequested, clock).Kind == SignalKind.Completed ? Cancelled :
                            GetInterruption(loops, cancellationRequested, clock);
                }
                else if (block.Type == ManualBlock.Key)
                {
                    sendKey(block.Value);
                }
                else if (block.Type == ManualBlock.Wait)
                {
                    signal = WaitFor(block.Seconds, loops, cancellationRequested, wait, clock);
                    if (signal.Kind != SignalKind.Completed)
                        return signal;
                }
                else if (block.Type == ManualBlock.Loop)
                {
                    signal = ExecuteLoop(block, loops, sendText, sendKey, cancellationRequested, wait, clock);
                    if (signal.Kind != SignalKind.Completed)
                        return signal;
                }
            }
            return GetInterruption(loops, cancellationRequested, clock);
        }

        private static RunSignal ExecuteLoop(ManualBlock block, List<LoopContext> loops,
            Func<string, Func<bool>, bool> sendText, Action<string> sendKey,
            Func<bool> cancellationRequested, Action<int> wait, Func<double> clock)
        {
            LoopContext context = new LoopContext { Block = block, StartedAt = clock() };
            loops.Add(context);
            int iterations = 0;
            try
            {
                while (true)
                {
                    if (block.MaxIterations > 0 && iterations >= block.MaxIterations)
                        return Completed;

                    RunSignal signal = GetInterruption(loops, cancellationRequested, clock);
                    if (signal.Kind == SignalKind.Cancelled)
                        return signal;
                    if (signal.Kind == SignalKind.LoopTimeLimit)
                    {
                        if (signal.Context == context)
                            return Completed;
                        return signal;
                    }

                    iterations++;
                    signal = ExecuteBlocks(block.Children, loops, sendText, sendKey,
                        cancellationRequested, wait, clock);
                    if (signal.Kind == SignalKind.Cancelled)
                        return signal;
                    if (signal.Kind == SignalKind.LoopTimeLimit)
                    {
                        if (signal.Context == context)
                            return Completed;
                        return signal;
                    }
                }
            }
            finally
            {
                loops.RemoveAt(loops.Count - 1);
            }
        }

        private static RunSignal WaitFor(double seconds, List<LoopContext> loops,
            Func<bool> cancellationRequested, Action<int> wait, Func<double> clock)
        {
            double deadline = clock() + seconds;
            while (clock() < deadline)
            {
                RunSignal signal = GetInterruption(loops, cancellationRequested, clock);
                if (signal.Kind != SignalKind.Completed)
                    return signal;
                int milliseconds = (int)Math.Ceiling(Math.Min(25.0, (deadline - clock()) * 1000.0));
                wait(Math.Max(1, milliseconds));
            }
            return GetInterruption(loops, cancellationRequested, clock);
        }

        private static RunSignal GetInterruption(List<LoopContext> loops,
            Func<bool> cancellationRequested, Func<double> clock)
        {
            if (cancellationRequested())
                return Cancelled;
            double now = clock();
            for (int i = 0; i < loops.Count; i++)
            {
                LoopContext context = loops[i];
                double limit = context.Block.MaxDurationSeconds;
                if (limit > 0 && now - context.StartedAt >= limit)
                    return new RunSignal { Kind = SignalKind.LoopTimeLimit, Context = context };
            }
            return Completed;
        }
    }

    public static class ManualProgramTests
    {
        public static string RunSelfTests()
        {
            List<Keys> chord = ManualProgramValidator.ParseKeyChord("Ctrl+Shift+A");
            Assert(chord.Count == 3 && chord[0] == Keys.ControlKey && chord[1] == Keys.ShiftKey && chord[2] == Keys.A,
                "Key-chord parsing did not preserve modifier order.");
            Assert(ManualProgramValidator.ParseKeyChord("Enter")[0] == Keys.Enter,
                "The Enter key name was not recognized.");
            Assert(ManualProgramValidator.ParseKeyChord("Prior")[0] == Keys.PageUp &&
                ManualProgramValidator.ParseKeyChord("Next")[0] == Keys.PageDown,
                "The PageUp/PageDown aliases were not recognized.");
            string[] extendedKeyNames = new string[]
            {
                "PageUp", "PageDown", "Home", "End", "Insert", "Delete", "Left", "Right", "Up", "Down",
                "Snapshot", "PrintScreen", "LWin", "RWin", "Apps", "Divide", "NumLock"
            };
            for (int i = 0; i < extendedKeyNames.Length; i++)
            {
                List<Stroke> keyStrokes = KeyboardInput.BuildKeyChordStrokes(extendedKeyNames[i]);
                Assert(keyStrokes.Count == 2 && keyStrokes[0].VirtualKey == 0 &&
                    keyStrokes[0].ScanCode != 0 &&
                    (keyStrokes[0].Flags & KeyboardInput.KeyEventScanCode) != 0 &&
                    (keyStrokes[0].Flags & KeyboardInput.KeyEventExtended) != 0 &&
                    keyStrokes[1].VirtualKey == 0 && keyStrokes[1].ScanCode == keyStrokes[0].ScanCode &&
                    (keyStrokes[1].Flags & (KeyboardInput.KeyEventScanCode | KeyboardInput.KeyEventExtended | KeyboardInput.KeyEventKeyUp)) ==
                        (KeyboardInput.KeyEventScanCode | KeyboardInput.KeyEventExtended | KeyboardInput.KeyEventKeyUp),
                    "Scan-code extended-key events were not created for " + extendedKeyNames[i] +
                    " (vk=" + keyStrokes[0].VirtualKey + ", scan=" + keyStrokes[0].ScanCode +
                    ", flags=" + keyStrokes[0].Flags + ").");
            }
            List<Stroke> letterKey = KeyboardInput.BuildKeyChordStrokes("A");
            Assert(letterKey.Count == 2 && letterKey[0].VirtualKey == (ushort)Keys.A && letterKey[0].ScanCode == 0 &&
                letterKey[0].Flags == 0 && letterKey[1].VirtualKey == (ushort)Keys.A &&
                letterKey[1].Flags == KeyboardInput.KeyEventKeyUp,
                "A regular key no longer preserves its virtual-key down/up pair.");
            List<Stroke> combinedPageUp = KeyboardInput.BuildKeyChordStrokes("Ctrl+PageUp");
            Assert(combinedPageUp.Count == 4 && combinedPageUp[0].VirtualKey == (ushort)Keys.ControlKey &&
                combinedPageUp[0].Flags == 0 && combinedPageUp[1].VirtualKey == 0 &&
                combinedPageUp[1].ScanCode == 0x49 &&
                (combinedPageUp[1].Flags & (KeyboardInput.KeyEventScanCode | KeyboardInput.KeyEventExtended)) ==
                    (KeyboardInput.KeyEventScanCode | KeyboardInput.KeyEventExtended) &&
                (combinedPageUp[2].Flags & (KeyboardInput.KeyEventScanCode | KeyboardInput.KeyEventExtended | KeyboardInput.KeyEventKeyUp)) ==
                    (KeyboardInput.KeyEventScanCode | KeyboardInput.KeyEventExtended | KeyboardInput.KeyEventKeyUp) &&
                combinedPageUp[3].VirtualKey == (ushort)Keys.ControlKey &&
                combinedPageUp[3].Flags == KeyboardInput.KeyEventKeyUp,
                "Ctrl+PageUp did not produce the expected extended scan-code sequence.");
            bool invalidChordRejected = false;
            try
            {
                ManualProgramValidator.ParseKeyChord("Ctrl+");
            }
            catch (InvalidDataException)
            {
                invalidChordRejected = true;
            }
            Assert(invalidChordRejected, "Malformed key chords must be rejected.");

            ManualProgram original = new ManualProgram();
            ManualBlock loop = new ManualBlock
            {
                    Type = ManualBlock.Loop,
                    MaxIterations = 3,
                    Children = new List<ManualBlock>
                    {
                    new ManualBlock { Type = ManualBlock.Text, Value = "\u4f60\u597d\ud83d\ude00" },
                    new ManualBlock { Type = ManualBlock.Wait, Seconds = 0.25 }
                }
            };
            original.Blocks.Add(loop);
            string path = Path.Combine(Path.GetTempPath(), "SimulateKeyboardInput-flow-" + Guid.NewGuid().ToString("N") + ".json");
            try
            {
                File.WriteAllText(path + ".tmp", "keep-existing-temporary-file");
                ManualProgramStore.Save(path, original);
                Assert(File.ReadAllText(path + ".tmp") == "keep-existing-temporary-file",
                    "Saving a flow changed an unrelated file using the old fixed temporary path.");
                ManualProgram loaded = ManualProgramStore.Load(path);
                Assert(loaded.Version == 1 && loaded.Blocks.Count == 1 && loaded.Blocks[0].Children.Count == 2 &&
                    loaded.Blocks[0].Children[0].Value == "\u4f60\u597d\ud83d\ude00" && loaded.Blocks[0].MaxIterations == 3,
                    "Manual program JSON did not round-trip its nested blocks.");
                original.Blocks[0].Children[0].Value = "updated";
                ManualProgramStore.Save(path, original);
                Assert(ManualProgramStore.Load(path).Blocks[0].Children[0].Value == "updated",
                    "Saving again did not replace the selected JSON file.");
                Assert(File.ReadAllText(path + ".tmp") == "keep-existing-temporary-file",
                    "Saving again changed an unrelated temporary-path file.");
            }
            finally
            {
                if (File.Exists(path))
                    File.Delete(path);
                if (File.Exists(path + ".tmp"))
                    File.Delete(path + ".tmp");
            }

            ManualProgram counted = new ManualProgram();
            counted.Blocks.Add(new ManualBlock
            {
                Type = ManualBlock.Loop,
                MaxIterations = 3,
                Children = new List<ManualBlock> { new ManualBlock { Type = ManualBlock.Text, Value = "x" } }
            });
            int sentCount = 0;
            double fakeTime = 0;
            bool completed = ManualProgramRunner.Run(counted,
                delegate(string text, Func<bool> cancel) { sentCount++; return !cancel(); },
                delegate { }, delegate { return false; }, delegate(int milliseconds) { fakeTime += milliseconds / 1000.0; },
                delegate { return fakeTime; });
            Assert(completed && sentCount == 3, "A count-limited loop did not run exactly the configured number of times.");

            ManualProgram timed = new ManualProgram();
            timed.Blocks.Add(new ManualBlock
            {
                Type = ManualBlock.Loop,
                MaxDurationSeconds = 0.05,
                Children = new List<ManualBlock> { new ManualBlock { Type = ManualBlock.Wait, Seconds = 1 } }
            });
            fakeTime = 0;
            completed = ManualProgramRunner.Run(timed,
                delegate(string text, Func<bool> cancel) { return true; }, delegate { }, delegate { return false; },
                delegate(int milliseconds) { fakeTime += milliseconds / 1000.0; }, delegate { return fakeTime; });
            Assert(completed && fakeTime >= 0.05 && fakeTime < 0.1,
                "A time-limited loop did not interrupt its wait at the configured limit.");

            ManualProgram nested = new ManualProgram();
            nested.Blocks.Add(new ManualBlock
            {
                Type = ManualBlock.Loop,
                MaxIterations = 2,
                Children = new List<ManualBlock>
                {
                    new ManualBlock
                    {
                        Type = ManualBlock.Loop,
                        MaxDurationSeconds = 0.05,
                        Children = new List<ManualBlock> { new ManualBlock { Type = ManualBlock.Wait, Seconds = 1 } }
                    },
                    new ManualBlock { Type = ManualBlock.Text, Value = "outer" }
                }
            });
            fakeTime = 0;
            sentCount = 0;
            completed = ManualProgramRunner.Run(nested,
                delegate(string text, Func<bool> cancel) { sentCount++; return !cancel(); }, delegate { },
                delegate { return false; }, delegate(int milliseconds) { fakeTime += milliseconds / 1000.0; },
                delegate { return fakeTime; });
            Assert(completed && sentCount == 2,
                "An inner loop time limit did not return control to the enclosing loop.");

            ManualProgram outerTimed = new ManualProgram();
            outerTimed.Blocks.Add(new ManualBlock
            {
                Type = ManualBlock.Loop,
                MaxDurationSeconds = 0.05,
                Children = new List<ManualBlock>
                {
                    new ManualBlock
                    {
                        Type = ManualBlock.Loop,
                        MaxIterations = 10,
                        Children = new List<ManualBlock>
                        {
                            new ManualBlock { Type = ManualBlock.Wait, Seconds = 1 },
                            new ManualBlock { Type = ManualBlock.Text, Value = "inner" }
                        }
                    },
                    new ManualBlock { Type = ManualBlock.Text, Value = "outer" }
                }
            });
            outerTimed.Blocks.Add(new ManualBlock { Type = ManualBlock.Text, Value = "after" });
            fakeTime = 0;
            List<string> output = new List<string>();
            completed = ManualProgramRunner.Run(outerTimed,
                delegate(string text, Func<bool> cancel) { output.Add(text); return !cancel(); }, delegate { },
                delegate { return false; }, delegate(int milliseconds) { fakeTime += milliseconds / 1000.0; },
                delegate { return fakeTime; });
            Assert(completed && output.Count == 1 && output[0] == "after",
                "An outer loop time limit did not interrupt a nested loop and continue after it.");

            ManualProgram cancelledProgram = new ManualProgram();
            cancelledProgram.Blocks.Add(new ManualBlock { Type = ManualBlock.Text, Value = "first" });
            cancelledProgram.Blocks.Add(new ManualBlock { Type = ManualBlock.Text, Value = "second" });
            sentCount = 0;
            completed = ManualProgramRunner.Run(cancelledProgram,
                delegate(string text, Func<bool> cancel) { sentCount++; return true; }, delegate { },
                delegate { return sentCount > 0; }, delegate(int milliseconds) { }, delegate { return 0; });
            Assert(!completed && sentCount == 1, "A cancellation request did not stop later blocks.");

            ManualProgramValidator.Validate(timed, true);
            return "Self-test passed: nested JSON persistence, key-chord parsing, loop limits, and cancellation.";
        }

        private static void Assert(bool condition, string message)
        {
            if (!condition)
                throw new InvalidOperationException(message);
        }
    }
}

namespace SimulateKeyboardInput.Ui
{
    using System;
    using System.Collections.Generic;
    using System.Globalization;
    using System.IO;
    using System.Runtime.InteropServices;
    using System.Text;
    using System.Threading;
    using System.Windows;
    using System.Windows.Controls;
    using System.Windows.Controls.Primitives;
    using System.Windows.Input;
    using System.Windows.Interop;
    using System.Windows.Markup;
    using System.Windows.Media;
    using System.Windows.Shapes;
    using System.Windows.Shell;
    using Microsoft.Win32;
    using WinFormsKeys = System.Windows.Forms.Keys;

    public static class ThemeManager
    {
        public static bool IsDark { get; private set; }

        private static string ThemeSettingsPath
        {
            get
            {
                return System.IO.Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                    "SimulateKeyboardInput",
                    "theme.conf");
            }
        }

        static ThemeManager()
        {
            IsDark = false;
        }

        public static void SetTheme(bool dark)
        {
            IsDark = dark;
        }

        public static bool LoadTheme()
        {
            return LoadThemeFrom(ThemeSettingsPath);
        }

        public static bool LoadThemeFrom(string path)
        {
            try
            {
                if (File.Exists(path))
                {
                    string value = File.ReadAllText(path).Trim();
                    bool dark = String.Equals(value, "dark", StringComparison.OrdinalIgnoreCase);
                    IsDark = dark;
                    return dark;
                }
            }
            catch
            {
                // Fall back to light theme if the preference file is missing or unreadable.
            }
            IsDark = false;
            return false;
        }

        public static void SaveTheme(bool dark)
        {
            SaveThemeTo(ThemeSettingsPath, dark);
        }

        public static void SaveThemeTo(string path, bool dark)
        {
            if (String.IsNullOrWhiteSpace(path))
                throw new ArgumentException("A theme settings path is required.", "path");
            path = System.IO.Path.GetFullPath(path);
            string directory = System.IO.Path.GetDirectoryName(path);
            Directory.CreateDirectory(directory);
            string temporaryPath = path + ".tmp";
            try
            {
                File.WriteAllText(temporaryPath, dark ? "dark" : "light", new UTF8Encoding(false));
                if (File.Exists(path))
                    File.Replace(temporaryPath, path, null);
                else
                    File.Move(temporaryPath, path);
            }
            finally
            {
                if (File.Exists(temporaryPath))
                    File.Delete(temporaryPath);
            }
        }

        public static SolidColorBrush BrushFromHex(string hex)
        {
            Color color = (Color)ColorConverter.ConvertFromString(hex);
            SolidColorBrush brush = new SolidColorBrush(color);
            brush.Freeze();
            return brush;
        }

        public static ResourceDictionary CreateColorDictionary(bool dark)
        {
            ResourceDictionary d = new ResourceDictionary();
            if (!dark)
            {
                d["BgCanvas"] = BrushFromHex("#F4F6F9");
                d["BgSurface"] = BrushFromHex("#FFFFFF");
                d["BgSurfaceAlt"] = BrushFromHex("#EEF1F6");
                d["BgHover"] = BrushFromHex("#E4E9F2");
                d["BgPressed"] = BrushFromHex("#D9E0EC");
                d["BgEditor"] = BrushFromHex("#FFFFFF");
                d["BgKeycap"] = BrushFromHex("#F8FAFC");
                d["BgKeycapBorder"] = BrushFromHex("#CBD5E1");
                d["BorderSubtle"] = BrushFromHex("#E2E7F0");
                d["BorderStrong"] = BrushFromHex("#CBD5E1");
                d["TextPrimary"] = BrushFromHex("#0F172A");
                d["TextSecondary"] = BrushFromHex("#475569");
                d["TextMuted"] = BrushFromHex("#94A3B8");
                d["AccentBrush"] = BrushFromHex("#2563EB");
                d["AccentHoverBrush"] = BrushFromHex("#1D4ED8");
                d["AccentSoftBrush"] = BrushFromHex("#EFF6FF");
                d["AccentSoftBorderBrush"] = BrushFromHex("#BFDBFE");
                d["AccentTextBrush"] = BrushFromHex("#1D4ED8");
                d["SuccessBrush"] = BrushFromHex("#059669");
                d["SuccessSoftBrush"] = BrushFromHex("#ECFDF5");
                d["DangerBrush"] = BrushFromHex("#DC2626");
                d["DangerHoverBrush"] = BrushFromHex("#B91C1C");
                d["DangerSoftBrush"] = BrushFromHex("#FEF2F2");
                d["WarningBrush"] = BrushFromHex("#D97706");
                d["WarningSoftBrush"] = BrushFromHex("#FFFBEB");
                d["OverlayBrush"] = BrushFromHex("#E6EFF6FF");
                d["ScrollThumbBrush"] = BrushFromHex("#CBD5E1");
                d["ScrollThumbHoverBrush"] = BrushFromHex("#94A3B8");

                d["BlockTextAccent"] = BrushFromHex("#059669");
                d["BlockTextSoft"] = BrushFromHex("#ECFDF5");
                d["BlockKeyAccent"] = BrushFromHex("#D97706");
                d["BlockKeySoft"] = BrushFromHex("#FFFBEB");
                d["BlockWaitAccent"] = BrushFromHex("#0284C7");
                d["BlockWaitSoft"] = BrushFromHex("#F0F9FF");
                d["BlockLoopAccent"] = BrushFromHex("#7C3AED");
                d["BlockLoopSoft"] = BrushFromHex("#F5F3FF");
            }
            else
            {
                d["BgCanvas"] = BrushFromHex("#0D1015");
                d["BgSurface"] = BrushFromHex("#151922");
                d["BgSurfaceAlt"] = BrushFromHex("#1D2330");
                d["BgHover"] = BrushFromHex("#262E3E");
                d["BgPressed"] = BrushFromHex("#303A4D");
                d["BgEditor"] = BrushFromHex("#12161E");
                d["BgKeycap"] = BrushFromHex("#1F2633");
                d["BgKeycapBorder"] = BrushFromHex("#364154");
                d["BorderSubtle"] = BrushFromHex("#232A38");
                d["BorderStrong"] = BrushFromHex("#333E52");
                d["TextPrimary"] = BrushFromHex("#F1F5F9");
                d["TextSecondary"] = BrushFromHex("#94A3B8");
                d["TextMuted"] = BrushFromHex("#64748B");
                d["AccentBrush"] = BrushFromHex("#3B82F6");
                d["AccentHoverBrush"] = BrushFromHex("#60A5FA");
                d["AccentSoftBrush"] = BrushFromHex("#16233E");
                d["AccentSoftBorderBrush"] = BrushFromHex("#1E3A8A");
                d["AccentTextBrush"] = BrushFromHex("#93C5FD");
                d["SuccessBrush"] = BrushFromHex("#34D399");
                d["SuccessSoftBrush"] = BrushFromHex("#0A2E24");
                d["DangerBrush"] = BrushFromHex("#F87171");
                d["DangerHoverBrush"] = BrushFromHex("#EF4444");
                d["DangerSoftBrush"] = BrushFromHex("#351418");
                d["WarningBrush"] = BrushFromHex("#FBBF24");
                d["WarningSoftBrush"] = BrushFromHex("#33240B");
                d["OverlayBrush"] = BrushFromHex("#E616233E");
                d["ScrollThumbBrush"] = BrushFromHex("#334155");
                d["ScrollThumbHoverBrush"] = BrushFromHex("#475569");

                d["BlockTextAccent"] = BrushFromHex("#34D399");
                d["BlockTextSoft"] = BrushFromHex("#0A2E24");
                d["BlockKeyAccent"] = BrushFromHex("#FBBF24");
                d["BlockKeySoft"] = BrushFromHex("#33240B");
                d["BlockWaitAccent"] = BrushFromHex("#38BDF8");
                d["BlockWaitSoft"] = BrushFromHex("#0B2A3E");
                d["BlockLoopAccent"] = BrushFromHex("#A78BFA");
                d["BlockLoopSoft"] = BrushFromHex("#231942");
            }
            return d;
        }

        public static ResourceDictionary CreateBaseStyles()
        {
            const string xaml = @"
<ResourceDictionary xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation""
                    xmlns:x=""http://schemas.microsoft.com/winfx/2006/xaml"">

    <Style x:Key=""PrimaryButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""{DynamicResource AccentBrush}""/>
        <Setter Property=""Foreground"" Value=""#FFFFFF""/>
        <Setter Property=""FontWeight"" Value=""SemiBold""/>
        <Setter Property=""FontSize"" Value=""12.5""/>
        <Setter Property=""Padding"" Value=""14,0""/>
        <Setter Property=""Height"" Value=""32""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""0""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}"" CornerRadius=""8"" Padding=""{TemplateBinding Padding}"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource AccentHoverBrush}""/>
                        </Trigger>
                        <Trigger Property=""IsPressed"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.88""/>
                        </Trigger>
                        <Trigger Property=""IsEnabled"" Value=""False"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.42""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""SecondaryButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""{DynamicResource BgSurface}""/>
        <Setter Property=""Foreground"" Value=""{DynamicResource TextPrimary}""/>
        <Setter Property=""BorderBrush"" Value=""{DynamicResource BorderSubtle}""/>
        <Setter Property=""BorderThickness"" Value=""1""/>
        <Setter Property=""FontWeight"" Value=""Medium""/>
        <Setter Property=""FontSize"" Value=""12""/>
        <Setter Property=""Padding"" Value=""12,0""/>
        <Setter Property=""Height"" Value=""30""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}""
                            BorderBrush=""{TemplateBinding BorderBrush}""
                            BorderThickness=""{TemplateBinding BorderThickness}""
                            CornerRadius=""7"" Padding=""{TemplateBinding Padding}"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource BgHover}""/>
                            <Setter TargetName=""bd"" Property=""BorderBrush"" Value=""{DynamicResource BorderStrong}""/>
                        </Trigger>
                        <Trigger Property=""IsPressed"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource BgPressed}""/>
                        </Trigger>
                        <Trigger Property=""IsEnabled"" Value=""False"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.42""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""GhostButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""Transparent""/>
        <Setter Property=""Foreground"" Value=""{DynamicResource TextSecondary}""/>
        <Setter Property=""FontWeight"" Value=""Medium""/>
        <Setter Property=""FontSize"" Value=""12""/>
        <Setter Property=""Padding"" Value=""10,0""/>
        <Setter Property=""Height"" Value=""30""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""0""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}"" CornerRadius=""7"" Padding=""{TemplateBinding Padding}"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource BgHover}""/>
                            <Setter Property=""Foreground"" Value=""{DynamicResource TextPrimary}""/>
                        </Trigger>
                        <Trigger Property=""IsPressed"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource BgPressed}""/>
                        </Trigger>
                        <Trigger Property=""IsEnabled"" Value=""False"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.38""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""DangerButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""{DynamicResource DangerBrush}""/>
        <Setter Property=""Foreground"" Value=""#FFFFFF""/>
        <Setter Property=""FontWeight"" Value=""SemiBold""/>
        <Setter Property=""FontSize"" Value=""12""/>
        <Setter Property=""Padding"" Value=""14,0""/>
        <Setter Property=""Height"" Value=""30""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""0""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}"" CornerRadius=""7"" Padding=""{TemplateBinding Padding}"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource DangerHoverBrush}""/>
                        </Trigger>
                        <Trigger Property=""IsEnabled"" Value=""False"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.36""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""DangerGhostButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""Transparent""/>
        <Setter Property=""Foreground"" Value=""{DynamicResource DangerBrush}""/>
        <Setter Property=""FontWeight"" Value=""Medium""/>
        <Setter Property=""FontSize"" Value=""12""/>
        <Setter Property=""Padding"" Value=""10,0""/>
        <Setter Property=""Height"" Value=""30""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""0""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}"" CornerRadius=""7"" Padding=""{TemplateBinding Padding}"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource DangerSoftBrush}""/>
                        </Trigger>
                        <Trigger Property=""IsEnabled"" Value=""False"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.38""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""PresetChipButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""{DynamicResource BgSurfaceAlt}""/>
        <Setter Property=""Foreground"" Value=""{DynamicResource TextSecondary}""/>
        <Setter Property=""FontSize"" Value=""11.5""/>
        <Setter Property=""FontWeight"" Value=""Medium""/>
        <Setter Property=""Padding"" Value=""9,0""/>
        <Setter Property=""Height"" Value=""26""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""1""/>
        <Setter Property=""BorderBrush"" Value=""Transparent""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}""
                            BorderBrush=""{TemplateBinding BorderBrush}""
                            BorderThickness=""{TemplateBinding BorderThickness}""
                            CornerRadius=""6"" Padding=""{TemplateBinding Padding}"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource BgHover}""/>
                            <Setter Property=""Foreground"" Value=""{DynamicResource TextPrimary}""/>
                        </Trigger>
                        <Trigger Property=""IsEnabled"" Value=""False"">
                            <Setter TargetName=""bd"" Property=""Opacity"" Value=""0.4""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""WindowControlButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""Transparent""/>
        <Setter Property=""Foreground"" Value=""{DynamicResource TextSecondary}""/>
        <Setter Property=""Width"" Value=""36""/>
        <Setter Property=""Height"" Value=""32""/>
        <Setter Property=""FontSize"" Value=""13""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""0""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}"" CornerRadius=""6"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource BgHover}""/>
                            <Setter Property=""Foreground"" Value=""{DynamicResource TextPrimary}""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style x:Key=""WindowCloseButton"" TargetType=""Button"">
        <Setter Property=""Background"" Value=""Transparent""/>
        <Setter Property=""Foreground"" Value=""{DynamicResource TextSecondary}""/>
        <Setter Property=""Width"" Value=""36""/>
        <Setter Property=""Height"" Value=""32""/>
        <Setter Property=""FontSize"" Value=""14""/>
        <Setter Property=""Cursor"" Value=""Hand""/>
        <Setter Property=""BorderThickness"" Value=""0""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""Button"">
                    <Border x:Name=""bd"" Background=""{TemplateBinding Background}"" CornerRadius=""6"">
                        <ContentPresenter HorizontalAlignment=""Center"" VerticalAlignment=""Center""/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsMouseOver"" Value=""True"">
                            <Setter TargetName=""bd"" Property=""Background"" Value=""{DynamicResource DangerBrush}""/>
                            <Setter Property=""Foreground"" Value=""#FFFFFF""/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>

    <Style TargetType=""ScrollBar"">
        <Setter Property=""Width"" Value=""8""/>
        <Setter Property=""MinWidth"" Value=""8""/>
        <Setter Property=""Background"" Value=""Transparent""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""ScrollBar"">
                    <Grid Background=""Transparent"">
                        <Track x:Name=""PART_Track"" IsDirectionReversed=""True"">
                            <Track.Thumb>
                                <Thumb>
                                    <Thumb.Template>
                                        <ControlTemplate TargetType=""Thumb"">
                                            <Border x:Name=""thumbBd"" Background=""{DynamicResource ScrollThumbBrush}""
                                                    CornerRadius=""4"" Margin=""1,2,1,2""/>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property=""IsMouseOver"" Value=""True"">
                                                    <Setter TargetName=""thumbBd"" Property=""Background"" Value=""{DynamicResource ScrollThumbHoverBrush}""/>
                                                </Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </Thumb.Template>
                                </Thumb>
                            </Track.Thumb>
                        </Track>
                    </Grid>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
        <Style.Triggers>
            <Trigger Property=""Orientation"" Value=""Horizontal"">
                <Setter Property=""Width"" Value=""Auto""/>
                <Setter Property=""MinWidth"" Value=""0""/>
                <Setter Property=""Height"" Value=""8""/>
                <Setter Property=""MinHeight"" Value=""8""/>
                <Setter Property=""Template"">
                    <Setter.Value>
                        <ControlTemplate TargetType=""ScrollBar"">
                            <Grid Background=""Transparent"">
                                <Track x:Name=""PART_Track"" IsDirectionReversed=""False"">
                                    <Track.Thumb>
                                        <Thumb>
                                            <Thumb.Template>
                                                <ControlTemplate TargetType=""Thumb"">
                                                    <Border x:Name=""thumbBd"" Background=""{DynamicResource ScrollThumbBrush}""
                                                            CornerRadius=""4"" Margin=""2,1,2,1""/>
                                                    <ControlTemplate.Triggers>
                                                        <Trigger Property=""IsMouseOver"" Value=""True"">
                                                            <Setter TargetName=""thumbBd"" Property=""Background"" Value=""{DynamicResource ScrollThumbHoverBrush}""/>
                                                        </Trigger>
                                                    </ControlTemplate.Triggers>
                                                </ControlTemplate>
                                            </Thumb.Template>
                                        </Thumb>
                                    </Track.Thumb>
                                </Track>
                            </Grid>
                        </ControlTemplate>
                    </Setter.Value>
                </Setter>
            </Trigger>
        </Style.Triggers>
    </Style>

    <Style x:Key=""FlowTreeItemStyle"" TargetType=""TreeViewItem"">
        <Setter Property=""Background"" Value=""Transparent""/>
        <Setter Property=""Padding"" Value=""0""/>
        <Setter Property=""Margin"" Value=""0,2,0,2""/>
        <Setter Property=""FocusVisualStyle"" Value=""{x:Null}""/>
        <Setter Property=""Template"">
            <Setter.Value>
                <ControlTemplate TargetType=""TreeViewItem"">
                    <StackPanel>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width=""18""/>
                                <ColumnDefinition Width=""*""/>
                            </Grid.ColumnDefinitions>
                            <ToggleButton x:Name=""Expander"" Grid.Column=""0"" Width=""16"" Height=""16""
                                          VerticalAlignment=""Center"" HorizontalAlignment=""Center""
                                          IsChecked=""{Binding IsExpanded, RelativeSource={RelativeSource TemplatedParent}}""
                                          ClickMode=""Press"" Cursor=""Hand"">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType=""ToggleButton"">
                                        <Border Background=""Transparent"" Width=""16"" Height=""16"">
                                            <Path x:Name=""ExpandPath"" HorizontalAlignment=""Center"" VerticalAlignment=""Center""
                                                  Fill=""{DynamicResource TextMuted}"" Data=""M 0 0 L 4.5 4 L 0 8 Z""/>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property=""IsChecked"" Value=""True"">
                                                <Setter TargetName=""ExpandPath"" Property=""Data"" Value=""M 0 2 L 8 2 L 4 6.5 Z""/>
                                            </Trigger>
                                            <Trigger Property=""IsMouseOver"" Value=""True"">
                                                <Setter TargetName=""ExpandPath"" Property=""Fill"" Value=""{DynamicResource TextPrimary}""/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <Border x:Name=""Bd"" Grid.Column=""1"" CornerRadius=""8""
                                    Background=""{DynamicResource BgSurfaceAlt}""
                                    BorderBrush=""{DynamicResource BorderSubtle}""
                                    BorderThickness=""1"" Padding=""0"">
                                <ContentPresenter x:Name=""PART_Header"" ContentSource=""Header""
                                                  HorizontalAlignment=""Stretch"" VerticalAlignment=""Center""/>
                            </Border>
                        </Grid>
                        <ItemsPresenter x:Name=""ItemsHost"" Margin=""20,2,0,2""/>
                    </StackPanel>
                    <ControlTemplate.Triggers>
                        <Trigger Property=""IsExpanded"" Value=""False"">
                            <Setter TargetName=""ItemsHost"" Property=""Visibility"" Value=""Collapsed""/>
                        </Trigger>
                        <Trigger Property=""HasItems"" Value=""False"">
                            <Setter TargetName=""Expander"" Property=""Visibility"" Value=""Hidden""/>
                        </Trigger>
                        <Trigger Property=""IsSelected"" Value=""True"">
                            <Setter TargetName=""Bd"" Property=""Background"" Value=""{DynamicResource AccentSoftBrush}""/>
                            <Setter TargetName=""Bd"" Property=""BorderBrush"" Value=""{DynamicResource AccentBrush}""/>
                        </Trigger>
                        <MultiTrigger>
                            <MultiTrigger.Conditions>
                                <Condition Property=""IsSelected"" Value=""False""/>
                                <Condition SourceName=""Bd"" Property=""IsMouseOver"" Value=""True""/>
                            </MultiTrigger.Conditions>
                            <Setter TargetName=""Bd"" Property=""Background"" Value=""{DynamicResource BgHover}""/>
                            <Setter TargetName=""Bd"" Property=""BorderBrush"" Value=""{DynamicResource BorderStrong}""/>
                        </MultiTrigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value>
        </Setter>
    </Style>
</ResourceDictionary>";
            return (ResourceDictionary)XamlReader.Parse(xaml);
        }

        public static void ApplyToWindow(Window window)
        {
            window.Resources.MergedDictionaries.Clear();
            window.Resources.MergedDictionaries.Add(CreateColorDictionary(IsDark));
            window.Resources.MergedDictionaries.Add(CreateBaseStyles());
        }

        public static void RefreshWindowColors(Window window)
        {
            if (window.Resources.MergedDictionaries.Count > 0)
                window.Resources.MergedDictionaries[0] = CreateColorDictionary(IsDark);
            else
                ApplyToWindow(window);
        }

        public static List<string> SplitHotkeyDisplay(string displayText)
        {
            List<string> parts = new List<string>();
            if (String.IsNullOrEmpty(displayText))
                return parts;
            string remaining = displayText;
            while (true)
            {
                if (remaining.StartsWith("Ctrl+", StringComparison.OrdinalIgnoreCase) && remaining.Length > 5)
                {
                    parts.Add("Ctrl");
                    remaining = remaining.Substring(5);
                }
                else if (remaining.StartsWith("Alt+", StringComparison.OrdinalIgnoreCase) && remaining.Length > 4)
                {
                    parts.Add("Alt");
                    remaining = remaining.Substring(4);
                }
                else if (remaining.StartsWith("Shift+", StringComparison.OrdinalIgnoreCase) && remaining.Length > 6)
                {
                    parts.Add("Shift");
                    remaining = remaining.Substring(6);
                }
                else
                {
                    parts.Add(remaining);
                    break;
                }
            }
            return parts;
        }

        public static void EnableWin11RoundedCorners(Window window)
        {
            try
            {
                IntPtr handle = new WindowInteropHelper(window).Handle;
                if (handle == IntPtr.Zero)
                    return;
                int preference = 2; // DWMWCP_ROUND
                DwmSetWindowAttribute(handle, 33, ref preference, sizeof(int));
            }
            catch
            {
                // Ignore on older Windows versions that do not support DWMWA_WINDOW_CORNER_PREFERENCE.
            }
        }

        [DllImport("dwmapi.dll", PreserveSig = true)]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    }

    public sealed class NumericStepper : UserControl
    {
        private readonly Button _decButton;
        private readonly Button _incButton;
        private readonly TextBox _input;
        private decimal _minimum = 0;
        private decimal _maximum = 100;
        private decimal _increment = 1;
        private int _decimalPlaces = 0;
        private decimal _value = 0;

        public event EventHandler ValueChanged;

        public NumericStepper()
        {
            Border shell = new Border();
            shell.CornerRadius = new CornerRadius(7);
            shell.BorderThickness = new Thickness(1);
            shell.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            shell.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            shell.Height = 30;

            Grid grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(28) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(28) });

            _decButton = CreateStepButton("\u2212");
            _decButton.Click += delegate { Commit(); SetValue(_value - _increment, true); };

            _input = new TextBox();
            _input.BorderThickness = new Thickness(0);
            _input.Background = Brushes.Transparent;
            _input.SetResourceReference(TextBox.ForegroundProperty, "TextPrimary");
            _input.SetResourceReference(TextBox.CaretBrushProperty, "AccentBrush");
            _input.FontSize = 12.5;
            _input.FontWeight = FontWeights.SemiBold;
            _input.HorizontalContentAlignment = HorizontalAlignment.Center;
            _input.VerticalContentAlignment = VerticalAlignment.Center;
            _input.Padding = new Thickness(4, 0, 4, 0);
            _input.LostFocus += delegate { Commit(); };
            _input.LostKeyboardFocus += delegate { Commit(); };
            _input.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                if (e.Key == Key.Enter)
                {
                    Commit();
                    e.Handled = true;
                }
                else if (e.Key == Key.Up)
                {
                    Commit();
                    SetValue(_value + _increment, true);
                    e.Handled = true;
                }
                else if (e.Key == Key.Down)
                {
                    Commit();
                    SetValue(_value - _increment, true);
                    e.Handled = true;
                }
            };
            _input.PreviewMouseWheel += delegate(object sender, MouseWheelEventArgs e)
            {
                if (!IsEnabled)
                    return;
                Commit();
                SetValue(_value + (e.Delta > 0 ? _increment : -_increment), true);
                e.Handled = true;
            };

            _incButton = CreateStepButton("+");
            _incButton.Click += delegate { Commit(); SetValue(_value + _increment, true); };

            Grid.SetColumn(_decButton, 0);
            Grid.SetColumn(_input, 1);
            Grid.SetColumn(_incButton, 2);
            grid.Children.Add(_decButton);
            grid.Children.Add(_input);
            grid.Children.Add(_incButton);

            shell.Child = grid;
            Content = shell;
            Width = 122;
            UpdateText();
        }

        private static Button CreateStepButton(string glyph)
        {
            Button btn = new Button();
            btn.Content = glyph;
            btn.SetResourceReference(Button.StyleProperty, "GhostButton");
            btn.Height = 28;
            btn.Padding = new Thickness(0);
            btn.FontSize = 13;
            btn.Focusable = false;
            return btn;
        }

        public decimal Minimum
        {
            get { return _minimum; }
            set { _minimum = value; SetValue(_value, false); }
        }

        public decimal Maximum
        {
            get { return _maximum; }
            set { _maximum = value; SetValue(_value, false); }
        }

        public decimal Increment
        {
            get { return _increment; }
            set { _increment = value > 0 ? value : 1; }
        }

        public int DecimalPlaces
        {
            get { return _decimalPlaces; }
            set { _decimalPlaces = Math.Max(0, value); UpdateText(); }
        }

        public decimal Value
        {
            get { return _value; }
            set { SetValue(value, true); }
        }

        public void Commit()
        {
            CommitText();
        }

        internal void SetRawTextForSelfTest(string text)
        {
            _input.Text = text;
        }

        internal string GetRawTextForSelfTest()
        {
            return _input.Text;
        }

        private void CommitText()
        {
            decimal parsed;
            if (Decimal.TryParse(_input.Text.Trim(), NumberStyles.Number, CultureInfo.CurrentCulture, out parsed) ||
                Decimal.TryParse(_input.Text.Trim(), NumberStyles.Number, CultureInfo.InvariantCulture, out parsed))
            {
                SetValue(parsed, true);
            }
            else
            {
                UpdateText();
            }
        }

        private void SetValue(decimal candidate, bool raiseEvent)
        {
            decimal clamped = Math.Max(_minimum, Math.Min(_maximum, Math.Round(candidate, _decimalPlaces)));
            bool changed = clamped != _value;
            _value = clamped;
            UpdateText();
            if (changed && raiseEvent)
            {
                EventHandler handler = ValueChanged;
                if (handler != null)
                    handler(this, EventArgs.Empty);
            }
        }

        private void UpdateText()
        {
            string format = _decimalPlaces > 0 ? ("0." + new string('0', _decimalPlaces)) : "0";
            _input.Text = _value.ToString(format, CultureInfo.CurrentCulture);
        }
    }

    public sealed class WpfKeyCaptureBox : TextBox
    {
        public WpfKeyCaptureBox()
        {
            IsReadOnly = true;
            Cursor = Cursors.Hand;
            FontFamily = new FontFamily("Cascadia Mono, Consolas, Segoe UI");
            FontSize = 13.5;
            FontWeight = FontWeights.SemiBold;
            HorizontalContentAlignment = HorizontalAlignment.Center;
            VerticalContentAlignment = VerticalAlignment.Center;
            Height = 40;
            Padding = new Thickness(12, 0, 12, 0);
            BorderThickness = new Thickness(1.5);
            SetResourceReference(BackgroundProperty, "BgKeycap");
            SetResourceReference(ForegroundProperty, "TextPrimary");
            SetResourceReference(BorderBrushProperty, "BgKeycapBorder");
            AcceptsTab = true;
            AcceptsReturn = true;
            InputMethod.SetIsInputMethodEnabled(this, false);
        }

        protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e)
        {
            base.OnGotKeyboardFocus(e);
            SetResourceReference(BorderBrushProperty, "AccentBrush");
        }

        protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e)
        {
            base.OnLostKeyboardFocus(e);
            SetResourceReference(BorderBrushProperty, "BgKeycapBorder");
        }

        protected override void OnPreviewKeyDown(KeyEventArgs e)
        {
            Key actualKey = e.Key == Key.ImeProcessed ? e.ImeProcessedKey : (e.Key == Key.System ? e.SystemKey : e.Key);
            CaptureWpfKey(actualKey, Keyboard.Modifiers);
            e.Handled = true;
        }

        protected override void OnPreviewTextInput(TextCompositionEventArgs e)
        {
            e.Handled = true;
        }

        internal bool CaptureWpfKey(Key wpfKey, ModifierKeys modifiers)
        {
            if (IsModifierWpfKey(wpfKey))
                return false;

            int vk = KeyInterop.VirtualKeyFromKey(wpfKey);
            if (vk <= 0 || vk > 255)
                return false;

            WinFormsKeys key = (WinFormsKeys)vk;
            if (key == WinFormsKeys.None || key == WinFormsKeys.ProcessKey ||
                key == WinFormsKeys.ControlKey || key == WinFormsKeys.ShiftKey ||
                key == WinFormsKeys.Menu || key == WinFormsKeys.LControlKey || key == WinFormsKeys.RControlKey ||
                key == WinFormsKeys.LShiftKey || key == WinFormsKeys.RShiftKey ||
                key == WinFormsKeys.LMenu || key == WinFormsKeys.RMenu)
                return false;

            string name;
            switch (key)
            {
                case WinFormsKeys.PageUp: name = "PageUp"; break;
                case WinFormsKeys.PageDown: name = "PageDown"; break;
                case WinFormsKeys.Enter: name = "Enter"; break;
                case WinFormsKeys.Back: name = "Back"; break;
                case WinFormsKeys.PrintScreen: name = "PrintScreen"; break;
                default: name = key.ToString(); break;
            }

            string chord = ((modifiers & ModifierKeys.Control) != 0 ? "Ctrl+" : String.Empty) +
                ((modifiers & ModifierKeys.Alt) != 0 ? "Alt+" : String.Empty) +
                ((modifiers & ModifierKeys.Shift) != 0 ? "Shift+" : String.Empty) + name;

            try
            {
                ManualProgramValidator.ParseKeyChord(chord);
            }
            catch (InvalidDataException)
            {
                return false;
            }

            Text = chord;
            CaretIndex = Text.Length;
            return true;
        }

        private static bool IsModifierWpfKey(Key key)
        {
            return key == Key.None || key == Key.LeftCtrl || key == Key.RightCtrl ||
                key == Key.LeftAlt || key == Key.RightAlt ||
                key == Key.LeftShift || key == Key.RightShift ||
                key == Key.LWin || key == Key.RWin || key == Key.System;
        }

        internal static void RunCaptureSelfTests()
        {
            WpfKeyCaptureBox box = new WpfKeyCaptureBox();
            Key[] keys = new Key[]
            {
                Key.PageUp, Key.PageDown, Key.Left, Key.Right, Key.Up, Key.Down,
                Key.Home, Key.End, Key.Insert, Key.Delete, Key.Tab, Key.Enter,
                Key.Escape, Key.Back, Key.F1, Key.A, Key.PageUp, Key.A, Key.F4
            };
            ModifierKeys[] mods = new ModifierKeys[]
            {
                ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None,
                ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None,
                ModifierKeys.None, ModifierKeys.None, ModifierKeys.None, ModifierKeys.None,
                ModifierKeys.Control, ModifierKeys.Control | ModifierKeys.Shift, ModifierKeys.Alt
            };
            string[] expected = new string[]
            {
                "PageUp", "PageDown", "Left", "Right", "Up", "Down",
                "Home", "End", "Insert", "Delete", "Tab", "Enter",
                "Escape", "Back", "F1", "A", "Ctrl+PageUp", "Ctrl+Shift+A", "Alt+F4"
            };
            for (int i = 0; i < keys.Length; i++)
            {
                if (!box.CaptureWpfKey(keys[i], mods[i]) || box.Text != expected[i])
                    throw new InvalidOperationException("WPF key capture failed for " + expected[i] + " (got " + box.Text + ").");
                ManualProgramValidator.ParseKeyChord(box.Text);
            }
            box.CaptureWpfKey(Key.LeftCtrl, ModifierKeys.Control);
            if (box.Text != "Alt+F4")
                throw new InvalidOperationException("Modifier-only key press replaced the recorded chord.");
            if (box.CaptureWpfKey(Key.ImeProcessed, ModifierKeys.None) || box.Text != "Alt+F4")
                throw new InvalidOperationException("IME ProcessKey must not replace the recorded chord.");
        }
    }

    public sealed class ShortcutDialog : Window
    {
        private readonly StackPanel _keycapRow;
        private readonly TextBlock _hintText;
        private readonly Button _saveButton;

        public ShortcutConfiguration SelectedShortcut { get; private set; }

        public ShortcutDialog(ShortcutConfiguration current)
        {
            Title = "\u4FEE\u6539\u5168\u5C40\u5FEB\u6377\u952E";
            Width = 440;
            Height = 256;
            ResizeMode = ResizeMode.NoResize;
            WindowStyle = WindowStyle.None;
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
            ShowInTaskbar = false;
            FontFamily = new FontFamily("Segoe UI Variable Text, Microsoft YaHei UI, Segoe UI");
            TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
            UseLayoutRounding = true;
            SnapsToDevicePixels = true;
            InputMethod.SetIsInputMethodEnabled(this, false);

            WindowChrome chrome = new WindowChrome();
            chrome.CaptionHeight = 40;
            chrome.CornerRadius = new CornerRadius(0);
            chrome.GlassFrameThickness = new Thickness(0);
            chrome.ResizeBorderThickness = new Thickness(0);
            WindowChrome.SetWindowChrome(this, chrome);

            ThemeManager.ApplyToWindow(this);
            SetResourceReference(BackgroundProperty, "BgSurface");

            SourceInitialized += delegate { ThemeManager.EnableWin11RoundedCorners(this); };

            Border rootBorder = new Border();
            rootBorder.BorderThickness = new Thickness(1);
            rootBorder.SetResourceReference(Border.BorderBrushProperty, "BorderStrong");
            rootBorder.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            rootBorder.Padding = new Thickness(24, 20, 24, 20);

            Grid layout = new Grid();
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            TextBlock title = new TextBlock();
            title.Text = "\u8BBE\u7F6E\u5168\u5C40\u89E6\u53D1\u5FEB\u6377\u952E";
            title.FontSize = 16;
            title.FontWeight = FontWeights.SemiBold;
            title.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");

            TextBlock subtitle = new TextBlock();
            subtitle.Text = "\u76F4\u63A5\u6309\u4E0B\u65B0\u7684\u7EC4\u5408\u952E\uFF08\u81F3\u5C11\u5305\u542B Ctrl\u3001Alt \u6216 Shift \u4E4B\u4E00\uFF09\u3002";
            subtitle.FontSize = 12;
            subtitle.Margin = new Thickness(0, 6, 0, 14);
            subtitle.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");

            Border captureBox = new Border();
            captureBox.CornerRadius = new CornerRadius(10);
            captureBox.BorderThickness = new Thickness(1.5);
            captureBox.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            captureBox.SetResourceReference(Border.BorderBrushProperty, "AccentSoftBorderBrush");
            captureBox.Padding = new Thickness(12);
            captureBox.MinHeight = 64;

            _keycapRow = new StackPanel();
            _keycapRow.Orientation = Orientation.Horizontal;
            _keycapRow.HorizontalAlignment = HorizontalAlignment.Center;
            _keycapRow.VerticalAlignment = VerticalAlignment.Center;
            captureBox.Child = _keycapRow;
            RenderKeycaps(current.DisplayText());

            _hintText = new TextBlock();
            _hintText.Text = "\u7B49\u5F85\u6309\u952E\u2026  \u6309 Esc \u53D6\u6D88";
            _hintText.FontSize = 11.5;
            _hintText.Margin = new Thickness(0, 10, 0, 16);
            _hintText.HorizontalAlignment = HorizontalAlignment.Center;
            _hintText.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");

            StackPanel actions = new StackPanel();
            actions.Orientation = Orientation.Horizontal;
            actions.HorizontalAlignment = HorizontalAlignment.Right;

            Button cancelButton = new Button();
            cancelButton.Content = "\u53D6\u6D88";
            cancelButton.SetResourceReference(Button.StyleProperty, "SecondaryButton");
            cancelButton.Width = 76;
            cancelButton.Height = 32;
            cancelButton.Margin = new Thickness(0, 0, 8, 0);
            cancelButton.Click += delegate { DialogResult = false; Close(); };

            _saveButton = new Button();
            _saveButton.Content = "\u4FDD\u5B58\u5FEB\u6377\u952E";
            _saveButton.SetResourceReference(Button.StyleProperty, "PrimaryButton");
            _saveButton.MinWidth = 104;
            _saveButton.IsEnabled = false;
            _saveButton.Click += delegate
            {
                if (SelectedShortcut != null)
                {
                    DialogResult = true;
                    Close();
                }
            };

            actions.Children.Add(cancelButton);
            actions.Children.Add(_saveButton);

            Grid.SetRow(title, 0);
            Grid.SetRow(subtitle, 1);
            Grid.SetRow(captureBox, 2);
            Grid.SetRow(_hintText, 3);
            Grid.SetRow(actions, 4);

            layout.Children.Add(title);
            layout.Children.Add(subtitle);
            layout.Children.Add(captureBox);
            layout.Children.Add(_hintText);
            layout.Children.Add(actions);

            rootBorder.Child = layout;
            Content = rootBorder;
        }

        private void RenderKeycaps(string displayText)
        {
            _keycapRow.Children.Clear();
            List<string> parts = ThemeManager.SplitHotkeyDisplay(displayText);
            for (int i = 0; i < parts.Count; i++)
            {
                if (i > 0)
                {
                    TextBlock plus = new TextBlock();
                    plus.Text = "+";
                    plus.FontSize = 13;
                    plus.FontWeight = FontWeights.SemiBold;
                    plus.Margin = new Thickness(6, 0, 6, 0);
                    plus.VerticalAlignment = VerticalAlignment.Center;
                    plus.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
                    _keycapRow.Children.Add(plus);
                }

                Border cap = new Border();
                cap.CornerRadius = new CornerRadius(7);
                cap.BorderThickness = new Thickness(1, 1, 1, 2.5);
                cap.Padding = new Thickness(12, 6, 12, 6);
                cap.SetResourceReference(Border.BackgroundProperty, "BgKeycap");
                cap.SetResourceReference(Border.BorderBrushProperty, "BgKeycapBorder");

                TextBlock txt = new TextBlock();
                txt.Text = parts[i];
                txt.FontFamily = new FontFamily("Cascadia Mono, Consolas, Segoe UI");
                txt.FontSize = 14;
                txt.FontWeight = FontWeights.Bold;
                txt.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
                cap.Child = txt;
                _keycapRow.Children.Add(cap);
            }
        }

        protected override void OnPreviewKeyDown(KeyEventArgs e)
        {
            Key actualKey = e.Key == Key.ImeProcessed ? e.ImeProcessedKey : (e.Key == Key.System ? e.SystemKey : e.Key);
            if (actualKey == Key.Escape)
            {
                DialogResult = false;
                Close();
                e.Handled = true;
                return;
            }

            if (actualKey == Key.LeftCtrl || actualKey == Key.RightCtrl ||
                actualKey == Key.LeftAlt || actualKey == Key.RightAlt ||
                actualKey == Key.LeftShift || actualKey == Key.RightShift ||
                actualKey == Key.LWin || actualKey == Key.RWin ||
                actualKey == Key.None || actualKey == Key.ImeProcessed)
            {
                e.Handled = true;
                return;
            }

            uint modifiers = 0;
            ModifierKeys mods = Keyboard.Modifiers;
            if ((mods & ModifierKeys.Control) != 0)
                modifiers |= ShortcutConfiguration.ModifierControl;
            if ((mods & ModifierKeys.Alt) != 0)
                modifiers |= ShortcutConfiguration.ModifierAlt;
            if ((mods & ModifierKeys.Shift) != 0)
                modifiers |= ShortcutConfiguration.ModifierShift;

            int vk = KeyInterop.VirtualKeyFromKey(actualKey);
            if (vk == (int)WinFormsKeys.ProcessKey)
            {
                e.Handled = true;
                return;
            }
            if (modifiers == 0)
            {
                _hintText.Text = "\u8BF7\u81F3\u5C11\u642D\u914D Ctrl\u3001Alt \u6216 Shift \u4E2D\u7684\u4E00\u4E2A\u4FEE\u9970\u952E\u3002";
                _hintText.SetResourceReference(TextBlock.ForegroundProperty, "DangerBrush");
            }
            else if (vk > 0 && vk <= 255)
            {
                try
                {
                    SelectedShortcut = new ShortcutConfiguration(modifiers, (uint)vk);
                    RenderKeycaps(SelectedShortcut.DisplayText());
                    _hintText.Text = "\u5DF2\u8BC6\u522B\uFF0C\u70B9\u51FB\u201C\u4FDD\u5B58\u5FEB\u6377\u952E\u201D\u751F\u6548\u3002";
                    _hintText.SetResourceReference(TextBlock.ForegroundProperty, "SuccessBrush");
                    _saveButton.IsEnabled = true;
                }
                catch
                {
                    _hintText.Text = "\u8BE5\u6309\u952E\u4E0D\u53EF\u7528\u4F5C\u5168\u5C40\u5FEB\u6377\u952E\u3002";
                    _hintText.SetResourceReference(TextBlock.ForegroundProperty, "DangerBrush");
                }
            }

            e.Handled = true;
        }
    }

    public sealed class ManualFlowView : UserControl
    {
        private readonly TreeView _tree;
        private readonly StackPanel _inspectorBody;
        private readonly TextBlock _inspectorTitle;
        private readonly TextBlock _fileBadgeText;
        private readonly Ellipse _dirtyDot;
        private readonly TextBlock _countBadge;
        private readonly StackPanel _emptyState;
        private readonly TextBlock _statusText;
        private readonly Button _stopButton;
        private string _currentPath;
        private bool _dirty;
        private bool _loadingInspector;
        private Point _dragStartPoint;
        private TreeViewItem _dragCandidate;

        public event EventHandler StopRequested;
        public event Action<string> StatusChanged;

        public ManualFlowView()
        {
            Grid root = new Grid();
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            // Top Studio Toolbar
            Border toolbarCard = new Border();
            toolbarCard.CornerRadius = new CornerRadius(10);
            toolbarCard.BorderThickness = new Thickness(1);
            toolbarCard.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            toolbarCard.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            toolbarCard.Padding = new Thickness(12, 8, 12, 8);
            toolbarCard.Margin = new Thickness(0, 0, 0, 12);

            Grid toolbarGrid = new Grid();
            toolbarGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            toolbarGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            StackPanel leftBar = new StackPanel();
            leftBar.Orientation = Orientation.Horizontal;
            leftBar.VerticalAlignment = VerticalAlignment.Center;

            Border filePill = new Border();
            filePill.CornerRadius = new CornerRadius(6);
            filePill.Padding = new Thickness(9, 4, 9, 4);
            filePill.Margin = new Thickness(0, 0, 10, 0);
            filePill.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            StackPanel filePillContent = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _dirtyDot = new Ellipse { Width = 6, Height = 6, Margin = new Thickness(0, 0, 6, 0), Visibility = Visibility.Collapsed };
            _dirtyDot.SetResourceReference(Shape.FillProperty, "WarningBrush");
            _fileBadgeText = new TextBlock { Text = "\u672A\u547D\u540D\u6D41\u7A0B", FontSize = 12, FontWeight = FontWeights.SemiBold, MaxWidth = 180, TextTrimming = TextTrimming.CharacterEllipsis };
            _fileBadgeText.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            filePillContent.Children.Add(_dirtyDot);
            filePillContent.Children.Add(_fileBadgeText);
            filePill.Child = filePillContent;
            leftBar.Children.Add(filePill);

            leftBar.Children.Add(CreateToolButton("\u65B0\u5EFA", "GhostButton", NewProgram));
            leftBar.Children.Add(CreateToolButton("\u6253\u5F00 JSON", "GhostButton", OpenProgram));
            leftBar.Children.Add(CreateToolButton("\u4FDD\u5B58", "SecondaryButton", delegate { SaveProgram(); }));
            leftBar.Children.Add(CreateToolButton("\u53E6\u5B58\u4E3A", "GhostButton", delegate { SaveAsProgram(); }));

            StackPanel rightBar = new StackPanel();
            rightBar.Orientation = Orientation.Horizontal;
            rightBar.VerticalAlignment = VerticalAlignment.Center;

            rightBar.Children.Add(CreateBlockAddButton("+ \u6587\u672C", "BlockTextSoft", "BlockTextAccent", delegate { AddBlock(ManualBlock.Text); }));
            rightBar.Children.Add(CreateBlockAddButton("+ \u6309\u952E", "BlockKeySoft", "BlockKeyAccent", delegate { AddBlock(ManualBlock.Key); }));
            rightBar.Children.Add(CreateBlockAddButton("+ \u7B49\u5F85", "BlockWaitSoft", "BlockWaitAccent", delegate { AddBlock(ManualBlock.Wait); }));
            rightBar.Children.Add(CreateBlockAddButton("+ \u5FAA\u73AF", "BlockLoopSoft", "BlockLoopAccent", delegate { AddBlock(ManualBlock.Loop); }));

            Border sep = new Border { Width = 1, Height = 18, Margin = new Thickness(6, 0, 6, 0) };
            sep.SetResourceReference(Border.BackgroundProperty, "BorderSubtle");
            rightBar.Children.Add(sep);

            Button deleteBtn = CreateToolButton("\u5220\u9664", "DangerGhostButton", DeleteSelectedBlock);
            deleteBtn.Margin = new Thickness(0);
            rightBar.Children.Add(deleteBtn);

            Grid.SetColumn(leftBar, 0);
            Grid.SetColumn(rightBar, 1);
            toolbarGrid.Children.Add(leftBar);
            toolbarGrid.Children.Add(rightBar);
            toolbarCard.Child = toolbarGrid;

            // Master-Detail Split Canvas
            Grid splitGrid = new Grid();
            splitGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(58, GridUnitType.Star), MinWidth = 280 });
            splitGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(12) });
            splitGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(42, GridUnitType.Star), MinWidth = 260 });

            // Left: Visual Block Tree Card
            Border treeCard = new Border();
            treeCard.CornerRadius = new CornerRadius(12);
            treeCard.BorderThickness = new Thickness(1);
            treeCard.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            treeCard.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");

            Grid treeCardLayout = new Grid();
            treeCardLayout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            treeCardLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

            Border treeHeader = new Border();
            treeHeader.BorderThickness = new Thickness(0, 0, 0, 1);
            treeHeader.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            treeHeader.Padding = new Thickness(16, 11, 16, 11);
            Grid treeHeaderGrid = new Grid();
            treeHeaderGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            treeHeaderGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            TextBlock treeTitle = new TextBlock { Text = "\u6267\u884C\u6D41\u7A0B", FontSize = 13, FontWeight = FontWeights.SemiBold };
            treeTitle.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            _countBadge = new TextBlock { Text = "0 \u4E2A\u6B65\u9AA4", FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center };
            _countBadge.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            Grid.SetColumn(treeTitle, 0);
            Grid.SetColumn(_countBadge, 1);
            treeHeaderGrid.Children.Add(treeTitle);
            treeHeaderGrid.Children.Add(_countBadge);
            treeHeader.Child = treeHeaderGrid;

            Grid treeHost = new Grid();
            _tree = new TreeView();
            _tree.BorderThickness = new Thickness(0);
            _tree.Background = Brushes.Transparent;
            _tree.Padding = new Thickness(10, 10, 12, 10);
            _tree.AllowDrop = true;
            _tree.SetResourceReference(TreeView.ItemContainerStyleProperty, "FlowTreeItemStyle");
            _tree.SelectedItemChanged += delegate { RenderInspector(); };
            _tree.PreviewMouseLeftButtonDown += TreePreviewMouseDown;
            _tree.PreviewMouseLeftButtonUp += delegate { _dragCandidate = null; };
            _tree.PreviewMouseMove += TreePreviewMouseMove;
            _tree.DragOver += TreeDragOver;
            _tree.Drop += TreeDrop;

            _emptyState = new StackPanel();
            _emptyState.VerticalAlignment = VerticalAlignment.Center;
            _emptyState.HorizontalAlignment = HorizontalAlignment.Center;
            _emptyState.IsHitTestVisible = false;
            TextBlock emptyTitle = new TextBlock { Text = "\u5F00\u59CB\u7F16\u6392\u81EA\u52A8\u5316\u6D41\u7A0B", FontSize = 14, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center };
            emptyTitle.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            TextBlock emptySub = new TextBlock { Text = "\u70B9\u51FB\u53F3\u4E0A\u65B9\u6DFB\u52A0\u6587\u672C\u3001\u6309\u952E\u3001\u7B49\u5F85\u6216\u5FAA\u73AF\u79EF\u6728\uFF0C\u652F\u6301\u62D6\u62FD\u6392\u5E8F\u4E0E\u5D4C\u5957", FontSize = 12, Margin = new Thickness(0, 6, 0, 0), HorizontalAlignment = HorizontalAlignment.Center, TextWrapping = TextWrapping.Wrap, MaxWidth = 320, TextAlignment = TextAlignment.Center };
            emptySub.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            _emptyState.Children.Add(emptyTitle);
            _emptyState.Children.Add(emptySub);

            treeHost.Children.Add(_tree);
            treeHost.Children.Add(_emptyState);

            Grid.SetRow(treeHeader, 0);
            Grid.SetRow(treeHost, 1);
            treeCardLayout.Children.Add(treeHeader);
            treeCardLayout.Children.Add(treeHost);
            treeCard.Child = treeCardLayout;

            // Splitter
            GridSplitter splitter = new GridSplitter();
            splitter.Width = 12;
            splitter.HorizontalAlignment = HorizontalAlignment.Center;
            splitter.VerticalAlignment = VerticalAlignment.Stretch;
            splitter.Background = Brushes.Transparent;
            splitter.ShowsPreview = false;

            // Right: Property Inspector Card
            Border inspectorCard = new Border();
            inspectorCard.CornerRadius = new CornerRadius(12);
            inspectorCard.BorderThickness = new Thickness(1);
            inspectorCard.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            inspectorCard.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");

            Grid inspectorLayout = new Grid();
            inspectorLayout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            inspectorLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

            Border inspectorHeader = new Border();
            inspectorHeader.BorderThickness = new Thickness(0, 0, 0, 1);
            inspectorHeader.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            inspectorHeader.Padding = new Thickness(16, 11, 16, 11);
            _inspectorTitle = new TextBlock { Text = "\u5C5E\u6027\u68C0\u67E5\u5668", FontSize = 13, FontWeight = FontWeights.SemiBold };
            _inspectorTitle.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            inspectorHeader.Child = _inspectorTitle;

            ScrollViewer inspectorScroll = new ScrollViewer();
            inspectorScroll.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            inspectorScroll.HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled;
            _inspectorBody = new StackPanel();
            _inspectorBody.Margin = new Thickness(16, 14, 16, 16);
            inspectorScroll.Content = _inspectorBody;

            Grid.SetRow(inspectorHeader, 0);
            Grid.SetRow(inspectorScroll, 1);
            inspectorLayout.Children.Add(inspectorHeader);
            inspectorLayout.Children.Add(inspectorScroll);
            inspectorCard.Child = inspectorLayout;

            Grid.SetColumn(treeCard, 0);
            Grid.SetColumn(splitter, 1);
            Grid.SetColumn(inspectorCard, 2);
            splitGrid.Children.Add(treeCard);
            splitGrid.Children.Add(splitter);
            splitGrid.Children.Add(inspectorCard);

            // Bottom Execution Dock
            Border execDock = new Border();
            execDock.CornerRadius = new CornerRadius(10);
            execDock.BorderThickness = new Thickness(1);
            execDock.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            execDock.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            execDock.Padding = new Thickness(14, 8, 12, 8);
            execDock.Margin = new Thickness(0, 12, 0, 0);

            Grid execGrid = new Grid();
            execGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            execGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            _statusText = new TextBlock();
            _statusText.Text = "\u62D6\u52A8\u79EF\u6728\u53EF\u8C03\u6574\u987A\u5E8F\uFF0C\u653E\u5230\u5FAA\u73AF\u79EF\u6728\u4E0A\u53EF\u52A0\u5165\u5FAA\u73AF\u4F53\u3002";
            _statusText.FontSize = 12;
            _statusText.VerticalAlignment = VerticalAlignment.Center;
            _statusText.TextTrimming = TextTrimming.CharacterEllipsis;
            _statusText.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");

            _stopButton = new Button();
            _stopButton.Content = "\u505C\u6B62\u8FD0\u884C";
            _stopButton.SetResourceReference(Button.StyleProperty, "DangerButton");
            _stopButton.MinWidth = 88;
            _stopButton.IsEnabled = false;
            _stopButton.Margin = new Thickness(12, 0, 0, 0);
            _stopButton.Click += delegate
            {
                EventHandler handler = StopRequested;
                if (handler != null)
                    handler(this, EventArgs.Empty);
            };

            Grid.SetColumn(_statusText, 0);
            Grid.SetColumn(_stopButton, 1);
            execGrid.Children.Add(_statusText);
            execGrid.Children.Add(_stopButton);
            execDock.Child = execGrid;

            Grid.SetRow(toolbarCard, 0);
            Grid.SetRow(splitGrid, 1);
            Grid.SetRow(execDock, 2);
            root.Children.Add(toolbarCard);
            root.Children.Add(splitGrid);
            root.Children.Add(execDock);

            Content = root;
            RenderInspector();
            UpdateCounts();
        }

        private static Button CreateToolButton(string text, string styleKey, RoutedEventHandler handler)
        {
            Button btn = new Button();
            btn.Content = text;
            btn.SetResourceReference(Button.StyleProperty, styleKey);
            btn.Margin = new Thickness(0, 0, 6, 0);
            btn.Click += handler;
            return btn;
        }

        private static Button CreateBlockAddButton(string text, string bgKey, string fgKey, RoutedEventHandler handler)
        {
            Button btn = new Button();
            btn.Content = text;
            btn.SetResourceReference(Button.StyleProperty, "PresetChipButton");
            btn.SetResourceReference(Button.BackgroundProperty, bgKey);
            btn.SetResourceReference(Button.ForegroundProperty, fgKey);
            btn.Height = 28;
            btn.Padding = new Thickness(10, 0, 10, 0);
            btn.Margin = new Thickness(0, 0, 6, 0);
            btn.FontWeight = FontWeights.SemiBold;
            btn.Click += handler;
            return btn;
        }

        public void SetStatusText(string message)
        {
            _statusText.Text = message ?? String.Empty;
            Action<string> handler = StatusChanged;
            if (handler != null)
                handler(_statusText.Text);
        }

        internal string GetStatusTextForSelfTest()
        {
            return _statusText.Text;
        }

        public void SetRunState(bool running, string message)
        {
            _stopButton.IsEnabled = running;
            SetStatusText(message);
        }

        public void CommitPendingEdits()
        {
            for (int i = 0; i < _inspectorBody.Children.Count; i++)
            {
                NumericStepper stepper = _inspectorBody.Children[i] as NumericStepper;
                if (stepper != null)
                    stepper.Commit();
            }
        }

        public ManualProgram GetProgram()
        {
            CommitPendingEdits();
            ManualProgram program = new ManualProgram();
            program.Blocks = ReadBlocks(_tree.Items);
            return program;
        }

        public bool ConfirmClose()
        {
            return ConfirmReplace();
        }

        private bool ConfirmReplace()
        {
            if (!_dirty)
                return true;
            MessageBoxResult result = MessageBox.Show(
                Window.GetWindow(this),
                "\u5F53\u524D\u6D41\u7A0B\u6709\u672A\u4FDD\u5B58\u7684\u4FEE\u6539\uFF0C\u662F\u5426\u4FDD\u5B58\uFF1F",
                "\u64CD\u4F5C\u6D41\u7A0B", MessageBoxButton.YesNoCancel, MessageBoxImage.Question);
            if (result == MessageBoxResult.Yes)
                return SaveProgram();
            return result == MessageBoxResult.No;
        }

        private void NewProgram(object sender, RoutedEventArgs e)
        {
            if (!ConfirmReplace())
                return;
            _dragCandidate = null;
            _tree.Items.Clear();
            _currentPath = null;
            SetDirty(false);
            UpdateCounts();
            RenderInspector();
            SetStatusText("\u65B0\u5EFA\u6D41\u7A0B\u5DF2\u5C31\u7EEA\u3002");
        }

        private void OpenProgram(object sender, RoutedEventArgs e)
        {
            if (!ConfirmReplace())
                return;
            OpenFileDialog dialog = new OpenFileDialog();
            dialog.Title = "\u6253\u5F00 JSON \u6D41\u7A0B";
            dialog.Filter = "JSON \u6D41\u7A0B\u6587\u4EF6 (*.json)|*.json|\u6240\u6709\u6587\u4EF6 (*.*)|*.*";
            dialog.Multiselect = false;
            dialog.CheckFileExists = true;
            if (dialog.ShowDialog(Window.GetWindow(this)) != true)
                return;
            try
            {
                ManualProgram program = ManualProgramStore.Load(dialog.FileName);
                LoadProgram(program);
                _currentPath = dialog.FileName;
                SetDirty(false);
                SetStatusText("\u64CD\u4F5C\u6D41\u7A0B\u5DF2\u6253\u5F00\u3002");
            }
            catch (Exception ex)
            {
                MessageBox.Show(Window.GetWindow(this), ex.Message, "\u8BFB\u53D6\u5931\u8D25", MessageBoxButton.OK, MessageBoxImage.Error);
            }
        }

        private bool SaveProgram()
        {
            if (String.IsNullOrEmpty(_currentPath))
                return SaveAsProgram();
            try
            {
                ManualProgramStore.Save(_currentPath, GetProgram());
                SetDirty(false);
                SetStatusText("\u64CD\u4F5C\u6D41\u7A0B\u5DF2\u4FDD\u5B58\u3002");
                return true;
            }
            catch (Exception ex)
            {
                MessageBox.Show(Window.GetWindow(this), ex.Message, "\u4FDD\u5B58\u5931\u8D25", MessageBoxButton.OK, MessageBoxImage.Error);
                return false;
            }
        }

        private bool SaveAsProgram()
        {
            SaveFileDialog dialog = new SaveFileDialog();
            dialog.Title = "\u4FDD\u5B58 JSON \u6D41\u7A0B";
            dialog.Filter = "JSON \u6D41\u7A0B\u6587\u4EF6 (*.json)|*.json|\u6240\u6709\u6587\u4EF6 (*.*)|*.*";
            dialog.DefaultExt = "json";
            dialog.AddExtension = true;
            dialog.OverwritePrompt = true;
            if (!String.IsNullOrEmpty(_currentPath))
            {
                dialog.InitialDirectory = System.IO.Path.GetDirectoryName(_currentPath);
                dialog.FileName = System.IO.Path.GetFileName(_currentPath);
            }
            if (dialog.ShowDialog(Window.GetWindow(this)) != true)
                return false;
            try
            {
                ManualProgramStore.Save(dialog.FileName, GetProgram());
                _currentPath = dialog.FileName;
                SetDirty(false);
                SetStatusText("\u64CD\u4F5C\u6D41\u7A0B\u5DF2\u4FDD\u5B58\u3002");
                return true;
            }
            catch (Exception ex)
            {
                MessageBox.Show(Window.GetWindow(this), ex.Message, "\u4FDD\u5B58\u5931\u8D25", MessageBoxButton.OK, MessageBoxImage.Error);
                return false;
            }
        }

        private void AddBlock(string type)
        {
            ManualBlock block = new ManualBlock { Type = type };
            if (type == ManualBlock.Wait)
                block.Seconds = 1;
            else if (type == ManualBlock.Loop)
                block.MaxIterations = 1;
            else if (type == ManualBlock.Key)
                block.Value = "Enter";
            else
                block.Value = String.Empty;

            TreeViewItem item = CreateItem(block);
            TreeViewItem selected = _tree.SelectedItem as TreeViewItem;
            ItemCollection destination;
            int index;

            if (selected == null)
            {
                destination = _tree.Items;
                index = destination.Count;
            }
            else if (((ManualBlock)selected.Tag).Type == ManualBlock.Loop)
            {
                destination = selected.Items;
                index = destination.Count;
                selected.IsExpanded = true;
            }
            else
            {
                TreeViewItem parent = FindParentItem(_tree.Items, selected);
                destination = parent == null ? _tree.Items : parent.Items;
                index = destination.IndexOf(selected) + 1;
            }

            destination.Insert(index, item);
            item.IsSelected = true;
            item.BringIntoView();
            SetDirty(true);
            UpdateCounts();
        }

        private void DeleteSelectedBlock(object sender, RoutedEventArgs e)
        {
            TreeViewItem selected = _tree.SelectedItem as TreeViewItem;
            if (selected == null)
                return;
            _dragCandidate = null;
            TreeViewItem parent = FindParentItem(_tree.Items, selected);
            ItemCollection container = parent == null ? _tree.Items : parent.Items;
            int idx = container.IndexOf(selected);
            container.Remove(selected);
            if (container.Count > 0)
            {
                TreeViewItem next = container[Math.Min(idx, container.Count - 1)] as TreeViewItem;
                if (next != null)
                    next.IsSelected = true;
            }
            else if (parent != null)
            {
                parent.IsSelected = true;
            }
            SetDirty(true);
            UpdateCounts();
            RenderInspector();
        }

        private void LoadProgram(ManualProgram program)
        {
            _dragCandidate = null;
            _tree.Items.Clear();
            for (int i = 0; i < program.Blocks.Count; i++)
                _tree.Items.Add(CreateItem(program.Blocks[i]));
            UpdateCounts();
            RenderInspector();
        }

        private static List<ManualBlock> ReadBlocks(ItemCollection items)
        {
            List<ManualBlock> blocks = new List<ManualBlock>();
            for (int i = 0; i < items.Count; i++)
            {
                TreeViewItem item = items[i] as TreeViewItem;
                if (item == null)
                    continue;
                ManualBlock source = (ManualBlock)item.Tag;
                ManualBlock copy = new ManualBlock
                {
                    Type = source.Type,
                    Value = source.Value,
                    Seconds = source.Seconds,
                    MaxIterations = source.MaxIterations,
                    MaxDurationSeconds = source.MaxDurationSeconds,
                    Children = ReadBlocks(item.Items)
                };
                blocks.Add(copy);
            }
            return blocks;
        }

        private TreeViewItem CreateItem(ManualBlock block)
        {
            TreeViewItem item = new TreeViewItem();
            item.Tag = block;
            item.Header = BuildBlockCardHeader(block);
            item.IsExpanded = true;
            item.SetResourceReference(ItemsControl.ItemContainerStyleProperty, "FlowTreeItemStyle");
            if (block.Type == ManualBlock.Loop && block.Children != null)
            {
                for (int i = 0; i < block.Children.Count; i++)
                    item.Items.Add(CreateItem(block.Children[i]));
            }
            return item;
        }

        private static UIElement BuildBlockCardHeader(ManualBlock block)
        {
            string accentKey;
            string softKey;
            string typeLabel;
            string summary;

            if (block.Type == ManualBlock.Text)
            {
                accentKey = "BlockTextAccent";
                softKey = "BlockTextSoft";
                typeLabel = "\u6587\u672C";
                string val = (block.Value ?? String.Empty).Replace("\r", " ").Replace("\n", " ");
                if (val.Length > 34)
                    val = val.Substring(0, 34) + "\u2026";
                summary = val.Length == 0 ? "\uFF08\u7A7A\u6587\u672C\uFF09" : val;
            }
            else if (block.Type == ManualBlock.Key)
            {
                accentKey = "BlockKeyAccent";
                softKey = "BlockKeySoft";
                typeLabel = "\u6309\u952E";
                summary = String.IsNullOrEmpty(block.Value) ? "\uFF08\u672A\u8BBE\u7F6E\uFF09" : block.Value;
            }
            else if (block.Type == ManualBlock.Wait)
            {
                accentKey = "BlockWaitAccent";
                softKey = "BlockWaitSoft";
                typeLabel = "\u7B49\u5F85";
                summary = block.Seconds.ToString("0.##", CultureInfo.CurrentCulture) + " \u79D2";
            }
            else
            {
                accentKey = "BlockLoopAccent";
                softKey = "BlockLoopSoft";
                typeLabel = "\u5FAA\u73AF";
                string count = block.MaxIterations == 0 ? "\u4E0D\u9650\u6B21\u6570" : block.MaxIterations.ToString(CultureInfo.CurrentCulture) + " \u6B21";
                string dur = block.MaxDurationSeconds == 0 ? "\u4E0D\u9650\u65F6\u957F" : "\u6700\u957F " + block.MaxDurationSeconds.ToString("0.##", CultureInfo.CurrentCulture) + " \u79D2";
                summary = count + "  \u00B7  " + dur;
            }

            Grid grid = new Grid();
            grid.Height = 36;
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(4) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            Border leftBar = new Border();
            leftBar.CornerRadius = new CornerRadius(3, 0, 0, 3);
            leftBar.Margin = new Thickness(0, 4, 0, 4);
            leftBar.SetResourceReference(Border.BackgroundProperty, accentKey);

            Border pill = new Border();
            pill.CornerRadius = new CornerRadius(5);
            pill.Padding = new Thickness(7, 2, 7, 2);
            pill.Margin = new Thickness(9, 0, 9, 0);
            pill.VerticalAlignment = VerticalAlignment.Center;
            pill.SetResourceReference(Border.BackgroundProperty, softKey);

            TextBlock pillText = new TextBlock { Text = typeLabel, FontSize = 11, FontWeight = FontWeights.SemiBold };
            pillText.SetResourceReference(TextBlock.ForegroundProperty, accentKey);
            pill.Child = pillText;

            TextBlock summaryText = new TextBlock();
            summaryText.Text = summary;
            summaryText.FontSize = 12.5;
            summaryText.VerticalAlignment = VerticalAlignment.Center;
            summaryText.TextTrimming = TextTrimming.CharacterEllipsis;
            summaryText.Margin = new Thickness(0, 0, 10, 0);
            if (block.Type == ManualBlock.Key)
            {
                summaryText.FontFamily = new FontFamily("Cascadia Mono, Consolas, Segoe UI");
                summaryText.FontWeight = FontWeights.SemiBold;
            }
            summaryText.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");

            Grid.SetColumn(leftBar, 0);
            Grid.SetColumn(pill, 1);
            Grid.SetColumn(summaryText, 2);
            grid.Children.Add(leftBar);
            grid.Children.Add(pill);
            grid.Children.Add(summaryText);
            return grid;
        }

        private void UpdateItemVisual(TreeViewItem item, ManualBlock block)
        {
            item.Header = BuildBlockCardHeader(block);
        }

        private void RenderInspector()
        {
            _inspectorBody.Children.Clear();
            TreeViewItem selected = _tree.SelectedItem as TreeViewItem;
            if (selected == null)
            {
                _inspectorTitle.Text = "\u5C5E\u6027\u68C0\u67E5\u5668";
                TextBlock empty = new TextBlock();
                empty.Text = "\u5728\u5DE6\u4FA7\u9009\u4E2D\u4E00\u4E2A\u79EF\u6728\u5373\u53EF\u7F16\u8F91\u5176\u53C2\u6570\u3002";
                empty.FontSize = 12.5;
                empty.TextWrapping = TextWrapping.Wrap;
                empty.Margin = new Thickness(0, 8, 0, 0);
                empty.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
                _inspectorBody.Children.Add(empty);
                return;
            }

            ManualBlock block = (ManualBlock)selected.Tag;
            _loadingInspector = true;
            try
            {
                if (block.Type == ManualBlock.Text || block.Type == ManualBlock.Key)
                {
                    _inspectorTitle.Text = block.Type == ManualBlock.Text ? "\u6587\u672C\u8F93\u5165\u79EF\u6728" : "\u6309\u952E\u7EC4\u5408\u79EF\u6728";
                    AddFieldLabel("\u8F93\u5165\u6A21\u5F0F");

                    Border segTrack = new Border();
                    segTrack.CornerRadius = new CornerRadius(8);
                    segTrack.Padding = new Thickness(3);
                    segTrack.Margin = new Thickness(0, 0, 0, 14);
                    segTrack.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
                    Grid segGrid = new Grid();
                    segGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    segGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

                    Button textModeBtn = CreateSegmentChoice("\u6587\u672C", block.Type == ManualBlock.Text);
                    Button keyModeBtn = CreateSegmentChoice("\u6309\u952E / \u7EC4\u5408\u952E", block.Type == ManualBlock.Key);
                    textModeBtn.Click += delegate
                    {
                        if (_loadingInspector || block.Type == ManualBlock.Text) return;
                        block.Type = ManualBlock.Text;
                        UpdateItemVisual(selected, block);
                        SetDirty(true);
                        RenderInspector();
                    };
                    keyModeBtn.Click += delegate
                    {
                        if (_loadingInspector || block.Type == ManualBlock.Key) return;
                        block.Type = ManualBlock.Key;
                        UpdateItemVisual(selected, block);
                        SetDirty(true);
                        RenderInspector();
                    };
                    Grid.SetColumn(textModeBtn, 0);
                    Grid.SetColumn(keyModeBtn, 1);
                    segGrid.Children.Add(textModeBtn);
                    segGrid.Children.Add(keyModeBtn);
                    segTrack.Child = segGrid;
                    _inspectorBody.Children.Add(segTrack);

                    if (block.Type == ManualBlock.Key)
                    {
                        AddFieldLabel("\u5F55\u5236\u6309\u952E\u6216\u7EC4\u5408\u952E");
                        WpfKeyCaptureBox capture = new WpfKeyCaptureBox();
                        capture.Text = block.Value ?? String.Empty;
                        capture.TextChanged += delegate
                        {
                            if (_loadingInspector) return;
                            block.Value = capture.Text;
                            UpdateItemVisual(selected, block);
                            SetDirty(true);
                        };
                        _inspectorBody.Children.Add(capture);
                        AddHint("\u70B9\u51FB\u4E0A\u65B9\u952E\u5E3D\u6846\u540E\u76F4\u63A5\u6309\u4E0B\u5B9E\u9645\u6309\u952E\uFF08\u5982 PageUp\u3001Ctrl+PageUp\u3001Tab\u3001Enter\uFF09\u3002");
                    }
                    else
                    {
                        AddFieldLabel("\u8F93\u5165\u6587\u672C\u5185\u5BB9");
                        TextBox box = new TextBox();
                        box.AcceptsReturn = true;
                        box.AcceptsTab = true;
                        box.TextWrapping = TextWrapping.Wrap;
                        box.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
                        box.Height = 148;
                        box.Padding = new Thickness(10, 8, 10, 8);
                        box.FontSize = 12.5;
                        box.BorderThickness = new Thickness(1);
                        box.SetResourceReference(TextBox.BackgroundProperty, "BgEditor");
                        box.SetResourceReference(TextBox.ForegroundProperty, "TextPrimary");
                        box.SetResourceReference(TextBox.BorderBrushProperty, "BorderSubtle");
                        box.SetResourceReference(TextBox.CaretBrushProperty, "AccentBrush");
                        box.MaxLength = 100000;
                        box.Text = block.Value ?? String.Empty;
                        box.TextChanged += delegate
                        {
                            if (_loadingInspector) return;
                            block.Value = box.Text;
                            UpdateItemVisual(selected, block);
                            SetDirty(true);
                        };
                        _inspectorBody.Children.Add(box);
                        AddHint("\u6587\u672C\u5C06\u6309\u539F\u6837\u8F93\u5165\uFF0C\u6362\u884C\u4F1A\u6A21\u62DF\u4E3A Enter\uFF0C\u5236\u8868\u7B26\u6A21\u62DF\u4E3A Tab\u3002");
                    }
                }
                else if (block.Type == ManualBlock.Wait)
                {
                    _inspectorTitle.Text = "\u7B49\u5F85\u79EF\u6728";
                    AddFieldLabel("\u7B49\u5F85\u65F6\u957F\uFF08\u79D2\uFF0C0.01 \u2013 3600\uFF09");
                    NumericStepper seconds = new NumericStepper();
                    seconds.DecimalPlaces = 2;
                    seconds.Minimum = 0.01M;
                    seconds.Maximum = 3600M;
                    seconds.Increment = 0.1M;
                    seconds.Width = 156;
                    seconds.HorizontalAlignment = HorizontalAlignment.Left;
                    seconds.Value = (decimal)block.Seconds;
                    seconds.ValueChanged += delegate
                    {
                        if (_loadingInspector) return;
                        block.Seconds = (double)seconds.Value;
                        UpdateItemVisual(selected, block);
                        SetDirty(true);
                    };
                    _inspectorBody.Children.Add(seconds);

                    StackPanel presets = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
                    decimal[] waitPresets = new decimal[] { 0.2M, 0.5M, 1.0M, 3.0M };
                    for (int i = 0; i < waitPresets.Length; i++)
                    {
                        decimal p = waitPresets[i];
                        Button chip = new Button();
                        chip.Content = p.ToString("0.#", CultureInfo.InvariantCulture) + "s";
                        chip.SetResourceReference(Button.StyleProperty, "PresetChipButton");
                        chip.Margin = new Thickness(0, 0, 6, 0);
                        chip.Click += delegate { seconds.Value = p; };
                        presets.Children.Add(chip);
                    }
                    _inspectorBody.Children.Add(presets);
                }
                else
                {
                    _inspectorTitle.Text = "\u5FAA\u73AF\u79EF\u6728";
                    AddFieldLabel("\u5FAA\u73AF\u6B21\u6570\u4E0A\u9650\uFF080 \u8868\u793A\u4E0D\u9650\uFF09");
                    NumericStepper iterations = new NumericStepper();
                    iterations.Minimum = 0;
                    iterations.Maximum = 1000000;
                    iterations.Increment = 1;
                    iterations.Width = 156;
                    iterations.HorizontalAlignment = HorizontalAlignment.Left;
                    iterations.Value = block.MaxIterations;
                    iterations.ValueChanged += delegate
                    {
                        if (_loadingInspector) return;
                        block.MaxIterations = (int)iterations.Value;
                        UpdateItemVisual(selected, block);
                        SetDirty(true);
                    };
                    _inspectorBody.Children.Add(iterations);

                    AddFieldLabel("\u6700\u957F\u8FD0\u884C\u65F6\u95F4\uFF08\u79D2\uFF0C0 \u8868\u793A\u4E0D\u9650\uFF09", 14);
                    NumericStepper duration = new NumericStepper();
                    duration.DecimalPlaces = 2;
                    duration.Minimum = 0;
                    duration.Maximum = 86400;
                    duration.Increment = 1;
                    duration.Width = 156;
                    duration.HorizontalAlignment = HorizontalAlignment.Left;
                    duration.Value = (decimal)block.MaxDurationSeconds;
                    duration.ValueChanged += delegate
                    {
                        if (_loadingInspector) return;
                        block.MaxDurationSeconds = (double)duration.Value;
                        UpdateItemVisual(selected, block);
                        SetDirty(true);
                    };
                    _inspectorBody.Children.Add(duration);
                    AddHint("\u6B21\u6570\u6216\u65F6\u957F\u81F3\u5C11\u8BBE\u7F6E\u4E00\u9879\uFF1B\u4EFB\u4E00\u4E0A\u9650\u5148\u5230\u8FBE\u65F6\u81EA\u52A8\u9000\u51FA\u5FAA\u73AF\u3002");
                }
            }
            finally
            {
                _loadingInspector = false;
            }
        }

        private static Button CreateSegmentChoice(string text, bool active)
        {
            Button btn = new Button();
            btn.Content = text;
            btn.Height = 28;
            btn.FontSize = 12;
            btn.FontWeight = active ? FontWeights.SemiBold : FontWeights.Medium;
            btn.SetResourceReference(Button.StyleProperty, active ? "SecondaryButton" : "GhostButton");
            if (active)
                btn.SetResourceReference(Button.ForegroundProperty, "AccentTextBrush");
            return btn;
        }

        private void AddFieldLabel(string text, double topMargin = 0)
        {
            TextBlock label = new TextBlock();
            label.Text = text;
            label.FontSize = 12;
            label.FontWeight = FontWeights.SemiBold;
            label.Margin = new Thickness(0, topMargin, 0, 6);
            label.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
            _inspectorBody.Children.Add(label);
        }

        private void AddHint(string text)
        {
            TextBlock hint = new TextBlock();
            hint.Text = text;
            hint.FontSize = 11.5;
            hint.TextWrapping = TextWrapping.Wrap;
            hint.Margin = new Thickness(0, 8, 0, 0);
            hint.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            _inspectorBody.Children.Add(hint);
        }

        private void SetDirty(bool dirty)
        {
            _dirty = dirty;
            _dirtyDot.Visibility = dirty ? Visibility.Visible : Visibility.Collapsed;
            _fileBadgeText.Text = String.IsNullOrEmpty(_currentPath)
                ? "\u672A\u547D\u540D\u6D41\u7A0B"
                : System.IO.Path.GetFileName(_currentPath);
        }

        private void UpdateCounts()
        {
            int count = CountItems(_tree.Items);
            _countBadge.Text = count + " \u4E2A\u6B65\u9AA4";
            _emptyState.Visibility = count == 0 ? Visibility.Visible : Visibility.Collapsed;
        }

        private static int CountItems(ItemCollection items)
        {
            int total = 0;
            for (int i = 0; i < items.Count; i++)
            {
                TreeViewItem item = items[i] as TreeViewItem;
                if (item != null)
                    total += 1 + CountItems(item.Items);
            }
            return total;
        }

        private void TreePreviewMouseDown(object sender, MouseButtonEventArgs e)
        {
            DependencyObject origin = e.OriginalSource as DependencyObject;
            if (FindVisualParent<ToggleButton>(origin) != null)
            {
                _dragCandidate = null;
                return;
            }
            _dragStartPoint = e.GetPosition(null);
            _dragCandidate = FindVisualParent<TreeViewItem>(origin);
        }

        private void TreePreviewMouseMove(object sender, MouseEventArgs e)
        {
            if (e.LeftButton != MouseButtonState.Pressed || _dragCandidate == null)
                return;
            Vector diff = _dragStartPoint - e.GetPosition(null);
            if (Math.Abs(diff.X) > SystemParameters.MinimumHorizontalDragDistance ||
                Math.Abs(diff.Y) > SystemParameters.MinimumVerticalDragDistance)
            {
                TreeViewItem source = _dragCandidate;
                _dragCandidate = null;
                if (FindParentItem(_tree.Items, source) != null || _tree.Items.Contains(source))
                    DragDrop.DoDragDrop(_tree, source, DragDropEffects.Move);
            }
        }

        private void TreeDragOver(object sender, DragEventArgs e)
        {
            TreeViewItem source = e.Data.GetData(typeof(TreeViewItem)) as TreeViewItem;
            TreeViewItem target = FindVisualParent<TreeViewItem>(e.OriginalSource as DependencyObject);
            bool attached = source != null && (FindParentItem(_tree.Items, source) != null || _tree.Items.Contains(source));
            bool valid = attached && (target == null || (target != source && !IsDescendant(source, target)));
            e.Effects = valid ? DragDropEffects.Move : DragDropEffects.None;
            e.Handled = true;
        }

        private void TreeDrop(object sender, DragEventArgs e)
        {
            TreeViewItem source = e.Data.GetData(typeof(TreeViewItem)) as TreeViewItem;
            TreeViewItem target = FindVisualParent<TreeViewItem>(e.OriginalSource as DependencyObject);
            MoveTreeItem(source, target);
            e.Handled = true;
        }

        internal bool MoveTreeItem(TreeViewItem source, TreeViewItem target)
        {
            if (source == null || target == source || (target != null && IsDescendant(source, target)))
                return false;

            TreeViewItem oldParent = FindParentItem(_tree.Items, source);
            bool isTopLevel = oldParent == null && _tree.Items.Contains(source);
            if (oldParent == null && !isTopLevel)
                return false;
            ItemCollection oldContainer = oldParent == null ? _tree.Items : oldParent.Items;
            int oldIndex = oldContainer.IndexOf(source);

            ItemCollection destination;
            bool append;
            if (target == null)
            {
                destination = _tree.Items;
                append = true;
            }
            else if (((ManualBlock)target.Tag).Type == ManualBlock.Loop)
            {
                destination = target.Items;
                append = true;
                target.IsExpanded = true;
            }
            else
            {
                TreeViewItem targetParent = FindParentItem(_tree.Items, target);
                destination = targetParent == null ? _tree.Items : targetParent.Items;
                append = false;
            }

            int projectedIndex;
            if (oldContainer == destination)
            {
                int rawTarget = append ? destination.Count - 1 : destination.IndexOf(target);
                projectedIndex = append ? destination.Count - 1 : (oldIndex < rawTarget ? rawTarget : rawTarget + 1);
                if (projectedIndex == oldIndex)
                    return false;
            }

            oldContainer.Remove(source);
            int index = append ? destination.Count : destination.IndexOf(target) + 1;
            destination.Insert(index, source);
            source.IsSelected = true;
            SetDirty(true);
            return true;
        }

        private static bool IsDescendant(TreeViewItem ancestor, TreeViewItem candidate)
        {
            for (int i = 0; i < ancestor.Items.Count; i++)
            {
                TreeViewItem child = ancestor.Items[i] as TreeViewItem;
                if (child == candidate || (child != null && IsDescendant(child, candidate)))
                    return true;
            }
            return false;
        }

        private static TreeViewItem FindParentItem(ItemCollection items, TreeViewItem target)
        {
            for (int i = 0; i < items.Count; i++)
            {
                TreeViewItem item = items[i] as TreeViewItem;
                if (item == null)
                    continue;
                if (item.Items.Contains(target))
                    return item;
                TreeViewItem deeper = FindParentItem(item.Items, target);
                if (deeper != null)
                    return deeper;
            }
            return null;
        }

        private static T FindVisualParent<T>(DependencyObject current) where T : DependencyObject
        {
            while (current != null)
            {
                if (current is T)
                    return (T)current;
                if (current is Visual || current is System.Windows.Media.Media3D.Visual3D)
                    current = VisualTreeHelper.GetParent(current);
                else
                    current = LogicalTreeHelper.GetParent(current);
            }
            return null;
        }

        internal void RunCaptureIntegrationSelfTest()
        {
            AddBlock(ManualBlock.Key);
            WpfKeyCaptureBox capture = null;
            for (int i = 0; i < _inspectorBody.Children.Count; i++)
            {
                if (_inspectorBody.Children[i] is WpfKeyCaptureBox)
                    capture = (WpfKeyCaptureBox)_inspectorBody.Children[i];
            }
            if (capture == null)
                throw new InvalidOperationException("Key block inspector did not render WpfKeyCaptureBox.");
            _dirty = false;
            if (!capture.CaptureWpfKey(Key.PageUp, ModifierKeys.None))
                throw new InvalidOperationException("PageUp capture failed inside ManualFlowView.");
            ManualProgram program = GetProgram();
            if (capture.Text != "PageUp" || program.Blocks[0].Type != ManualBlock.Key ||
                program.Blocks[0].Value != "PageUp" || !_dirty)
                throw new InvalidOperationException("Captured PageUp was not persisted to ManualBlock.");

            string path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "SimulateKeyboardInput-wpf-capture-" + Guid.NewGuid().ToString("N") + ".json");
            try
            {
                ManualProgramStore.Save(path, program);
                LoadProgram(ManualProgramStore.Load(path));
                if (GetProgram().Blocks[0].Value != "PageUp")
                    throw new InvalidOperationException("Captured key chord did not survive JSON reload.");
            }
            finally
            {
                if (File.Exists(path))
                    File.Delete(path);
            }
            _tree.Items.Clear();
            SetDirty(false);
            UpdateCounts();

            // Drag-and-drop safety: detached/deleted node must not resurrect, and cycle drop must be rejected.
            AddBlock(ManualBlock.Loop);
            TreeViewItem loopItem = (TreeViewItem)_tree.Items[0];
            AddBlock(ManualBlock.Wait);
            TreeViewItem childWait = (TreeViewItem)loopItem.Items[0];
            if (MoveTreeItem(loopItem, childWait))
                throw new InvalidOperationException("Dropping a loop onto its own child must be rejected.");
            TreeViewItem detached = new TreeViewItem { Tag = new ManualBlock { Type = ManualBlock.Wait, Seconds = 1 } };
            if (MoveTreeItem(detached, null))
                throw new InvalidOperationException("Dropping a detached/deleted TreeViewItem must be rejected.");
            _tree.Items.Clear();
            SetDirty(false);
            UpdateCounts();
        }
    }

    public sealed class MainWindow : Window
    {
        private const int HotkeyId = 0x534B;
        private const int WmHotkey = 0x0312;
        private const int WmGetMinMaxInfo = 0x0024;
        private const uint MonitorDefaultToNearest = 0x00000002;
        private const uint ModNoRepeat = 0x4000;
        private const int VkControl = 0x11;
        private const int VkMenu = 0x12;
        private const int VkShift = 0x10;

        [StructLayout(LayoutKind.Sequential)]
        private struct Win32Point { public int X; public int Y; }

        [StructLayout(LayoutKind.Sequential)]
        private struct Win32Rect { public int Left; public int Top; public int Right; public int Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        private struct MinMaxInfo
        {
            public Win32Point Reserved;
            public Win32Point MaxSize;
            public Win32Point MaxPosition;
            public Win32Point MinTrackSize;
            public Win32Point MaxTrackSize;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        private struct MonitorInfo
        {
            public int Size;
            public Win32Rect Monitor;
            public Win32Rect Work;
            public uint Flags;
        }

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MonitorInfo lpmi);

        private readonly Border _windowFrame;
        private readonly Button _navTextBtn;
        private readonly Button _navClipboardBtn;
        private readonly Button _navManualBtn;
        private readonly Ellipse _hotkeyDot;
        private readonly StackPanel _hotkeyCapsPanel;
        private readonly Button _hotkeyCapsule;
        private readonly Button _themeBtn;
        private readonly Button _maxBtn;

        private readonly Grid _textView;
        private readonly Grid _clipboardView;
        private readonly ManualFlowView _manualView;

        // Text Studio controls
        private readonly StackPanel _fileEmptyBar;
        private readonly Border _fileLoadedChip;
        private readonly TextBlock _fileNameLabel;
        private readonly TextBlock _fileSizeLabel;
        private readonly TextBlock _textStatsLabel;
        private readonly Border _textReadyBadge;
        private readonly TextBlock _textReadyBadgeText;
        private readonly TextBox _textInput;
        private readonly TextBlock _textPlaceholder;
        private readonly Border _dropOverlay;
        private readonly Button _textModeFastBtn;
        private readonly Button _textModePacedBtn;
        private readonly StackPanel _textIntervalGroup;
        private readonly NumericStepper _textIntervalStepper;

        // Clipboard Live controls
        private readonly Border _clipBadge;
        private readonly TextBlock _clipBadgeText;
        private readonly TextBox _clipPreview;
        private readonly TextBlock _clipEmptyOverlay;
        private readonly Button _clipModeFastBtn;
        private readonly Button _clipModePacedBtn;
        private readonly StackPanel _clipIntervalGroup;
        private readonly NumericStepper _clipIntervalStepper;

        // Bottom Status Bar
        private readonly Ellipse _bottomStatusDot;
        private readonly TextBlock _bottomStatusText;
        private readonly TextBlock _bottomHotkeyHint;

        private int _activeTab = 0; // 0=Text, 1=Clipboard, 2=Manual
        private bool _textIntervalEnabled = false;
        private bool _clipIntervalEnabled = false;
        private string _fileStatus = "\u7B49\u5F85\u8F93\u5165\u6587\u672C\u6216\u9009\u62E9\u6587\u4EF6";
        private string _clipboardStatus = "\u526A\u8D34\u677F\u5DF2\u5C31\u7EEA\uFF0C\u8BF7\u5148\u590D\u5236\u6587\u672C\u540E\u518D\u6309\u5FEB\u6377\u952E\u3002";
        private string _manualStatus = "\u62D6\u52A8\u79EF\u6728\u53EF\u8C03\u6574\u987A\u5E8F\uFF0C\u653E\u5230\u5FAA\u73AF\u79EF\u6728\u4E0A\u53EF\u52A0\u5165\u5FAA\u73AF\u4F53\u3002";

        private Func<string> _clipboardReader = ReadWpfClipboardText;

        private static string ReadWpfClipboardText()
        {
            ExternalException lastError = null;
            for (int attempt = 0; attempt < 5; attempt++)
            {
                try
                {
                    if (Clipboard.ContainsText(TextDataFormat.UnicodeText))
                        return Clipboard.GetText(TextDataFormat.UnicodeText);
                    if (Clipboard.ContainsText())
                        return Clipboard.GetText();
                    return String.Empty;
                }
                catch (ExternalException ex)
                {
                    lastError = ex;
                    Thread.Sleep(20);
                }
            }
            throw new IOException("\u526A\u8D34\u677F\u5F53\u524D\u88AB\u5176\u4ED6\u7A0B\u5E8F\u5360\u7528\uFF0C\u8BF7\u7A0D\u540E\u91CD\u8BD5\u3002", lastError);
        }
        private string _selectedPath;
        private ShortcutConfiguration _shortcut;
        private HwndSource _hwndSource;
        private bool _hotkeyRegistered;
        private bool _isSending;
        private bool _manualRunning;
        private volatile bool _cancelSending;

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool RegisterHotKey(IntPtr windowHandle, int id, uint modifiers, uint virtualKey);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool UnregisterHotKey(IntPtr windowHandle, int id);

        [DllImport("user32.dll")]
        private static extern short GetAsyncKeyState(int virtualKey);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        public MainWindow()
        {
            _shortcut = ShortcutConfiguration.Load();
            Title = "KeyFlow \u00B7 \u952E\u76D8\u8F93\u5165\u52A9\u624B";
            Width = 1040;
            Height = 680;
            MinWidth = 860;
            MinHeight = 540;
            WindowStyle = WindowStyle.None;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            FontFamily = new FontFamily("Segoe UI Variable Text, Microsoft YaHei UI, Segoe UI");
            TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
            UseLayoutRounding = true;
            SnapsToDevicePixels = true;
            InputMethod.SetIsInputMethodEnabled(this, false);

            WindowChrome chrome = new WindowChrome();
            chrome.CaptionHeight = 54;
            chrome.CornerRadius = new CornerRadius(0);
            chrome.GlassFrameThickness = new Thickness(0);
            chrome.ResizeBorderThickness = new Thickness(6);
            WindowChrome.SetWindowChrome(this, chrome);

            ThemeManager.ApplyToWindow(this);
            SetResourceReference(BackgroundProperty, "BgCanvas");

            _windowFrame = new Border();
            _windowFrame.BorderThickness = new Thickness(1);
            _windowFrame.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            _windowFrame.SetResourceReference(Border.BackgroundProperty, "BgCanvas");

            Grid rootGrid = new Grid();
            rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(54) });
            rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(32) });

            // ========== 1. UNIFIED TOP COMMAND HEADER ==========
            Border headerBar = new Border();
            headerBar.BorderThickness = new Thickness(0, 0, 0, 1);
            headerBar.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            headerBar.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            headerBar.Padding = new Thickness(16, 0, 10, 0);

            Grid headerGrid = new Grid();
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            headerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            // Left: Minimalist Brand Mark
            StackPanel brandPanel = new StackPanel();
            brandPanel.Orientation = Orientation.Horizontal;
            brandPanel.VerticalAlignment = VerticalAlignment.Center;

            Border logoBox = new Border();
            logoBox.Width = 28;
            logoBox.Height = 28;
            logoBox.CornerRadius = new CornerRadius(7);
            logoBox.SetResourceReference(Border.BackgroundProperty, "AccentBrush");
            System.Windows.Shapes.Path logoGlyph = new System.Windows.Shapes.Path();
            logoGlyph.Data = Geometry.Parse("M 6 6 H 11 V 11 H 6 Z M 13 6 H 18 V 11 H 13 Z M 6 13 H 18 V 17 H 6 Z");
            logoGlyph.Fill = Brushes.White;
            logoGlyph.HorizontalAlignment = HorizontalAlignment.Center;
            logoGlyph.VerticalAlignment = VerticalAlignment.Center;
            logoBox.Child = logoGlyph;

            TextBlock brandTitle = new TextBlock();
            brandTitle.Text = "KeyFlow";
            brandTitle.FontSize = 14;
            brandTitle.FontWeight = FontWeights.Bold;
            brandTitle.VerticalAlignment = VerticalAlignment.Center;
            brandTitle.Margin = new Thickness(9, 0, 0, 0);
            brandTitle.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");

            brandPanel.Children.Add(logoBox);
            brandPanel.Children.Add(brandTitle);

            // Center: Floating Segmented Pill Navigation
            Border navTrack = new Border();
            navTrack.CornerRadius = new CornerRadius(9);
            navTrack.Padding = new Thickness(3);
            navTrack.HorizontalAlignment = HorizontalAlignment.Center;
            navTrack.VerticalAlignment = VerticalAlignment.Center;
            navTrack.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            WindowChrome.SetIsHitTestVisibleInChrome(navTrack, true);

            StackPanel navRow = new StackPanel { Orientation = Orientation.Horizontal };
            _navTextBtn = CreateNavPill("\u6587\u672C\u8F93\u5165", 0);
            _navClipboardBtn = CreateNavPill("\u526A\u8D34\u677F", 1);
            _navManualBtn = CreateNavPill("\u6D41\u7A0B\u7F16\u6392", 2);
            navRow.Children.Add(_navTextBtn);
            navRow.Children.Add(_navClipboardBtn);
            navRow.Children.Add(_navManualBtn);
            navTrack.Child = navRow;

            // Right: Global Hotkey Capsule + Theme Toggle + Window Controls
            StackPanel rightControls = new StackPanel();
            rightControls.Orientation = Orientation.Horizontal;
            rightControls.HorizontalAlignment = HorizontalAlignment.Right;
            rightControls.VerticalAlignment = VerticalAlignment.Center;
            WindowChrome.SetIsHitTestVisibleInChrome(rightControls, true);

            _hotkeyCapsule = new Button();
            _hotkeyCapsule.SetResourceReference(Button.StyleProperty, "SecondaryButton");
            _hotkeyCapsule.Height = 30;
            _hotkeyCapsule.Padding = new Thickness(9, 0, 9, 0);
            _hotkeyCapsule.Margin = new Thickness(0, 0, 8, 0);
            _hotkeyCapsule.ToolTip = "\u70B9\u51FB\u4FEE\u6539\u5168\u5C40\u89E6\u53D1\u5FEB\u6377\u952E";
            _hotkeyCapsule.Click += ChangeShortcut;

            StackPanel capsuleInner = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _hotkeyDot = new Ellipse { Width = 7, Height = 7, Margin = new Thickness(0, 0, 7, 0) };
            _hotkeyDot.SetResourceReference(Shape.FillProperty, "SuccessBrush");
            _hotkeyCapsPanel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            capsuleInner.Children.Add(_hotkeyDot);
            capsuleInner.Children.Add(_hotkeyCapsPanel);
            _hotkeyCapsule.Content = capsuleInner;
            RenderHeaderHotkeyCaps();

            _themeBtn = new Button();
            _themeBtn.SetResourceReference(Button.StyleProperty, "WindowControlButton");
            _themeBtn.Width = 32;
            _themeBtn.Height = 30;
            _themeBtn.Margin = new Thickness(0, 0, 6, 0);
            _themeBtn.ToolTip = "\u5207\u6362\u6DF1\u8272 / \u6D45\u8272\u4E3B\u9898";
            _themeBtn.Click += delegate { ToggleTheme(true); };
            UpdateThemeIcon();

            Border winSep = new Border { Width = 1, Height = 16, Margin = new Thickness(2, 0, 6, 0) };
            winSep.SetResourceReference(Border.BackgroundProperty, "BorderSubtle");

            Button minBtn = new Button { Content = "\u2212" };
            minBtn.SetResourceReference(Button.StyleProperty, "WindowControlButton");
            minBtn.Click += delegate { WindowState = WindowState.Minimized; };

            _maxBtn = new Button { Content = "\u25A1" };
            _maxBtn.SetResourceReference(Button.StyleProperty, "WindowControlButton");
            _maxBtn.Click += delegate { ToggleMaximize(); };

            Button closeBtn = new Button { Content = "\u00D7" };
            closeBtn.SetResourceReference(Button.StyleProperty, "WindowCloseButton");
            closeBtn.Click += delegate { Close(); };

            rightControls.Children.Add(_hotkeyCapsule);
            rightControls.Children.Add(_themeBtn);
            rightControls.Children.Add(winSep);
            rightControls.Children.Add(minBtn);
            rightControls.Children.Add(_maxBtn);
            rightControls.Children.Add(closeBtn);

            Grid.SetColumn(brandPanel, 0);
            Grid.SetColumn(navTrack, 1);
            Grid.SetColumn(rightControls, 2);
            headerGrid.Children.Add(brandPanel);
            headerGrid.Children.Add(navTrack);
            headerGrid.Children.Add(rightControls);
            headerBar.Child = headerGrid;

            // ========== 2. MAIN WORKSPACE CANVAS ==========
            Grid contentHost = new Grid();
            contentHost.Margin = new Thickness(18, 16, 18, 12);

            // --- VIEW 0: TEXT STUDIO ---
            _textView = new Grid();
            _textView.AllowDrop = true;
            _textView.DragEnter += FileDragEnter;
            _textView.DragOver += FileDragEnter;
            _textView.DragLeave += FileDragLeave;
            _textView.Drop += FileDragDrop;

            Border textCard = new Border();
            textCard.CornerRadius = new CornerRadius(12);
            textCard.BorderThickness = new Thickness(1);
            textCard.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            textCard.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");

            Grid textCardLayout = new Grid();
            textCardLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(48) });
            textCardLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            textCardLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(52) });

            // Top slim action strip
            Border textTopStrip = new Border();
            textTopStrip.BorderThickness = new Thickness(0, 0, 0, 1);
            textTopStrip.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            textTopStrip.Padding = new Thickness(14, 0, 14, 0);

            Grid textTopGrid = new Grid();
            textTopGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            textTopGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            Grid fileLeftHost = new Grid { VerticalAlignment = VerticalAlignment.Center };
            _fileEmptyBar = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            Button importBtn = new Button();
            importBtn.Content = "\u5BFC\u5165\u6587\u672C\u6587\u4EF6";
            importBtn.SetResourceReference(Button.StyleProperty, "SecondaryButton");
            importBtn.Height = 28;
            importBtn.Click += BrowseForFile;
            TextBlock dropHintInline = new TextBlock();
            dropHintInline.Text = "\u6216\u5C06\u5355\u4E2A\u6587\u4EF6\u62D6\u5165\u7F16\u8F91\u533A\uFF08\u7F16\u8F91\u4E0D\u4F1A\u4FEE\u6539\u539F\u6587\u4EF6\uFF09";
            dropHintInline.FontSize = 11.5;
            dropHintInline.VerticalAlignment = VerticalAlignment.Center;
            dropHintInline.Margin = new Thickness(10, 0, 0, 0);
            dropHintInline.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            _fileEmptyBar.Children.Add(importBtn);
            _fileEmptyBar.Children.Add(dropHintInline);

            _fileLoadedChip = new Border();
            _fileLoadedChip.CornerRadius = new CornerRadius(7);
            _fileLoadedChip.Padding = new Thickness(10, 4, 6, 4);
            _fileLoadedChip.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            _fileLoadedChip.HorizontalAlignment = HorizontalAlignment.Left;
            _fileLoadedChip.Visibility = Visibility.Collapsed;
            StackPanel chipRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _fileNameLabel = new TextBlock { FontSize = 12, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, MaxWidth = 260, TextTrimming = TextTrimming.CharacterEllipsis };
            _fileNameLabel.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
            _fileSizeLabel = new TextBlock { FontSize = 11, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 10, 0) };
            _fileSizeLabel.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            Button replaceBtn = new Button { Content = "\u66F4\u6362", Height = 22, Padding = new Thickness(7, 0, 7, 0), FontSize = 11 };
            replaceBtn.SetResourceReference(Button.StyleProperty, "GhostButton");
            replaceBtn.Click += BrowseForFile;
            Button clearBtn = new Button { Content = "\u6E05\u9664", Height = 22, Padding = new Thickness(7, 0, 7, 0), FontSize = 11 };
            clearBtn.SetResourceReference(Button.StyleProperty, "DangerGhostButton");
            clearBtn.Click += delegate { ClearFile(); };
            chipRow.Children.Add(_fileNameLabel);
            chipRow.Children.Add(_fileSizeLabel);
            chipRow.Children.Add(replaceBtn);
            chipRow.Children.Add(clearBtn);
            _fileLoadedChip.Child = chipRow;

            fileLeftHost.Children.Add(_fileEmptyBar);
            fileLeftHost.Children.Add(_fileLoadedChip);

            StackPanel textRightStats = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _textStatsLabel = new TextBlock { Text = "0 \u5B57\u7B26 \u00B7 0 \u884C", FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
            _textStatsLabel.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            _textReadyBadge = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(9, 3, 9, 3) };
            _textReadyBadge.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            _textReadyBadgeText = new TextBlock { Text = "\u7B49\u5F85\u8F93\u5165", FontSize = 11, FontWeight = FontWeights.SemiBold };
            _textReadyBadgeText.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            _textReadyBadge.Child = _textReadyBadgeText;
            textRightStats.Children.Add(_textStatsLabel);
            textRightStats.Children.Add(_textReadyBadge);

            Grid.SetColumn(fileLeftHost, 0);
            Grid.SetColumn(textRightStats, 1);
            textTopGrid.Children.Add(fileLeftHost);
            textTopGrid.Children.Add(textRightStats);
            textTopStrip.Child = textTopGrid;

            // Center: Full-bleed Editor
            Grid editorHost = new Grid();
            _textInput = new TextBox();
            _textInput.AcceptsReturn = true;
            _textInput.AcceptsTab = true;
            _textInput.TextWrapping = TextWrapping.Wrap;
            _textInput.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            _textInput.BorderThickness = new Thickness(0);
            _textInput.Padding = new Thickness(18, 14, 18, 14);
            _textInput.FontFamily = new FontFamily("Cascadia Mono, Consolas, Microsoft YaHei UI");
            _textInput.FontSize = 13.5;
            _textInput.SetResourceReference(TextBox.BackgroundProperty, "BgEditor");
            _textInput.SetResourceReference(TextBox.ForegroundProperty, "TextPrimary");
            _textInput.SetResourceReference(TextBox.CaretBrushProperty, "AccentBrush");
            _textInput.AllowDrop = true;
            _textInput.PreviewDragOver += FileDragEnter;
            _textInput.PreviewDrop += FileDragDrop;
            _textInput.TextChanged += delegate { UpdateTextState(); };

            _dropOverlay = new Border();
            _dropOverlay.CornerRadius = new CornerRadius(10);
            _dropOverlay.Margin = new Thickness(12);
            _dropOverlay.BorderThickness = new Thickness(2);
            _dropOverlay.SetResourceReference(Border.BackgroundProperty, "OverlayBrush");
            _dropOverlay.SetResourceReference(Border.BorderBrushProperty, "AccentBrush");
            _dropOverlay.Visibility = Visibility.Collapsed;
            _dropOverlay.IsHitTestVisible = false;
            TextBlock dropOverlayText = new TextBlock();
            dropOverlayText.Text = "\u677E\u5F00\u5373\u53EF\u5BFC\u5165\u6587\u672C\u6587\u4EF6";
            dropOverlayText.FontSize = 16;
            dropOverlayText.FontWeight = FontWeights.SemiBold;
            dropOverlayText.HorizontalAlignment = HorizontalAlignment.Center;
            dropOverlayText.VerticalAlignment = VerticalAlignment.Center;
            dropOverlayText.SetResourceReference(TextBlock.ForegroundProperty, "AccentTextBrush");
            _dropOverlay.Child = dropOverlayText;

            _textPlaceholder = new TextBlock();
            _textPlaceholder.Text = "\u5728\u6B64\u8F93\u5165\u6216\u7C98\u8D34\u8981\u6A21\u62DF\u952E\u5165\u7684\u6587\u672C\uFF0C\u6216\u76F4\u63A5\u62D6\u5165\u5355\u4E2A\u6587\u672C\u6587\u4EF6\u2026";
            _textPlaceholder.FontSize = 13.5;
            _textPlaceholder.Margin = new Thickness(20, 15, 20, 0);
            _textPlaceholder.IsHitTestVisible = false;
            _textPlaceholder.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");

            editorHost.Children.Add(_textInput);
            editorHost.Children.Add(_textPlaceholder);
            editorHost.Children.Add(_dropOverlay);

            // Bottom Inline Output Control Dock
            Border textControlDock = BuildOutputControlDock(
                out _textModeFastBtn, out _textModePacedBtn, out _textIntervalGroup, out _textIntervalStepper,
                delegate { SetTextIntervalMode(false); },
                delegate { SetTextIntervalMode(true); });

            Grid.SetRow(textTopStrip, 0);
            Grid.SetRow(editorHost, 1);
            Grid.SetRow(textControlDock, 2);
            textCardLayout.Children.Add(textTopStrip);
            textCardLayout.Children.Add(editorHost);
            textCardLayout.Children.Add(textControlDock);
            textCard.Child = textCardLayout;
            _textView.Children.Add(textCard);

            // --- VIEW 1: CLIPBOARD LIVE ---
            _clipboardView = new Grid { Visibility = Visibility.Collapsed };
            Border clipCard = new Border();
            clipCard.CornerRadius = new CornerRadius(12);
            clipCard.BorderThickness = new Thickness(1);
            clipCard.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            clipCard.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");

            Grid clipLayout = new Grid();
            clipLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(48) });
            clipLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            clipLayout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(52) });

            Border clipTopStrip = new Border();
            clipTopStrip.BorderThickness = new Thickness(0, 0, 0, 1);
            clipTopStrip.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            clipTopStrip.Padding = new Thickness(14, 0, 14, 0);

            Grid clipTopGrid = new Grid();
            clipTopGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            clipTopGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            StackPanel clipLeftInfo = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _clipBadge = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(9, 3, 9, 3) };
            _clipBadge.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            _clipBadgeText = new TextBlock { Text = "\u526A\u8D34\u677F\u6682\u65E0\u6587\u672C", FontSize = 11.5, FontWeight = FontWeights.SemiBold };
            _clipBadgeText.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            _clipBadge.Child = _clipBadgeText;
            TextBlock clipAutoNote = new TextBlock { Text = "\u6309\u4E0B\u5FEB\u6377\u952E\u65F6\u5B9E\u65F6\u8BFB\u53D6\u6700\u65B0\u7EAF\u6587\u672C\uFF0C\u65E0\u9700\u624B\u52A8\u5237\u65B0", FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0, 0, 0) };
            clipAutoNote.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            clipLeftInfo.Children.Add(_clipBadge);
            clipLeftInfo.Children.Add(clipAutoNote);

            Button refreshClipBtn = new Button { Content = "\u5237\u65B0\u9884\u89C8", Height = 28 };
            refreshClipBtn.SetResourceReference(Button.StyleProperty, "SecondaryButton");
            refreshClipBtn.Click += delegate { RefreshClipboardPreview(true); };

            Grid.SetColumn(clipLeftInfo, 0);
            Grid.SetColumn(refreshClipBtn, 1);
            clipTopGrid.Children.Add(clipLeftInfo);
            clipTopGrid.Children.Add(refreshClipBtn);
            clipTopStrip.Child = clipTopGrid;

            Grid clipPreviewHost = new Grid();
            _clipPreview = new TextBox();
            _clipPreview.IsReadOnly = true;
            _clipPreview.TextWrapping = TextWrapping.Wrap;
            _clipPreview.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            _clipPreview.BorderThickness = new Thickness(0);
            _clipPreview.Padding = new Thickness(18, 14, 18, 14);
            _clipPreview.FontFamily = new FontFamily("Cascadia Mono, Consolas, Microsoft YaHei UI");
            _clipPreview.FontSize = 13.5;
            _clipPreview.SetResourceReference(TextBox.BackgroundProperty, "BgEditor");
            _clipPreview.SetResourceReference(TextBox.ForegroundProperty, "TextPrimary");

            _clipEmptyOverlay = new TextBlock();
            _clipEmptyOverlay.Text = "\u590D\u5236\u4EFB\u610F\u6587\u672C\u540E\uFF0C\u8FD9\u91CC\u5C06\u5C55\u793A\u5B9E\u65F6\u9884\u89C8";
            _clipEmptyOverlay.FontSize = 13;
            _clipEmptyOverlay.HorizontalAlignment = HorizontalAlignment.Center;
            _clipEmptyOverlay.VerticalAlignment = VerticalAlignment.Center;
            _clipEmptyOverlay.IsHitTestVisible = false;
            _clipEmptyOverlay.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");

            clipPreviewHost.Children.Add(_clipPreview);
            clipPreviewHost.Children.Add(_clipEmptyOverlay);

            Border clipControlDock = BuildOutputControlDock(
                out _clipModeFastBtn, out _clipModePacedBtn, out _clipIntervalGroup, out _clipIntervalStepper,
                delegate { SetClipboardIntervalMode(false); },
                delegate { SetClipboardIntervalMode(true); });

            Grid.SetRow(clipTopStrip, 0);
            Grid.SetRow(clipPreviewHost, 1);
            Grid.SetRow(clipControlDock, 2);
            clipLayout.Children.Add(clipTopStrip);
            clipLayout.Children.Add(clipPreviewHost);
            clipLayout.Children.Add(clipControlDock);
            clipCard.Child = clipLayout;
            _clipboardView.Children.Add(clipCard);

            // --- VIEW 2: FLOW STUDIO ---
            _manualView = new ManualFlowView { Visibility = Visibility.Collapsed };
            _manualView.StopRequested += delegate
            {
                if (_manualRunning)
                {
                    _cancelSending = true;
                    _manualView.SetRunState(true, "\u6B63\u5728\u505C\u6B62\u64CD\u4F5C\u6D41\u7A0B\u2026");
                }
            };
            _manualView.StatusChanged += delegate(string msg)
            {
                _manualStatus = msg;
                if (_activeTab == 2)
                    SyncBottomStatusBar();
            };

            contentHost.Children.Add(_textView);
            contentHost.Children.Add(_clipboardView);
            contentHost.Children.Add(_manualView);

            // ========== 3. ULTRA-SLIM BOTTOM STATUS BAR ==========
            Border statusBar = new Border();
            statusBar.BorderThickness = new Thickness(0, 1, 0, 0);
            statusBar.SetResourceReference(Border.BackgroundProperty, "BgSurface");
            statusBar.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            statusBar.Padding = new Thickness(16, 0, 16, 0);

            Grid statusGrid = new Grid();
            statusGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            statusGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            StackPanel leftStatus = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _bottomStatusDot = new Ellipse { Width = 6, Height = 6, Margin = new Thickness(0, 0, 8, 0) };
            _bottomStatusDot.SetResourceReference(Shape.FillProperty, "AccentBrush");
            _bottomStatusText = new TextBlock { FontSize = 11.5, TextTrimming = TextTrimming.CharacterEllipsis };
            _bottomStatusText.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
            leftStatus.Children.Add(_bottomStatusDot);
            leftStatus.Children.Add(_bottomStatusText);

            _bottomHotkeyHint = new TextBlock { FontSize = 11, VerticalAlignment = VerticalAlignment.Center };
            _bottomHotkeyHint.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");
            UpdateBottomHotkeyHint();

            Grid.SetColumn(leftStatus, 0);
            Grid.SetColumn(_bottomHotkeyHint, 1);
            statusGrid.Children.Add(leftStatus);
            statusGrid.Children.Add(_bottomHotkeyHint);
            statusBar.Child = statusGrid;

            Grid.SetRow(headerBar, 0);
            Grid.SetRow(contentHost, 1);
            Grid.SetRow(statusBar, 2);
            rootGrid.Children.Add(headerBar);
            rootGrid.Children.Add(contentHost);
            rootGrid.Children.Add(statusBar);

            _windowFrame.Child = rootGrid;
            Content = _windowFrame;

            SetTextIntervalMode(false);
            SetClipboardIntervalMode(false);
            SwitchTab(0);

            SourceInitialized += OnSourceInitialized;
            StateChanged += OnWindowStateChanged;
            Activated += delegate
            {
                if (_activeTab == 1 && !_isSending)
                    RefreshClipboardPreview(false);
            };
            Deactivated += delegate
            {
                _textIntervalStepper.Commit();
                _clipIntervalStepper.Commit();
                _manualView.CommitPendingEdits();
            };
            Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e)
            {
                if (!_manualView.ConfirmClose())
                {
                    e.Cancel = true;
                    return;
                }
                _cancelSending = true;
                UnregisterCurrentShortcut();
                if (_hwndSource != null)
                {
                    _hwndSource.RemoveHook(WndProcHook);
                    _hwndSource = null;
                }
            };
        }

        private Button CreateNavPill(string label, int tabIndex)
        {
            Button btn = new Button();
            btn.Content = label;
            btn.Height = 28;
            btn.Padding = new Thickness(14, 0, 14, 0);
            btn.FontSize = 12.5;
            btn.SetResourceReference(Button.StyleProperty, "GhostButton");
            btn.Click += delegate { SwitchTab(tabIndex); };
            return btn;
        }

        private static Border BuildOutputControlDock(
            out Button fastBtn, out Button pacedBtn, out StackPanel intervalGroup, out NumericStepper stepper,
            RoutedEventHandler onFast, RoutedEventHandler onPaced)
        {
            Border dock = new Border();
            dock.BorderThickness = new Thickness(0, 1, 0, 0);
            dock.SetResourceReference(Border.BorderBrushProperty, "BorderSubtle");
            dock.Padding = new Thickness(14, 0, 14, 0);

            Grid grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            Border segTrack = new Border();
            segTrack.CornerRadius = new CornerRadius(8);
            segTrack.Padding = new Thickness(3);
            segTrack.VerticalAlignment = VerticalAlignment.Center;
            segTrack.SetResourceReference(Border.BackgroundProperty, "BgSurfaceAlt");
            StackPanel segRow = new StackPanel { Orientation = Orientation.Horizontal };
            fastBtn = new Button { Content = "\u6781\u901F\u76F4\u51FA", Height = 26, Padding = new Thickness(11, 0, 11, 0), FontSize = 12 };
            fastBtn.Click += onFast;
            pacedBtn = new Button { Content = "\u9010\u5B57\u6A21\u62DF", Height = 26, Padding = new Thickness(11, 0, 11, 0), FontSize = 12 };
            pacedBtn.Click += onPaced;
            segRow.Children.Add(fastBtn);
            segRow.Children.Add(pacedBtn);
            segTrack.Child = segRow;

            intervalGroup = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(14, 0, 0, 0) };
            NumericStepper localStepper = new NumericStepper();
            localStepper.Minimum = 1;
            localStepper.Maximum = 1000;
            localStepper.Increment = 5;
            localStepper.Value = 50;
            localStepper.Width = 114;
            stepper = localStepper;

            TextBlock unitLabel = new TextBlock { Text = "ms/\u5B57", FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 12, 0) };
            unitLabel.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");

            intervalGroup.Children.Add(localStepper);
            intervalGroup.Children.Add(unitLabel);

            int[] presets = new int[] { 15, 50, 120 };
            for (int i = 0; i < presets.Length; i++)
            {
                int val = presets[i];
                Button chip = new Button { Content = val + "ms", Margin = new Thickness(0, 0, 5, 0) };
                chip.SetResourceReference(Button.StyleProperty, "PresetChipButton");
                chip.Click += delegate { localStepper.Value = val; };
                intervalGroup.Children.Add(chip);
            }

            TextBlock tip = new TextBlock { Text = "\u6362\u884C \u2192 Enter  \u00B7  \u5236\u8868\u7B26 \u2192 Tab", FontSize = 11, VerticalAlignment = VerticalAlignment.Center };
            tip.SetResourceReference(TextBlock.ForegroundProperty, "TextMuted");

            Grid.SetColumn(segTrack, 0);
            Grid.SetColumn(intervalGroup, 1);
            Grid.SetColumn(tip, 2);
            grid.Children.Add(segTrack);
            grid.Children.Add(intervalGroup);
            grid.Children.Add(tip);
            dock.Child = grid;
            return dock;
        }

        private void SwitchTab(int index)
        {
            _activeTab = index;
            _textView.Visibility = index == 0 ? Visibility.Visible : Visibility.Collapsed;
            _clipboardView.Visibility = index == 1 ? Visibility.Visible : Visibility.Collapsed;
            _manualView.Visibility = index == 2 ? Visibility.Visible : Visibility.Collapsed;

            StyleNavPill(_navTextBtn, index == 0);
            StyleNavPill(_navClipboardBtn, index == 1);
            StyleNavPill(_navManualBtn, index == 2);

            if (index == 1)
                RefreshClipboardPreview(true);
            SyncBottomStatusBar();
        }

        private static void StyleNavPill(Button btn, bool active)
        {
            btn.SetResourceReference(Button.StyleProperty, active ? "SecondaryButton" : "GhostButton");
            btn.FontWeight = active ? FontWeights.SemiBold : FontWeights.Medium;
            if (active)
                btn.SetResourceReference(Button.ForegroundProperty, "AccentTextBrush");
            else
                btn.SetResourceReference(Button.ForegroundProperty, "TextSecondary");
        }

        private void SetTextIntervalMode(bool paced)
        {
            _textIntervalEnabled = paced;
            StyleModeToggle(_textModeFastBtn, !paced);
            StyleModeToggle(_textModePacedBtn, paced);
            _textIntervalGroup.IsEnabled = paced;
            _textIntervalGroup.Opacity = paced ? 1.0 : 0.42;
        }

        private void SetClipboardIntervalMode(bool paced)
        {
            _clipIntervalEnabled = paced;
            StyleModeToggle(_clipModeFastBtn, !paced);
            StyleModeToggle(_clipModePacedBtn, paced);
            _clipIntervalGroup.IsEnabled = paced;
            _clipIntervalGroup.Opacity = paced ? 1.0 : 0.42;
        }

        private static void StyleModeToggle(Button btn, bool active)
        {
            btn.SetResourceReference(Button.StyleProperty, active ? "SecondaryButton" : "GhostButton");
            btn.FontWeight = active ? FontWeights.SemiBold : FontWeights.Medium;
            if (active)
                btn.SetResourceReference(Button.ForegroundProperty, "AccentTextBrush");
            else
                btn.SetResourceReference(Button.ForegroundProperty, "TextSecondary");
        }

        private void RenderHeaderHotkeyCaps()
        {
            _hotkeyCapsPanel.Children.Clear();
            List<string> parts = ThemeManager.SplitHotkeyDisplay(_shortcut.DisplayText());
            for (int i = 0; i < parts.Count; i++)
            {
                Border cap = new Border();
                cap.CornerRadius = new CornerRadius(4);
                cap.BorderThickness = new Thickness(1);
                cap.Padding = new Thickness(5, 1, 5, 1);
                cap.Margin = new Thickness(i == 0 ? 0 : 4, 0, 0, 0);
                cap.SetResourceReference(Border.BackgroundProperty, "BgKeycap");
                cap.SetResourceReference(Border.BorderBrushProperty, "BgKeycapBorder");

                TextBlock txt = new TextBlock();
                txt.Text = parts[i];
                txt.FontFamily = new FontFamily("Cascadia Mono, Consolas, Segoe UI");
                txt.FontSize = 11;
                txt.FontWeight = FontWeights.SemiBold;
                txt.SetResourceReference(TextBlock.ForegroundProperty, "TextPrimary");
                cap.Child = txt;
                _hotkeyCapsPanel.Children.Add(cap);
            }
        }

        private void UpdateBottomHotkeyHint()
        {
            _bottomHotkeyHint.Text = "\u672C\u5730\u8FD0\u884C \u00B7 \u5207\u81F3\u76EE\u6807\u7A97\u53E3\u540E\u6309 " + _shortcut.DisplayText() + " \u89E6\u53D1";
        }

        private void UpdateThemeIcon()
        {
            System.Windows.Shapes.Path icon = new System.Windows.Shapes.Path();
            icon.Width = 15;
            icon.Height = 15;
            icon.Stretch = Stretch.Uniform;
            icon.SetResourceReference(System.Windows.Shapes.Path.StrokeProperty, "TextSecondary");
            icon.StrokeThickness = 1.6;
            icon.StrokeStartLineCap = PenLineCap.Round;
            icon.StrokeEndLineCap = PenLineCap.Round;
            if (ThemeManager.IsDark)
            {
                // Crisp geometric Sun icon
                icon.Data = Geometry.Parse("M 12 7 A 5 5 0 1 0 12 17 A 5 5 0 1 0 12 7 M 12 2 V 4 M 12 20 V 22 M 4.93 4.93 L 6.34 6.34 M 17.66 17.66 L 19.07 19.07 M 2 12 H 4 M 20 12 H 22 M 4.93 19.07 L 6.34 17.66 M 17.66 6.34 L 19.07 4.93");
            }
            else
            {
                // Crisp geometric Crescent Moon icon
                icon.Data = Geometry.Parse("M 21 12.79 A 9 9 0 1 1 11.21 3 A 7 7 0 0 0 21 12.79 Z");
            }
            _themeBtn.Content = icon;
        }

        private void ToggleTheme(bool persist)
        {
            bool nextDark = !ThemeManager.IsDark;
            ThemeManager.SetTheme(nextDark);
            if (persist)
            {
                try { ThemeManager.SaveTheme(nextDark); }
                catch { }
            }
            ThemeManager.RefreshWindowColors(this);
            UpdateThemeIcon();
        }

        private void ToggleMaximize()
        {
            WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        }

        private void OnWindowStateChanged(object sender, EventArgs e)
        {
            if (WindowState == WindowState.Maximized)
            {
                _windowFrame.Padding = new Thickness(0);
                _windowFrame.BorderThickness = new Thickness(0);
                _maxBtn.Content = "\u2750";
            }
            else
            {
                _windowFrame.Padding = new Thickness(0);
                _windowFrame.BorderThickness = new Thickness(1);
                _maxBtn.Content = "\u25A1";
            }
        }

        private void OnSourceInitialized(object sender, EventArgs e)
        {
            ThemeManager.EnableWin11RoundedCorners(this);
            IntPtr handle = new WindowInteropHelper(this).Handle;
            _hwndSource = HwndSource.FromHwnd(handle);
            if (_hwndSource != null)
                _hwndSource.AddHook(WndProcHook);

            if (RegisterShortcut(_shortcut))
            {
                SetReadyState(true);
                SetStatus("\u5FEB\u6377\u952E\u5DF2\u5C31\u7EEA\uFF08" + _shortcut.DisplayText() + "\uFF09\uFF1B\u8BF7\u8F93\u5165\u6587\u672C\u6216\u9009\u62E9\u6587\u4EF6\u3002");
            }
            else
            {
                SetReadyState(false);
                SetFileStatus("\u5FEB\u6377\u952E\u6CE8\u518C\u5931\u8D25\uFF08Windows \u9519\u8BEF\u7801: " + Marshal.GetLastWin32Error() + "\uFF09\uFF0C\u53EF\u80FD\u5DF2\u88AB\u5360\u7528\u3002");
                _manualView.SetRunState(false, "\u5168\u5C40\u5FEB\u6377\u952E\u6CE8\u518C\u5931\u8D25\uFF0C\u8BF7\u70B9\u51FB\u53F3\u4E0A\u89D2\u5FEB\u6377\u952E\u80F6\u56CA\u66F4\u6362\u3002");
                SetClipboardStatus("\u5168\u5C40\u5FEB\u6377\u952E\u6CE8\u518C\u5931\u8D25\uFF0C\u8BF7\u70B9\u51FB\u53F3\u4E0A\u89D2\u5FEB\u6377\u952E\u80F6\u56CA\u66F4\u6362\u3002");
            }
        }

        private IntPtr WndProcHook(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (msg == WmGetMinMaxInfo)
            {
                HandleGetMinMaxInfo(hwnd, lParam);
                handled = true;
                return IntPtr.Zero;
            }
            if (msg == WmHotkey && wParam.ToInt32() == HotkeyId)
            {
                HandleHotkey();
                handled = true;
            }
            return IntPtr.Zero;
        }

        private static void HandleGetMinMaxInfo(IntPtr hwnd, IntPtr lParam)
        {
            IntPtr monitor = MonitorFromWindow(hwnd, MonitorDefaultToNearest);
            if (monitor == IntPtr.Zero)
                return;
            MonitorInfo info = new MonitorInfo();
            info.Size = Marshal.SizeOf(typeof(MonitorInfo));
            if (!GetMonitorInfo(monitor, ref info))
                return;
            MinMaxInfo mmi = (MinMaxInfo)Marshal.PtrToStructure(lParam, typeof(MinMaxInfo));
            mmi.MaxPosition.X = Math.Abs(info.Work.Left - info.Monitor.Left);
            mmi.MaxPosition.Y = Math.Abs(info.Work.Top - info.Monitor.Top);
            mmi.MaxSize.X = Math.Abs(info.Work.Right - info.Work.Left);
            mmi.MaxSize.Y = Math.Abs(info.Work.Bottom - info.Work.Top);
            Marshal.StructureToPtr(mmi, lParam, true);
        }

        private bool RegisterShortcut(ShortcutConfiguration shortcut)
        {
            IntPtr handle = new WindowInteropHelper(this).Handle;
            if (handle == IntPtr.Zero)
                return false;
            _hotkeyRegistered = RegisterHotKey(handle, HotkeyId, shortcut.Modifiers | ModNoRepeat, shortcut.VirtualKey);
            return _hotkeyRegistered;
        }

        private void UnregisterCurrentShortcut()
        {
            if (_hotkeyRegistered)
            {
                IntPtr handle = new WindowInteropHelper(this).Handle;
                if (handle != IntPtr.Zero)
                    UnregisterHotKey(handle, HotkeyId);
                _hotkeyRegistered = false;
            }
        }

        private void SetReadyState(bool ready)
        {
            _hotkeyDot.SetResourceReference(Shape.FillProperty, ready ? "SuccessBrush" : "DangerBrush");
            _hotkeyCapsule.ToolTip = ready
                ? "\u5168\u5C40\u5FEB\u6377\u952E\u5DF2\u5C31\u7EEA\uFF0C\u70B9\u51FB\u4FEE\u6539"
                : "\u5168\u5C40\u5FEB\u6377\u952E\u4E0D\u53EF\u7528\uFF0C\u70B9\u51FB\u66F4\u6362";
        }

        private void ChangeShortcut(object sender, RoutedEventArgs e)
        {
            ShortcutConfiguration previous = _shortcut;
            UnregisterCurrentShortcut();
            bool saved = false;
            try
            {
                ShortcutDialog dialog = new ShortcutDialog(previous);
                dialog.Owner = this;
                if (dialog.ShowDialog() != true)
                {
                    SetStatus("\u5FEB\u6377\u952E\u672A\u66F4\u6539\u3002");
                    return;
                }

                ShortcutConfiguration updated = dialog.SelectedShortcut;
                if (!RegisterShortcut(updated))
                {
                    int error = Marshal.GetLastWin32Error();
                    SetStatus("\u65B0\u5FEB\u6377\u952E\u4E0D\u53EF\u7528\uFF08Windows \u9519\u8BEF\u7801: " + error + "\uFF09\uFF1B\u53EF\u80FD\u5DF2\u88AB\u5360\u7528\u3002");
                    return;
                }

                try
                {
                    updated.Save();
                }
                catch (Exception ex)
                {
                    SetStatus("\u4FDD\u5B58\u5FEB\u6377\u952E\u5931\u8D25\uFF1A" + ex.Message);
                    return;
                }

                _shortcut = updated;
                RenderHeaderHotkeyCaps();
                UpdateBottomHotkeyHint();
                SetReadyState(true);
                saved = true;
                SetStatus("\u5FEB\u6377\u952E\u5DF2\u66F4\u65B0\u5E76\u4FDD\u5B58\u3002");
            }
            catch (Exception ex)
            {
                SetStatus("\u8BBE\u7F6E\u5FEB\u6377\u952E\u5931\u8D25\uFF1A" + ex.Message);
            }
            finally
            {
                if (!saved)
                {
                    UnregisterCurrentShortcut();
                    _shortcut = previous;
                    RenderHeaderHotkeyCaps();
                    UpdateBottomHotkeyHint();
                    if (RegisterShortcut(previous))
                        SetReadyState(true);
                    else
                    {
                        SetReadyState(false);
                        SetStatus("\u65E0\u6CD5\u6062\u590D\u539F\u5FEB\u6377\u952E\uFF08Windows \u9519\u8BEF\u7801: " + Marshal.GetLastWin32Error() + "\uFF09\u3002");
                    }
                }
            }
        }

        private void BrowseForFile(object sender, RoutedEventArgs e)
        {
            OpenFileDialog dialog = new OpenFileDialog();
            dialog.Title = "\u9009\u62E9\u8981\u8F93\u5165\u7684\u6587\u672C\u6587\u4EF6";
            dialog.Filter = "\u6587\u672C\u6587\u4EF6 (*.txt;*.text;*.md;*.csv;*.log)|*.txt;*.text;*.md;*.csv;*.log|\u6240\u6709\u6587\u4EF6 (*.*)|*.*";
            dialog.Multiselect = false;
            dialog.CheckFileExists = true;
            if (dialog.ShowDialog(this) == true)
                SelectFile(dialog.FileName);
        }

        private void SelectFile(string path)
        {
            string text;
            try
            {
                text = KeyboardInput.ReadText(path);
            }
            catch (Exception ex)
            {
                SetFileStatus("\u8BFB\u53D6\u5931\u8D25\uFF1A" + ex.Message);
                return;
            }
            _selectedPath = path;
            _textInput.Text = text.Replace("\r\n", "\n").Replace('\r', '\n').Replace("\n", "\r\n");
            _fileEmptyBar.Visibility = Visibility.Collapsed;
            _fileLoadedChip.Visibility = Visibility.Visible;
            _fileNameLabel.Text = System.IO.Path.GetFileName(path);
            long length = 0;
            try { length = new FileInfo(path).Length; } catch { }
            _fileSizeLabel.Text = FormatFileSize(length);
            UpdateTextState();
            if (_hotkeyRegistered && text.Length > 0)
                SetFileStatus("\u6587\u4EF6\u5DF2\u5BFC\u5165\uFF1B\u5207\u6362\u5230\u76EE\u6807\u7A97\u53E3\u540E\u6309 " + _shortcut.DisplayText() + "\u3002");
            else if (!_hotkeyRegistered)
                SetFileStatus("\u6587\u4EF6\u5DF2\u5BFC\u5165\uFF0C\u4F46\u5168\u5C40\u5FEB\u6377\u952E\u4E0D\u53EF\u7528\u3002");
        }

        private void ClearFile()
        {
            _selectedPath = null;
            _textInput.Clear();
            _fileNameLabel.Text = String.Empty;
            _fileSizeLabel.Text = String.Empty;
            _fileEmptyBar.Visibility = Visibility.Visible;
            _fileLoadedChip.Visibility = Visibility.Collapsed;
            UpdateTextState();
        }

        private void UpdateTextState()
        {
            string content = _textInput.Text ?? String.Empty;
            bool hasText = content.Length > 0;
            _textPlaceholder.Visibility = hasText ? Visibility.Collapsed : Visibility.Visible;
            int lines = hasText ? content.Replace("\r\n", "\n").Split('\n').Length : 0;
            _textStatsLabel.Text = content.Length + " \u5B57\u7B26 \u00B7 " + lines + " \u884C";
            _textReadyBadge.SetResourceReference(Border.BackgroundProperty, hasText ? "SuccessSoftBrush" : "BgSurfaceAlt");
            _textReadyBadgeText.SetResourceReference(TextBlock.ForegroundProperty, hasText ? "SuccessBrush" : "TextMuted");
            _textReadyBadgeText.Text = hasText ? "\u2713 \u5185\u5BB9\u5DF2\u5C31\u7EEA" : "\u7B49\u5F85\u8F93\u5165";
            if (!hasText)
                SetFileStatus("\u7B49\u5F85\u8F93\u5165\u6587\u672C\u6216\u9009\u62E9\u6587\u4EF6");
            else if (_hotkeyRegistered)
                SetFileStatus("\u5185\u5BB9\u5DF2\u51C6\u5907\uFF1B\u5207\u6362\u5230\u76EE\u6807\u7A97\u53E3\u540E\u6309 " + _shortcut.DisplayText() + "\u3002");
            else
                SetFileStatus("\u5185\u5BB9\u5DF2\u51C6\u5907\uFF0C\u4F46\u5168\u5C40\u5FEB\u6377\u952E\u4E0D\u53EF\u7528\uFF0C\u8BF7\u70B9\u51FB\u53F3\u4E0A\u89D2\u5FEB\u6377\u952E\u80F6\u56CA\u66F4\u6362\u3002");
        }

        private static string FormatFileSize(long bytes)
        {
            if (bytes < 1024)
                return bytes.ToString(CultureInfo.CurrentCulture) + " B";
            if (bytes < 1024 * 1024)
                return (bytes / 1024.0).ToString("0.0", CultureInfo.CurrentCulture) + " KB";
            return (bytes / (1024.0 * 1024.0)).ToString("0.0", CultureInfo.CurrentCulture) + " MB";
        }

        private static string GetDroppedFile(IDataObject data, DragDropEffects allowed)
        {
            if ((allowed & DragDropEffects.Copy) == 0 || data == null || !data.GetDataPresent(DataFormats.FileDrop))
                return null;
            string[] paths = data.GetData(DataFormats.FileDrop) as string[];
            return paths != null && paths.Length == 1 && File.Exists(paths[0]) ? paths[0] : null;
        }

        private void FileDragEnter(object sender, DragEventArgs e)
        {
            bool valid = GetDroppedFile(e.Data, e.AllowedEffects) != null;
            e.Effects = valid ? DragDropEffects.Copy : DragDropEffects.None;
            _dropOverlay.Visibility = valid ? Visibility.Visible : Visibility.Collapsed;
            e.Handled = true;
        }

        private void FileDragLeave(object sender, DragEventArgs e)
        {
            _dropOverlay.Visibility = Visibility.Collapsed;
        }

        private void FileDragDrop(object sender, DragEventArgs e)
        {
            string path = GetDroppedFile(e.Data, e.AllowedEffects);
            e.Effects = path != null ? DragDropEffects.Copy : DragDropEffects.None;
            _dropOverlay.Visibility = Visibility.Collapsed;
            if (path != null)
                SelectFile(path);
            e.Handled = true;
        }

        private void UpdateClipboardPreviewDisplay(string text)
        {
            string normalized = String.IsNullOrEmpty(text)
                ? String.Empty
                : text.Replace("\r\n", "\n").Replace('\r', '\n').Replace("\n", "\r\n");
            if (_clipPreview.Text != normalized)
                _clipPreview.Text = normalized;
            bool hasText = normalized.Length > 0;
            _clipEmptyOverlay.Visibility = hasText ? Visibility.Collapsed : Visibility.Visible;
            _clipBadge.SetResourceReference(Border.BackgroundProperty, hasText ? "SuccessSoftBrush" : "BgSurfaceAlt");
            _clipBadgeText.SetResourceReference(TextBlock.ForegroundProperty, hasText ? "SuccessBrush" : "TextMuted");
            _clipBadgeText.Text = hasText
                ? "\u2713 \u5DF2\u6355\u83B7\u6587\u672C \u00B7 " + normalized.Length + " \u5B57\u7B26"
                : "\u526A\u8D34\u677F\u6682\u65E0\u6587\u672C";
        }

        private void RefreshClipboardPreview(bool updateStatus)
        {
            try
            {
                string text = _clipboardReader();
                UpdateClipboardPreviewDisplay(text);
                if (updateStatus)
                {
                    SetClipboardStatus(String.IsNullOrEmpty(text)
                        ? "\u526A\u8D34\u677F\u6682\u65E0\u53EF\u8F93\u5165\u7684\u6587\u672C\u5185\u5BB9"
                        : "\u5DF2\u68C0\u6D4B\u5230\u526A\u8D34\u677F\u6587\u672C\uFF1B\u5207\u6362\u5230\u76EE\u6807\u7A97\u53E3\u540E\u6309\u5FEB\u6377\u952E\u5373\u53EF\u8F93\u5165\u3002");
                }
            }
            catch (Exception ex)
            {
                if (updateStatus)
                    SetClipboardStatus("\u8BFB\u53D6\u526A\u8D34\u677F\u5931\u8D25\uFF1A" + ex.Message);
            }
        }

        private void HandleHotkey()
        {
            if (!_hotkeyRegistered)
                return;
            _textIntervalStepper.Commit();
            _clipIntervalStepper.Commit();
            _manualView.CommitPendingEdits();
            if (_manualRunning)
            {
                _cancelSending = true;
                _manualView.SetRunState(true, "\u6536\u5230\u505C\u6B62\u6307\u4EE4\uFF0C\u6B63\u5728\u7ED3\u675F\u64CD\u4F5C\u2026");
                return;
            }
            if (_isSending)
            {
                SetStatus("\u6B63\u5728\u9010\u5B57\u7B26\u8F93\u5165\uFF0C\u8BF7\u7A0D\u5019\u3002");
                return;
            }
            IntPtr selfHandle = new WindowInteropHelper(this).Handle;
            if (_activeTab == 2)
            {
                if (GetForegroundWindow() == selfHandle)
                {
                    _manualView.SetRunState(false, "\u8BF7\u5148\u5207\u6362\u5230\u76EE\u6807\u7A97\u53E3\uFF0C\u518D\u6309\u5FEB\u6377\u952E\u6267\u884C\u3002");
                    return;
                }
                StartManualProgram();
                return;
            }
            if (_activeTab == 1)
            {
                if (GetForegroundWindow() == selfHandle)
                {
                    SetClipboardStatus("\u8BF7\u5148\u5207\u6362\u5230\u76EE\u6807\u7A97\u53E3\uFF0C\u518D\u6309\u5FEB\u6377\u952E\u8F93\u5165\u3002");
                    return;
                }
                ExecuteClipboardTrigger(
                    WaitForHotkeyRelease,
                    delegate(string value)
                    {
                        KeyboardInput.SendText(value);
                        SetClipboardStatus("\u526A\u8D34\u677F\u6587\u672C\u8F93\u5165\u5B8C\u6210\u3002");
                    },
                    delegate(string value, int interval)
                    {
                        StartIntervalSend(value, interval, SetClipboardStatus);
                    });
                return;
            }

            string text = _textInput.Text;
            if (text.Length == 0)
            {
                SetFileStatus("\u8BF7\u5148\u8F93\u5165\u6587\u672C\u6216\u9009\u62E9\u6587\u4EF6\u3002");
                return;
            }
            if (!WaitForHotkeyRelease())
            {
                SetFileStatus("\u8BF7\u5148\u677E\u5F00\u5FEB\u6377\u952E\u540E\u91CD\u8BD5\u3002");
                return;
            }
            try
            {
                if (_textIntervalEnabled)
                    StartIntervalSend(text, (int)_textIntervalStepper.Value, SetFileStatus);
                else
                {
                    KeyboardInput.SendText(text);
                    SetFileStatus("\u8F93\u5165\u5B8C\u6210\u3002");
                }
            }
            catch (Exception ex)
            {
                SetFileStatus("\u8F93\u5165\u5931\u8D25\uFF1A" + ex.Message);
            }
        }

        private void ExecuteClipboardTrigger(Func<bool> waitForRelease, Action<string> sendFast,
            Action<string, int> sendWithInterval)
        {
            string text;
            try
            {
                text = _clipboardReader();
            }
            catch (Exception ex)
            {
                SetClipboardStatus("\u8BFB\u53D6\u526A\u8D34\u677F\u5931\u8D25\uFF1A" + ex.Message);
                return;
            }

            UpdateClipboardPreviewDisplay(text);
            if (String.IsNullOrEmpty(text))
            {
                SetClipboardStatus("\u526A\u8D34\u677F\u4E2D\u6CA1\u6709\u53EF\u8F93\u5165\u7684\u6587\u672C\u5185\u5BB9\u3002");
                return;
            }
            if (!waitForRelease())
            {
                SetClipboardStatus("\u8BF7\u5148\u677E\u5F00\u5FEB\u6377\u952E\u540E\u91CD\u8BD5\u3002");
                return;
            }
            try
            {
                if (_clipIntervalEnabled)
                    sendWithInterval(text, (int)_clipIntervalStepper.Value);
                else
                    sendFast(text);
            }
            catch (Exception ex)
            {
                SetClipboardStatus("\u8F93\u5165\u5931\u8D25\uFF1A" + ex.Message);
            }
        }

        private void StartManualProgram()
        {
            ManualProgram program;
            try
            {
                program = _manualView.GetProgram();
                ManualProgramValidator.Validate(program, true);
            }
            catch (Exception ex)
            {
                _manualView.SetRunState(false, "\u65E0\u6CD5\u8FD0\u884C\uFF1A" + ex.Message);
                return;
            }
            if (!WaitForHotkeyRelease())
            {
                _manualView.SetRunState(false, "\u8BF7\u5148\u677E\u5F00\u5FEB\u6377\u952E\u540E\u91CD\u8BD5\u3002");
                return;
            }

            _isSending = true;
            _manualRunning = true;
            _cancelSending = false;
            _manualView.SetRunState(true, "\u6B63\u5728\u8FD0\u884C\u64CD\u4F5C\u6D41\u7A0B\uFF1B\u518D\u6B21\u6309\u5FEB\u6377\u952E\u53EF\u53D6\u6D88\u3002");

            Thread worker = new Thread(delegate()
            {
                string finalStatus;
                try
                {
                    bool completed = ManualProgramRunner.Run(program,
                        delegate(string text, Func<bool> cancel) { return KeyboardInput.SendTextCancellable(text, cancel); },
                        delegate(string chord) { KeyboardInput.SendKeyChord(chord); },
                        delegate { return _cancelSending; },
                        delegate(int ms) { Thread.Sleep(ms); });
                    finalStatus = completed ? "\u64CD\u4F5C\u6D41\u7A0B\u6267\u884C\u5B8C\u6210\u3002" : "\u64CD\u4F5C\u6D41\u7A0B\u5DF2\u505C\u6B62\u3002";
                }
                catch (Exception ex)
                {
                    finalStatus = "\u6267\u884C\u5931\u8D25\uFF1A" + ex.Message;
                }

                if (!Dispatcher.HasShutdownStarted && !Dispatcher.HasShutdownFinished)
                {
                    Dispatcher.BeginInvoke(new Action(delegate
                    {
                        _manualRunning = false;
                        _isSending = false;
                        _manualView.SetRunState(false, finalStatus);
                    }));
                }
            });
            worker.IsBackground = true;
            worker.Start();
        }

        private void StartIntervalSend(string text, int intervalMilliseconds, Action<string> statusSetter)
        {
            _isSending = true;
            _cancelSending = false;
            Thread worker = new Thread(delegate()
            {
                string finalStatus;
                try
                {
                    bool completed = KeyboardInput.SendTextWithInterval(text, intervalMilliseconds, delegate { return _cancelSending; });
                    finalStatus = completed ? "\u8F93\u5165\u5B8C\u6210\u3002" : "\u8F93\u5165\u5DF2\u53D6\u6D88\u3002";
                }
                catch (Exception ex)
                {
                    finalStatus = "\u8F93\u5165\u5931\u8D25\uFF1A" + ex.Message;
                }

                if (!Dispatcher.HasShutdownStarted && !Dispatcher.HasShutdownFinished)
                {
                    Dispatcher.BeginInvoke(new Action(delegate
                    {
                        _isSending = false;
                        statusSetter(finalStatus);
                    }));
                }
            });
            worker.IsBackground = true;
            worker.Start();
            statusSetter("\u6B63\u5728\u9010\u5B57\u7B26\u8F93\u5165\u2026");
        }

        private bool WaitForHotkeyRelease()
        {
            DateTime deadline = DateTime.UtcNow.AddSeconds(2);
            while (DateTime.UtcNow < deadline)
            {
                bool controlDown = (_shortcut.Modifiers & ShortcutConfiguration.ModifierControl) != 0 && (GetAsyncKeyState(VkControl) & 0x8000) != 0;
                bool altDown = (_shortcut.Modifiers & ShortcutConfiguration.ModifierAlt) != 0 && (GetAsyncKeyState(VkMenu) & 0x8000) != 0;
                bool shiftDown = (_shortcut.Modifiers & ShortcutConfiguration.ModifierShift) != 0 && (GetAsyncKeyState(VkShift) & 0x8000) != 0;
                bool triggerDown = (GetAsyncKeyState((int)_shortcut.VirtualKey) & 0x8000) != 0;
                if (!controlDown && !altDown && !shiftDown && !triggerDown)
                {
                    Thread.Sleep(30);
                    return true;
                }
                Thread.Sleep(10);
            }
            return false;
        }

        private void SetFileStatus(string text)
        {
            _fileStatus = text ?? String.Empty;
            if (_activeTab == 0)
                SyncBottomStatusBar();
        }

        private void SetClipboardStatus(string text)
        {
            _clipboardStatus = text ?? String.Empty;
            if (_activeTab == 1)
                SyncBottomStatusBar();
        }

        private void SetStatus(string text)
        {
            if (_activeTab == 2)
                _manualView.SetStatusText(text);
            else if (_activeTab == 1)
                SetClipboardStatus(text);
            else
                SetFileStatus(text);
        }

        private void SyncBottomStatusBar()
        {
            if (_activeTab == 2)
                _bottomStatusText.Text = _manualStatus;
            else if (_activeTab == 1)
                _bottomStatusText.Text = _clipboardStatus;
            else
                _bottomStatusText.Text = _fileStatus;
        }

        // ========== WPF UI SELF-TESTS ==========
        internal void RunUiSelfTests()
        {
            RunStatusRoutingSelfTest();
            RunFileDropSelfTest();
            RunClipboardSelfTest();
            RunThemeToggleSelfTest();
            RunControlsEdgeCaseSelfTest();
            _manualView.RunCaptureIntegrationSelfTest();
        }

        private void RunControlsEdgeCaseSelfTest()
        {
            // Hotkey keycap split for Ctrl++ (Oemplus)
            List<string> plusParts = ThemeManager.SplitHotkeyDisplay("Ctrl++");
            if (plusParts.Count != 2 || plusParts[0] != "Ctrl" || plusParts[1] != "+")
                throw new InvalidOperationException("SplitHotkeyDisplay failed for Ctrl++.");
            List<string> multiParts = ThemeManager.SplitHotkeyDisplay("Ctrl+Alt+Shift++");
            if (multiParts.Count != 4 || multiParts[3] != "+")
                throw new InvalidOperationException("SplitHotkeyDisplay failed for Ctrl+Alt+Shift++.");

            // NumericStepper commit, clamping, and invalid text recovery
            NumericStepper stepper = new NumericStepper { Minimum = 1, Maximum = 1000, Increment = 5, Value = 50 };
            stepper.SetRawTextForSelfTest("275");
            stepper.Commit();
            if (stepper.Value != 275)
                throw new InvalidOperationException("NumericStepper.Commit did not commit typed value.");
            stepper.SetRawTextForSelfTest("99999");
            stepper.Commit();
            if (stepper.Value != 1000)
                throw new InvalidOperationException("NumericStepper.Commit did not clamp out-of-range value.");
            stepper.SetRawTextForSelfTest("invalid-abc");
            stepper.Commit();
            if (stepper.Value != 1000 || stepper.GetRawTextForSelfTest() != "1000")
                throw new InvalidOperationException("NumericStepper.Commit did not restore previous value on invalid text.");
        }

        private void RunStatusRoutingSelfTest()
        {
            Func<string> origReader = _clipboardReader;
            int originalTab = _activeTab;
            string origFile = _fileStatus;
            string origClip = _clipboardStatus;
            string origManual = _manualStatus;
            try
            {
                _clipboardReader = delegate { return String.Empty; };
                SwitchTab(2);
                SetStatus("manual route test");
                if (_fileStatus != origFile || _clipboardStatus != origClip || _manualView.GetStatusTextForSelfTest() != "manual route test")
                    throw new InvalidOperationException("Manual status leaked to inactive views.");

                SwitchTab(1);
                SetStatus("clip route test");
                if (_fileStatus != origFile || _manualView.GetStatusTextForSelfTest() != "manual route test" || _clipboardStatus != "clip route test")
                    throw new InvalidOperationException("Clipboard status leaked to inactive views.");

                SwitchTab(0);
                SetStatus("file route test");
                if (_fileStatus != "file route test" || _clipboardStatus != "clip route test" || _manualView.GetStatusTextForSelfTest() != "manual route test")
                    throw new InvalidOperationException("File status leaked to inactive views.");
            }
            finally
            {
                _clipboardReader = origReader;
                _fileStatus = origFile;
                _clipboardStatus = origClip;
                _manualView.SetStatusText(origManual);
                SwitchTab(originalTab);
            }
        }

        private void RunFileDropSelfTest()
        {
            string tempPath = System.IO.Path.Combine(System.IO.Path.GetTempPath(),
                "SimulateKeyboardInput-wpf-drop-" + Guid.NewGuid().ToString("N") + " \u6587\u672C.txt");
            try
            {
                File.WriteAllText(tempPath, "drop test");
                DataObject validData = new DataObject(DataFormats.FileDrop, new string[] { tempPath });
                string accepted = GetDroppedFile(validData, DragDropEffects.Copy);
                if (accepted != tempPath)
                    throw new InvalidOperationException("Valid single file drop was rejected.");
                SelectFile(accepted);
                if (_selectedPath != tempPath || _fileNameLabel.Text != System.IO.Path.GetFileName(tempPath) || _textInput.Text != "drop test")
                    throw new InvalidOperationException("Selecting dropped file did not update UI state.");

                DataObject[] invalidDrops = new DataObject[]
                {
                    new DataObject(DataFormats.FileDrop, new string[] { System.IO.Path.GetDirectoryName(tempPath) }),
                    new DataObject(DataFormats.FileDrop, new string[] { tempPath, tempPath }),
                    new DataObject(DataFormats.FileDrop, new string[] { tempPath + ".missing" }),
                    new DataObject(DataFormats.FileDrop, new string[0]),
                    new DataObject(DataFormats.Text, "plain text")
                };
                for (int i = 0; i < invalidDrops.Length; i++)
                {
                    if (GetDroppedFile(invalidDrops[i], DragDropEffects.Copy) != null)
                        throw new InvalidOperationException("Invalid drop payload was accepted.");
                }

                _textInput.Text = "edited locally";
                if (KeyboardInput.ReadText(tempPath) != "drop test")
                    throw new InvalidOperationException("Editing text modified original file.");

                ClearFile();
                _textInput.Text = "manual text";
                if (_selectedPath != null || _textInput.Text != "manual text")
                    throw new InvalidOperationException("Manual text input failed after clearing file.");
            }
            finally
            {
                ClearFile();
                if (File.Exists(tempPath))
                    File.Delete(tempPath);
            }
        }

        private void RunClipboardSelfTest()
        {
            Func<string> originalReader = _clipboardReader;
            int originalTab = _activeTab;
            try
            {
                string currentClip = "line1\n\tline2";
                _clipboardReader = delegate { return currentClip; };
                SwitchTab(1);
                if (_clipPreview.Text.Replace("\r\n", "\n") != "line1\n\tline2")
                    throw new InvalidOperationException("Switching to clipboard tab did not refresh preview.");

                List<string> sentFast = new List<string>();
                List<string> sentPaced = new List<string>();
                int capturedMs = 0;

                currentClip = "updated clip";
                SetClipboardIntervalMode(false);
                ExecuteClipboardTrigger(
                    delegate { return true; },
                    delegate(string v) { sentFast.Add(v); },
                    delegate(string v, int ms) { sentPaced.Add(v); capturedMs = ms; });
                if (sentFast.Count != 1 || sentFast[0] != "updated clip")
                    throw new InvalidOperationException("Clipboard fast trigger failed.");

                currentClip = "paced clip";
                SetClipboardIntervalMode(true);
                _clipIntervalStepper.Value = 35;
                ExecuteClipboardTrigger(
                    delegate { return true; },
                    delegate(string v) { sentFast.Add(v); },
                    delegate(string v, int ms) { sentPaced.Add(v); capturedMs = ms; });
                if (sentPaced.Count != 1 || sentPaced[0] != "paced clip" || capturedMs != 35)
                    throw new InvalidOperationException("Clipboard paced trigger failed.");

                currentClip = String.Empty;
                ExecuteClipboardTrigger(
                    delegate { return true; },
                    delegate(string v) { sentFast.Add(v); },
                    delegate(string v, int ms) { sentPaced.Add(v); });
                if (sentFast.Count != 1 || sentPaced.Count != 1)
                    throw new InvalidOperationException("Empty clipboard text must not be sent.");

                _clipboardReader = delegate { throw new IOException("locked"); };
                ExecuteClipboardTrigger(
                    delegate { return true; },
                    delegate(string v) { sentFast.Add(v); },
                    delegate(string v, int ms) { sentPaced.Add(v); });
                if (!_clipboardStatus.Contains("locked"))
                    throw new InvalidOperationException("Clipboard read error was not surfaced.");
            }
            finally
            {
                _clipboardReader = originalReader;
                SetClipboardIntervalMode(false);
                _clipIntervalStepper.Value = 50;
                SwitchTab(originalTab);
            }
        }

        private void RunThemeToggleSelfTest()
        {
            bool origDark = ThemeManager.IsDark;
            string tempTheme = System.IO.Path.Combine(System.IO.Path.GetTempPath(),
                "SimulateKeyboardInput-wpf-theme-" + Guid.NewGuid().ToString("N") + ".conf");
            try
            {
                ThemeManager.SaveThemeTo(tempTheme, true);
                if (!ThemeManager.LoadThemeFrom(tempTheme))
                    throw new InvalidOperationException("Dark theme preference did not round-trip.");
                ThemeManager.SaveThemeTo(tempTheme, false);
                if (ThemeManager.LoadThemeFrom(tempTheme))
                    throw new InvalidOperationException("Light theme preference did not round-trip.");

                ThemeManager.SetTheme(origDark);
                ThemeManager.RefreshWindowColors(this);
                SolidColorBrush before = (SolidColorBrush)Resources.MergedDictionaries[0]["BgCanvas"];
                ToggleTheme(false);
                SolidColorBrush after = (SolidColorBrush)Resources.MergedDictionaries[0]["BgCanvas"];
                if (ThemeManager.IsDark == origDark || before.Color == after.Color)
                    throw new InvalidOperationException("Toggling theme did not update WPF color resources.");
                ToggleTheme(false);
                SolidColorBrush restored = (SolidColorBrush)Resources.MergedDictionaries[0]["BgCanvas"];
                if (ThemeManager.IsDark != origDark || restored.Color != before.Color)
                    throw new InvalidOperationException("Toggling theme twice did not restore WPF color resources.");
            }
            finally
            {
                ThemeManager.SetTheme(origDark);
                ThemeManager.RefreshWindowColors(this);
                if (File.Exists(tempTheme))
                    File.Delete(tempTheme);
            }
        }
    }

    public static class AppHost
    {
        public static string RunUiSelfTests()
        {
            WpfKeyCaptureBox.RunCaptureSelfTests();
            MainWindow window = new MainWindow();
            window.RunUiSelfTests();
            return "WPF UI self-test passed: key capture, status routing, file drag-and-drop, clipboard live trigger, theme switching, and manual flow inspector.";
        }

        [STAThread]
        public static void Run()
        {
            ThemeManager.LoadTheme();
            MainWindow window = new MainWindow();
            if (Application.Current == null)
            {
                Application app = new Application();
                app.ShutdownMode = ShutdownMode.OnMainWindowClose;
                app.Run(window);
            }
            else
            {
                window.ShowDialog();
            }
        }

        [STAThread]
        public static int Main(string[] args)
        {
            if (args != null && args.Length > 0 &&
                (String.Equals(args[0], "--self-test", StringComparison.OrdinalIgnoreCase) ||
                 String.Equals(args[0], "-SelfTest", StringComparison.OrdinalIgnoreCase)))
            {
                KeyboardInput.RunSelfTests();
                ManualProgramTests.RunSelfTests();
                RunUiSelfTests();
                return 0;
            }
            Run();
            return 0;
        }
    }
}
'@

    Add-Type -TypeDefinition $source -ReferencedAssemblies @(
        ([System.Windows.Window].Assembly.Location),
        ([System.Windows.Media.Visual].Assembly.Location),
        ([System.Windows.DependencyObject].Assembly.Location),
        ([System.Xaml.XamlReader].Assembly.Location),
        'System.Windows.Forms.dll',
        'System.Runtime.Serialization.dll',
        'System.Xml.dll'
    )
}

if ($SelfTest) {
    Write-Output ([SimulateKeyboardInput.KeyboardInput]::RunSelfTests())
    Write-Output ([SimulateKeyboardInput.ManualProgramTests]::RunSelfTests())
    Write-Output ([SimulateKeyboardInput.Ui.AppHost]::RunUiSelfTests())
    exit 0
}

[SimulateKeyboardInput.Ui.AppHost]::Run()