using System.Diagnostics;
using System.Runtime.InteropServices;
using LightOfHuedot.Core;

namespace LightOfHuedot.App.Platform;

/// <summary>
/// The microphone, for Live Sound: 16-bit mono at 44.1 kHz from the device Windows has as its default, read
/// through the wave-in API that every Windows version has. Each window of samples goes to a
/// <see cref="SoundMeter"/>, which turns it into a note and a loudness; nothing is recorded, stored or sent.
/// </summary>
internal sealed partial class WaveInMicrophone : IMicrophone, IDisposable
{
    private const int SampleRate = 44_100;
    private const int BufferCount = 4;
    private const uint WaveMapper = 0xFFFFFFFF;
    private const uint CallbackEvent = 0x00050000;
    private const uint HeaderDone = 0x00000001;
    private const ushort Pcm = 1;

    [StructLayout(LayoutKind.Sequential)]
    private struct WaveFormat
    {
        public ushort FormatTag;
        public ushort Channels;
        public uint SamplesPerSec;
        public uint AvgBytesPerSec;
        public ushort BlockAlign;
        public ushort BitsPerSample;
        public ushort Size;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WaveHeader
    {
        public nint Data;
        public uint BufferLength;
        public uint BytesRecorded;
        public nuint User;
        public uint Flags;
        public uint Loops;
        public nint Next;
        public nuint Reserved;
    }

    private readonly object _gate = new();
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private readonly SoundMeter _meter = new(SampleRate);
    private nint _device;
    private nint[] _headers = [];
    private nint[] _buffers = [];
    private EventWaitHandle? _signal;
    private Thread? _reader;
    private volatile bool _listening;

    public bool IsAllowed
    {
        get
        {
            try
            {
                var access = Windows.Security.Authorization.AppCapabilityAccess.AppCapability.Create("microphone").CheckAccess();
                return access is not (Windows.Security.Authorization.AppCapabilityAccess.AppCapabilityAccessStatus.DeniedByUser
                    or Windows.Security.Authorization.AppCapabilityAccess.AppCapabilityAccessStatus.DeniedBySystem);
            }
            catch (Exception)
            {
                // Windows would not say: try, and report what opening the microphone gives.
                return true;
            }
        }
    }

    public bool Start()
    {
        lock (_gate)
        {
            if (_listening) return true;
            var format = new WaveFormat
            {
                FormatTag = Pcm,
                Channels = 1,
                SamplesPerSec = SampleRate,
                BitsPerSample = 16,
                BlockAlign = 2,
                AvgBytesPerSec = SampleRate * 2,
                Size = 0,
            };
            var signal = new EventWaitHandle(false, EventResetMode.AutoReset);
            if (waveInOpen(out var device, WaveMapper, ref format, signal.SafeWaitHandle.DangerousGetHandle(), 0, CallbackEvent) != 0)
            {
                signal.Dispose();
                return false;
            }

            var headerSize = Marshal.SizeOf<WaveHeader>();
            var bufferBytes = SoundAnalyzer.WindowSize * 2;
            var headers = new nint[BufferCount];
            var buffers = new nint[BufferCount];
            for (var index = 0; index < BufferCount; index++)
            {
                buffers[index] = Marshal.AllocHGlobal(bufferBytes);
                headers[index] = Marshal.AllocHGlobal(headerSize);
                Marshal.StructureToPtr(new WaveHeader { Data = buffers[index], BufferLength = (uint)bufferBytes }, headers[index], false);
                _ = waveInPrepareHeader(device, headers[index], (uint)headerSize);
                _ = waveInAddBuffer(device, headers[index], (uint)headerSize);
            }
            if (waveInStart(device) != 0)
            {
                Release(device, headers, buffers);
                signal.Dispose();
                return false;
            }

            _device = device;
            _headers = headers;
            _buffers = buffers;
            _signal = signal;
            _listening = true;
            _reader = new Thread(() => Read(device, headers, signal)) { IsBackground = true, Name = "Live Sound" };
            _reader.Start();
            return true;
        }
    }

    public void Stop()
    {
        Thread? reader;
        nint device;
        nint[] headers;
        nint[] buffers;
        EventWaitHandle? signal;
        lock (_gate)
        {
            if (!_listening) return;
            _listening = false;
            reader = _reader;
            device = _device;
            headers = _headers;
            buffers = _buffers;
            signal = _signal;
            _reader = null;
            _device = 0;
            _headers = [];
            _buffers = [];
            _signal = null;
        }
        signal?.Set();
        reader?.Join(1_000);
        Release(device, headers, buffers);
        signal?.Dispose();
    }

    public SoundReading Reading() => _listening ? _meter.Reading(_clock.ElapsedMilliseconds) : SoundReading.Silent;

    public void Dispose() => Stop();

    private void Read(nint device, nint[] headers, EventWaitHandle signal)
    {
        var headerSize = (uint)Marshal.SizeOf<WaveHeader>();
        var samples = new short[SoundAnalyzer.WindowSize];
        while (_listening)
        {
            try
            {
                signal.WaitOne(200);
            }
            catch (ObjectDisposedException)
            {
                return;
            }
            if (!_listening) return;
            foreach (var pointer in headers)
            {
                var header = Marshal.PtrToStructure<WaveHeader>(pointer);
                if ((header.Flags & HeaderDone) == 0) continue;
                var count = (int)Math.Min(header.BytesRecorded / 2, (uint)samples.Length);
                if (count > 0)
                {
                    Marshal.Copy(header.Data, samples, 0, count);
                    _meter.Offer(samples.AsSpan(0, count), _clock.ElapsedMilliseconds);
                }
                if (!_listening) return;
                // The same buffer goes back for the next window of sound.
                header.Flags &= ~HeaderDone;
                header.BytesRecorded = 0;
                Marshal.StructureToPtr(header, pointer, false);
                _ = waveInAddBuffer(device, pointer, headerSize);
            }
        }
    }

    private static void Release(nint device, nint[] headers, nint[] buffers)
    {
        if (device == 0) return;
        var headerSize = (uint)Marshal.SizeOf<WaveHeader>();
        _ = waveInReset(device);
        foreach (var header in headers) _ = waveInUnprepareHeader(device, header, headerSize);
        _ = waveInClose(device);
        foreach (var header in headers) Marshal.FreeHGlobal(header);
        foreach (var buffer in buffers) Marshal.FreeHGlobal(buffer);
    }

#pragma warning disable IDE1006 // The names are the ones Windows gives these functions.
    [LibraryImport("winmm.dll")]
    private static partial uint waveInOpen(out nint device, uint deviceId, ref WaveFormat format, nint callback, nuint instance, uint flags);

    [LibraryImport("winmm.dll")]
    private static partial uint waveInPrepareHeader(nint device, nint header, uint size);

    [LibraryImport("winmm.dll")]
    private static partial uint waveInUnprepareHeader(nint device, nint header, uint size);

    [LibraryImport("winmm.dll")]
    private static partial uint waveInAddBuffer(nint device, nint header, uint size);

    [LibraryImport("winmm.dll")]
    private static partial uint waveInStart(nint device);

    [LibraryImport("winmm.dll")]
    private static partial uint waveInReset(nint device);

    [LibraryImport("winmm.dll")]
    private static partial uint waveInClose(nint device);
#pragma warning restore IDE1006
}
