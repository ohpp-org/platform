using System.Net;
using System.Net.Sockets;

namespace OHPP.Infrastructure.DotNet.Http;

public sealed class ProductionAppIdResolver : IAppIdResolver
{
    public string ResolveBaseUrl(string appId)
    {
        if (!IsPublicName(appId)) throw new ArgumentException("Expected a public requester domain.");
        return $"https://{appId}";
    }

    public static bool IsPublicName(string host)
    {
        if (Uri.CheckHostName(host) != UriHostNameType.Dns || host.Length > 253 ||
            !host.Contains('.') || host.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-' && c != '.'))
            return false;
        var last = host.Split('.')[^1].ToLowerInvariant();
        return last.Length >= 2 && char.IsAsciiLetter(last[0]) &&
            last is not ("local" or "internal" or "localhost" or "test" or "example" or "invalid" or "onion" or "arpa");
    }

    private static readonly IPNetwork[] Excluded = new[]
    {
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16",
        "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24",
        "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24",
        "224.0.0.0/4", "240.0.0.0/4", "2001::/23", "2001:db8::/32", "2002::/16", "3fff::/20"
    }.Select(IPNetwork.Parse).ToArray();

    public static bool IsPublic(IPAddress address) =>
        (address.AddressFamily == AddressFamily.InterNetwork || IPNetwork.Parse("2000::/3").Contains(address))
        && !Excluded.Any(network => network.Contains(address));

    // Validate at connection time and connect directly to the checked address.
    // TLS still authenticates the original domain. Never use a proxy or redirect.
    public static HttpMessageHandler RequesterTransport() => new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        UseProxy = false,
        ConnectTimeout = TimeSpan.FromSeconds(10),
        ConnectCallback = async (context, ct) =>
        {
            var target = context.DnsEndPoint;
            if (context.InitialRequestMessage.RequestUri?.Scheme != "https" || target.Port != 443 ||
                !IsPublicName(target.Host)) throw new HttpRequestException("Invalid destination.");
            var addresses = await Dns.GetHostAddressesAsync(target.Host, ct);
            if (addresses.Length == 0 || !addresses.All(IsPublic))
                throw new HttpRequestException("Invalid requester address.");
            var socket = new Socket(SocketType.Stream, ProtocolType.Tcp);
            try
            {
                await socket.ConnectAsync(addresses, target.Port, ct);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        }
    };
}
