using System.Text;
using System.Text.Json.Nodes;

namespace Swavo.Core;

/// <summary>A readable file that can be offered to a peer. Streams from disk; never loads a whole file into memory.</summary>
public interface ITransferSource
{
    string Name { get; }
    string RelPath { get; }
    long Size { get; }
    long Mtime { get; }
    string Ref { get; }
    Stream Open(long offset = 0);
}

public sealed class FileSource : ITransferSource
{
    private readonly string _path;
    public string RelPath { get; }
    public FileSource(string path, string? relPath = null)
    {
        _path = Path.GetFullPath(path);
        RelPath = relPath ?? Path.GetFileName(path);
    }
    public string Name => Path.GetFileName(_path);
    public long Size => new FileInfo(_path).Length;
    public long Mtime => new DateTimeOffset(File.GetLastWriteTimeUtc(_path)).ToUnixTimeMilliseconds();
    public string Ref => _path;

    public Stream Open(long offset = 0)
    {
        var fs = new FileStream(_path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16, FileOptions.SequentialScan);
        if (offset > 0) fs.Seek(offset, SeekOrigin.Begin);
        return fs;
    }
}

public interface IGalleryProvider
{
    GalleryPage List(int offset, int limit, string? query);
    byte[]? Thumb(string mediaId, int px);
    List<ITransferSource> Resolve(IEnumerable<string> ids) => new();
}

public interface IMoveProvider
{
    List<MoveCategory> Categories();
    MoveItemsPage Items(string category, int offset, int limit);
    List<ITransferSource> Resolve(IEnumerable<MoveRef> refs);
}

public static class FileExpansion
{
    /// <summary>Expands files and folders into transfer sources with folder-relative paths.</summary>
    public static List<ITransferSource> Expand(IEnumerable<string> paths)
    {
        var list = new List<ITransferSource>();
        foreach (var p in paths)
        {
            if (Directory.Exists(p))
            {
                var dir = new DirectoryInfo(p);
                var root = dir.Name;
                foreach (var f in dir.EnumerateFiles("*", SearchOption.AllDirectories))
                {
                    var rel = root + "/" + Path.GetRelativePath(p, f.FullName).Replace('\\', '/');
                    list.Add(new FileSource(f.FullName, rel));
                }
            }
            else if (File.Exists(p))
            {
                list.Add(new FileSource(p, Path.GetFileName(p)));
            }
        }
        return list;
    }

    public static List<ITransferSource> Expand(IEnumerable<FileInfo> files) => Expand(files.Select(f => f.FullName));
}

/// <summary>Folder-backed gallery provider, used by the CLI and tests to stand in for Android's MediaStore.</summary>
public sealed class FsGallery : IGalleryProvider
{
    private readonly string _root;
    private static readonly Dictionary<string, string> Exts = new(StringComparer.OrdinalIgnoreCase)
    {
        ["jpg"] = "photo", ["jpeg"] = "photo", ["png"] = "photo", ["gif"] = "photo", ["webp"] = "photo",
        ["mp4"] = "video", ["mkv"] = "video", ["webm"] = "video", ["mov"] = "video",
    };

    public FsGallery(string root) { _root = root; }

    private List<FileInfo> All()
    {
        if (!Directory.Exists(_root)) return new();
        return Directory.EnumerateFiles(_root, "*", SearchOption.AllDirectories)
            .Select(p => new FileInfo(p)).Where(f => Exts.ContainsKey(f.Extension.TrimStart('.')))
            .OrderByDescending(f => f.LastWriteTimeUtc).ToList();
    }

    public GalleryPage List(int offset, int limit, string? query)
    {
        var files = All();
        if (!string.IsNullOrWhiteSpace(query)) files = files.Where(f => f.Name.Contains(query, StringComparison.OrdinalIgnoreCase)).ToList();
        var page = files.Skip(Math.Max(0, offset)).Take(Math.Clamp(limit, 1, 500)).ToList();
        return new GalleryPage(files.Count, page.Select(f => new GalleryItem(
            f.FullName, f.Name, Exts[f.Extension.TrimStart('.')], f.Length, new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeMilliseconds())).ToList());
    }

