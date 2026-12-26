using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography.X509Certificates;

namespace Swavo.Core;

public sealed class TlsConn : IDisposable
{
    public TcpClient Client { get; }
    public SslStream Ssl { get; }
    public byte[] RemoteCertDer { get; }
    public string RemoteFingerprint { get; }
    public FrameStream Frames { get; }

    public TlsConn(TcpClient client, SslStream ssl, byte[] remoteDer, string fp, FrameStream frames)
    {
        Client = client; Ssl = ssl; RemoteCertDer = remoteDer; RemoteFingerprint = fp; Frames = frames;
    }

    public string RemoteAddress => (Client.Client.RemoteEndPoint as System.Net.IPEndPoint)?.Address.ToString() ?? "";

    public void Close()
    {
        Frames.Close();
        try { Client.Close(); } catch { }
    }

    public void Dispose() => Close();
}

/// <summary>Mutual TLS with self-signed device certificates. Fingerprints are pinned at the SWAVO layer.</summary>
public static class Tls
{
    private static bool AcceptAny(object sender, X509Certificate? cert, X509Chain? chain, SslPolicyErrors errors) => true;

    private static TlsConn Wrap(TcpClient client, SslStream ssl)
    {
        var remote = ssl.RemoteCertificate ?? throw new IOException("peer did not present a certificate");
        var der = remote is X509Certificate2 c2 ? c2.RawData : new X509Certificate2(remote).RawData;
        var fp = Crypto.Fingerprint(der);
        return new TlsConn(client, ssl, der, fp, new FrameStream(ssl, ssl));
    }

    public static TlsConn StartServer(TcpClient client, Identity identity)
    {
        client.ReceiveTimeout = 10_000;
        client.SendTimeout = 10_000;
        var ssl = new SslStream(client.GetStream(), false, AcceptAny);
        ssl.AuthenticateAsServer(new SslServerAuthenticationOptions
        {
            ServerCertificate = identity.BuildTlsCert(),
            ClientCertificateRequired = true,
            EnabledSslProtocols = System.Security.Authentication.SslProtocols.Tls12 | System.Security.Authentication.SslProtocols.Tls13,
            CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
        });
        client.ReceiveTimeout = 0;
        client.SendTimeout = 0;
        return Wrap(client, ssl);
    }

    public static TlsConn Connect(string host, int port, Identity identity, int timeoutMs = 5000)
    {
        var client = new TcpClient { NoDelay = true };
        try
        {
            if (!client.ConnectAsync(host, port).Wait(timeoutMs)) throw new IOException("connect timed out");
            client.ReceiveTimeout = timeoutMs;
            client.SendTimeout = timeoutMs;
            var ssl = new SslStream(client.GetStream(), false, AcceptAny);
            ssl.AuthenticateAsClient(new SslClientAuthenticationOptions
            {
                TargetHost = host,
                ClientCertificates = new X509CertificateCollection { identity.BuildTlsCert() },
                EnabledSslProtocols = System.Security.Authentication.SslProtocols.Tls12 | System.Security.Authentication.SslProtocols.Tls13,
                CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
            });
            client.ReceiveTimeout = 0;
            client.SendTimeout = 0;
            return Wrap(client, ssl);
        }
        catch
        {
            client.Dispose();
            throw;
        }
    }
}
