using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace Swavo.Core;

/// <summary>
/// All cryptography used by SWAVO on Windows. Pure .NET BCL.
/// Mirror: android/core/src/main/kotlin/app/swavo/core/Crypto.kt. Wire values must match exactly.
/// </summary>
public static class Crypto
{
    public static string B64(byte[] bytes) => Convert.ToBase64String(bytes);
    public static byte[] UnB64(string s) => Convert.FromBase64String(s);

    public static string Hex(byte[] bytes) => Convert.ToHexString(bytes).ToLowerInvariant();

    public static byte[] Unhex(string s)
    {
        if (s.Length % 2 != 0) throw new ArgumentException("bad hex");
        return Convert.FromHexString(s);
    }

    public static byte[] Random(int n) => RandomNumberGenerator.GetBytes(n);
    public static string RandomHex(int n) => Hex(Random(n));

    public static byte[] Sha256(byte[] data) => SHA256.HashData(data);
    public static string Sha256Hex(byte[] data) => Hex(Sha256(data));

    public static byte[] Hmac(byte[] key, byte[] data) => HMACSHA256.HashData(key, data);
    public static string HmacHex(byte[] key, byte[] data) => Hex(Hmac(key, data));
    public static string HmacHex(byte[] key, string data) => HmacHex(key, Encoding.UTF8.GetBytes(data));

    /// <summary>HKDF-SHA256 (RFC 5869).</summary>
    public static byte[] Hkdf(byte[] ikm, byte[] salt, byte[] info, int len = 32)
    {
        var prk = Hmac(salt.Length == 0 ? new byte[32] : salt, ikm);
        using var outMs = new MemoryStream();
        var t = Array.Empty<byte>();
        var counter = 1;
        while (outMs.Length < len)
        {
            var input = new byte[t.Length + info.Length + 1];
            Buffer.BlockCopy(t, 0, input, 0, t.Length);
            Buffer.BlockCopy(info, 0, input, t.Length, info.Length);
            input[^1] = (byte)counter;
            t = Hmac(prk, input);
            outMs.Write(t, 0, t.Length);
            counter++;
        }
        return outMs.ToArray().AsSpan(0, len).ToArray();
    }

    public static bool ConstEq(byte[] a, byte[] b) => CryptographicOperations.FixedTimeEquals(a, b);
    public static bool ConstEqStr(string a, string b) => ConstEq(Encoding.UTF8.GetBytes(a), Encoding.UTF8.GetBytes(b));

    public static string Fingerprint(byte[] certDer) => Sha256Hex(certDer);

    public static ECDsa NewEcdsa()
    {
        var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        return key;
    }

    public static ECDiffieHellman NewEcdh() => ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);

    /// <summary>ECDH shared secret from an SPKI-encoded peer public key (P-256).</summary>
    public static byte[] Ecdh(ECDiffieHellman own, string peerSpkiBase64)
    {
        using var peer = ECDiffieHellman.Create();
        peer.ImportSubjectPublicKeyInfo(UnB64(peerSpkiBase64), out _);
        return own.DeriveRawSecretAgreement(peer.PublicKey); // raw x-coordinate, same bytes as JCA ECDH
    }

    public static byte[] Sha256File(string path)
    {
        using var fs = File.OpenRead(path);
        return SHA256.HashData(fs);
    }
}

public sealed class Identity
{
    public string DeviceId { get; }
    public string Name { get; set; }
    public string Platform { get; }
    public ECDsa Key { get; }
    public byte[] CertDer { get; }
    public string Fingerprint { get; }

    public Identity(string deviceId, string name, string platform, ECDsa key, byte[] certDer)
    {
        DeviceId = deviceId; Name = name; Platform = platform; Key = key; CertDer = certDer;
        Fingerprint = Crypto.Fingerprint(certDer);
    }

    public DeviceInfo DeviceInfo() => new(DeviceId, Name, Platform);

    /// <summary>Certificate with private key in a form SslStream accepts on Windows.</summary>
    public X509Certificate2 BuildTlsCert()
    {
        using var certOnly = new X509Certificate2(CertDer);
        using var withKey = certOnly.CopyWithPrivateKey(Key);
        var pfx = withKey.Export(X509ContentType.Pfx);
        return new X509Certificate2(pfx, (string?)null, X509KeyStorageFlags.Exportable);
    }

    public static Identity Create(string platform, string name)
    {
        var key = Crypto.NewEcdsa();
        var req = new CertificateRequest($"CN=SWAVO {platform} device", key, HashAlgorithmName.SHA256);
        using var cert = req.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(20));
        var der = cert.Export(X509ContentType.Cert);
        return new Identity(Guid.NewGuid().ToString(), name, platform, key, der);
    }
}