    public byte[]? Thumb(string mediaId, int px)
    {
        if (!File.Exists(mediaId)) return null;
        using var fs = File.OpenRead(mediaId);
        var buf = new byte[(int)Math.Min(fs.Length, 32_768)];
        fs.ReadExactly(buf);
        return buf;
    }

    public List<ITransferSource> Resolve(IEnumerable<string> ids) =>
        ids.Where(File.Exists).Select(id => (ITransferSource)new FileSource(id, "Gallery/" + Path.GetFileName(id))).ToList();
}

/// <summary>Folder-backed MOVE provider for the CLI and tests.</summary>
public sealed class FsMove : IMoveProvider
{
    private readonly string _root;
    private static readonly (string Id, string Title, HashSet<string> Exts)[] Cats =
    {
        ("photos", "Photos", new(StringComparer.OrdinalIgnoreCase) { "jpg", "jpeg", "png", "gif", "webp", "heic" }),
        ("videos", "Videos", new(StringComparer.OrdinalIgnoreCase) { "mp4", "mkv", "webm", "mov", "3gp" }),
        ("documents", "Documents", new(StringComparer.OrdinalIgnoreCase) { "pdf", "doc", "docx", "txt", "md", "xls", "xlsx", "ppt", "pptx", "odt" }),
        ("downloads", "Downloads", new(StringComparer.OrdinalIgnoreCase) { "zip", "apk", "tar", "gz", "iso" }),
        ("audio", "Audio recordings", new(StringComparer.OrdinalIgnoreCase) { "m4a", "amr", "ogg" }),
        ("music", "Music", new(StringComparer.OrdinalIgnoreCase) { "mp3", "flac", "wav", "aac" }),
        ("other", "Other files", new(StringComparer.OrdinalIgnoreCase) { "*" }),
    };

    public FsMove(string root) { _root = root; }

    private List<FileInfo> FilesFor(string cat)
    {
        if (!Directory.Exists(_root)) return new();
        return Directory.EnumerateFiles(_root, "*", SearchOption.AllDirectories).Select(p => new FileInfo(p))
            .Where(f => Classify(f) == cat).OrderBy(f => f.FullName).ToList();
    }

    private static string Classify(FileInfo f)
    {
        var ext = f.Extension.TrimStart('.');
        var parent = f.Directory?.Name.ToLowerInvariant() ?? "";
        foreach (var (id, _, exts) in Cats)
        {
            if (id == "other") continue;
            if (id == "audio" && parent.Contains("record")) return "audio";
            if (id == "music" && !exts.Contains(ext)) continue;
            if (exts.Contains(ext)) return id;
        }
        return "other";
    }

    private static string Title(string cat) => Cats.FirstOrDefault(c => c.Id == cat).Title ?? cat;

    private string RelFor(string cat, FileInfo f)
    {
        var sub = Path.GetRelativePath(_root, f.FullName).Replace('\\', '/');
        return $"{Title(cat)}/{sub}";
    }

    public List<MoveCategory> Categories() => Cats.Select(c =>
    {
        var fs = FilesFor(c.Id);
        return new MoveCategory(c.Id, c.Title, fs.Count, fs.Sum(f => f.Length));
    }).ToList();

    public MoveItemsPage Items(string category, int offset, int limit)
    {
        var fs = FilesFor(category);
        var page = fs.Skip(Math.Max(0, offset)).Take(Math.Clamp(limit, 1, 1000)).ToList();
        return new MoveItemsPage(fs.Count, page.Select(f => new MoveItem(f.FullName, f.Name, RelFor(category, f), f.Length,
            new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeMilliseconds())).ToList());
    }

    public List<ITransferSource> Resolve(IEnumerable<MoveRef> refs)
    {
        var list = new List<ITransferSource>();
        foreach (var r in refs)
        {
            if (File.Exists(r.Id)) list.Add(new FileSource(r.Id, RelFor(r.Category, new FileInfo(r.Id))));
        }
        return list;
    }
}
