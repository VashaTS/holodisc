using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

namespace HoloDiscBurn;

/// <summary>
/// Burns a HoloDisc ISO with IMAPI2, refusing media that does not match
/// --media bd|dvd|cd. The image is streamed as-is so the encoder's sector
/// bytes are what the drive modulates.
/// </summary>
internal static class Program
{
    private const int MediaCdr = 0x2;
    private const int MediaDvdPlusR = 0x6;
    private const int MediaDvdDashR = 0x9;
    private const int MediaBdR = 0x12;

    private const uint StgmRead = 0;
    private const uint StgmShareDenyWrite = 0x20;

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, PreserveSig = true)]
    private static extern int SHCreateStreamOnFileEx(
        string path,
        uint mode,
        uint attributes,
        bool create,
        IStream? template,
        out IStream stream);

    public static int Main(string[] args)
    {
        try
        {
            if (args.Length == 0 || args[0] is "help" or "--help" or "-h")
            {
                Console.WriteLine("HoloDiscBurn list");
                Console.WriteLine("HoloDiscBurn write --drive auto|<id> --iso <file.iso> --media bd|dvd|cd");
                return args.Length == 0 ? 1 : 0;
            }
            return args[0] switch
            {
                "list" => List(),
                "write" => Write(ParseFlags(args.Skip(1).ToArray())),
                _ => Fail($"unknown command {args[0]}"),
            };
        }
        catch (Exception error)
        {
            return Fail(error.Message);
        }
    }

    private static Dictionary<string, string> ParseFlags(string[] args)
    {
        var flags = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        for (var i = 0; i < args.Length; i++)
        {
            if (!args[i].StartsWith("--", StringComparison.Ordinal) || i + 1 >= args.Length)
                throw new InvalidOperationException($"bad argument {args[i]}");
            flags[args[i][2..]] = args[++i];
        }
        return flags;
    }

    private static int List()
    {
        dynamic master = Create("IMAPI2.MsftDiscMaster2");
        var any = false;
        foreach (var id in (System.Collections.IEnumerable)master)
        {
            any = true;
            dynamic recorder = Create("IMAPI2.MsftDiscRecorder2");
            recorder.InitializeDiscRecorder((string)id);
            Emit(new
            {
                type = "recorder",
                id = (string)id,
                vendor = ((string)recorder.VendorId).Trim(),
                product = ((string)recorder.ProductId).Trim(),
                paths = Paths(recorder),
            });
        }
        if (!any) Emit(new { type = "empty", message = "IMAPI2 did not report an optical drive." });
        return 0;
    }

    private static int Write(Dictionary<string, string> flags)
    {
        if (!flags.TryGetValue("iso", out var iso) || !File.Exists(iso))
            return Fail("--iso must be an existing image");
        if (!flags.TryGetValue("media", out var media))
            return Fail("--media must be bd, dvd or cd");
        var drive = flags.TryGetValue("drive", out var asked) ? asked : "auto";

        dynamic master = Create("IMAPI2.MsftDiscMaster2");
        string? recorderId = null;
        foreach (var id in (System.Collections.IEnumerable)master)
        {
            var text = (string)id;
            if (drive.Equals("auto", StringComparison.OrdinalIgnoreCase) || text.Equals(drive, StringComparison.OrdinalIgnoreCase))
            {
                recorderId = text;
                break;
            }
        }
        if (recorderId is null) return Fail($"no IMAPI2 recorder matches {drive}");

        dynamic recorder = Create("IMAPI2.MsftDiscRecorder2");
        recorder.InitializeDiscRecorder(recorderId);
        dynamic format = Create("IMAPI2.MsftDiscFormat2Data");
        format.Recorder = recorder;
        bool supported;
        try
        {
            supported = (bool)format.IsCurrentMediaSupported(recorder);
        }
        catch (Exception error)
        {
            return Fail($"the drive has no usable disc ({error.Message})");
        }
        if (!supported) return Fail("IMAPI2 cannot write the disc in this drive");

        var physical = (int)format.CurrentPhysicalMediaType;
        if (!Accepts(media, physical))
        {
            return Fail(
                $"the disc is {MediaName(physical)}, which is not a {media} blank. DVD±R and CD-R are lower quality than BD-R, and rewritable or dual-layer discs are refused.");
        }

        format.ClientName = "HoloDisc";
        try { format.ForceMediaToBeClosed = true; } catch { /* older IMAPI builds omit it */ }
        try { format.BurnVerificationLevel = 0; } catch { /* verification would re-read and is not wanted */ }

        Emit(new { type = "start", media, physical, name = MediaName(physical), iso });
        var hr = SHCreateStreamOnFileEx(iso, StgmRead | StgmShareDenyWrite, 0, false, null, out var stream);
        if (hr != 0) return Fail($"opening the image failed (0x{hr:X8})");
        try
        {
            format.Write(stream);
        }
        finally
        {
            Marshal.ReleaseComObject(stream);
        }
        Emit(new { type = "done", media });
        return 0;
    }

    private static bool Accepts(string media, int physical) => media.ToLowerInvariant() switch
    {
        "bd" or "bd-r" or "bdr" => physical == MediaBdR,
        "dvd" or "dvd+r" or "dvd-r" or "dvdr" => physical is MediaDvdPlusR or MediaDvdDashR,
        "cd" or "cd-r" or "cdr" => physical == MediaCdr,
        _ => false,
    };

    private static string MediaName(int physical) => physical switch
    {
        MediaCdr => "CD-R",
        0x3 => "CD-RW",
        MediaDvdPlusR => "DVD+R",
        0x7 => "DVD+RW",
        0x8 => "DVD+R DL",
        MediaDvdDashR => "DVD-R",
        0xA => "DVD-RW",
        0xB => "DVD-R DL",
        MediaBdR => "BD-R",
        0x13 => "BD-RE",
        _ => $"IMAPI type {physical}",
    };

    private static string[] Paths(dynamic recorder)
    {
        try
        {
            var raw = recorder.VolumePathNames;
            if (raw is string[] texts) return texts;
            if (raw is System.Collections.IEnumerable items)
                return items.Cast<object>().Select(item => item.ToString() ?? "").Where(item => item.Length > 0).ToArray();
        }
        catch
        {
            /* a drive with no mounted volume leaves this empty */
        }
        return [];
    }

    private static dynamic Create(string progId)
    {
        var type = Type.GetTypeFromProgID(progId, throwOnError: true);
        return Activator.CreateInstance(type!) ?? throw new InvalidOperationException($"IMAPI2 did not create {progId}");
    }

    private static void Emit(object value) => Console.WriteLine(System.Text.Json.JsonSerializer.Serialize(value));

    private static int Fail(string message)
    {
        Emit(new { type = "error", message });
        Console.Error.WriteLine(message);
        return 1;
    }
}
