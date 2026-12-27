using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using Npgsql;
using OHPP.Infrastructure.DotNet.Http;

namespace OHPP.Presentation.Api;

/// <summary>Every environment except the explicit local harnesses uses the hosted boundary.</summary>
public static class HostedPolicy
{
    public static bool Required(IHostEnvironment env) =>
        !(env.IsDevelopment() || env.IsEnvironment("Docker") || env.IsEnvironment("Testing"));

    public static void VerifyKey(string privatePem, string publicPem)
    {
        if (!PemEncoding.TryFind(publicPem, out var fields) ||
            publicPem[fields.Label] != "PUBLIC KEY" || publicPem[fields.Location] != publicPem.Trim())
            throw new CryptographicException("Expected a public signing key.");
        using var signing = ECDsa.Create();
        using var verification = ECDsa.Create();
        signing.ImportFromPem(privatePem);
        verification.ImportFromPem(publicPem);
        var probe = RandomNumberGenerator.GetBytes(32);
        if (signing.ExportParameters(false).Curve.Oid.Value != ECCurve.NamedCurves.nistP256.Oid.Value ||
            !verification.VerifyData(probe, signing.SignData(probe, HashAlgorithmName.SHA256), HashAlgorithmName.SHA256))
            throw new CryptographicException("Hosted signing key mismatch.");
    }

    public static void VerifyTls(X509Certificate2 cert)
    {
        if (!cert.HasPrivateKey || cert.NotAfter.ToUniversalTime() <= DateTime.UtcNow ||
            cert.NotBefore.ToUniversalTime() > DateTime.UtcNow ||
            cert.Issuer.Contains("OHPP Dev", StringComparison.OrdinalIgnoreCase) ||
            cert.MatchesHostname("localhost") || cert.MatchesHostname("127.0.0.1") ||
            !cert.MatchesHostname("resolver"))
            throw new InvalidOperationException("Expected the operator's current Resolver TLS certificate.");
    }

    public static void Validate(IConfiguration settings)
    {
        static void Require(bool value, string name)
        {
            if (!value) throw new InvalidOperationException($"Hosted configuration rejected ({name}).");
        }
        static bool Origin(string? value, string path = "/") =>
            Uri.TryCreate(value, UriKind.Absolute, out var url) && url.Scheme == "https" &&
            ProductionAppIdResolver.IsPublicName(url.Host) && url.UserInfo == "" &&
            url.AbsolutePath == path && url.Query == "" && url.Fragment == "" &&
            value.TrimEnd('/') == url.GetLeftPart(UriPartial.Path).TrimEnd('/');
        static bool Identifier(string? value) => !string.IsNullOrWhiteSpace(value)
            && value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_');
        static bool Secret(string? value) => value is { Length: >= 20 } && value.Distinct().Count() >= 8;

        Require(!settings.GetValue<bool>("Features:ProtocolLab") && !settings.GetValue<bool>("Features:StrictLabResolver") &&
            !settings.GetValue<bool>("Startup:SkipDatabaseInitialization") && !settings.GetValue<bool>("Startup:ContractGeneration") &&
            !settings.GetSection("Resolver:AppIdOverrides").Exists() && !settings.GetSection("Kestrel:Endpoints").Exists() &&
            !settings.GetValue<bool>("Resolver:E2EUserRateLimit"), "development switches");
        Require(Origin(settings["Resolver:BaseUrl"]), "provider origin");
        Require(!string.IsNullOrWhiteSpace(settings["Resolver:ExpectedSigningKeyId"]), "signing key id");
        var secret = settings["Resolver:EncryptionKey"];
        Require(Secret(secret) && Convert.TryFromBase64String(secret!, new byte[32], out var count) && count == 32,
            "key encryption");
        var identity = settings.GetSection("Auth:Keycloak");
        var realm = identity["Realm"];
        Require(settings["Auth:Provider"] == "Keycloak" && Identifier(realm) && realm != "master" &&
            Origin(identity["Authority"], $"/realms/{realm}") &&
            (identity["ServerBaseUrl"] is null || Origin(identity["ServerBaseUrl"])) &&
            Identifier(identity["TokenClientId"]) && !string.IsNullOrWhiteSpace(identity["Audience"]) &&
            identity.GetValue<bool>("RequireVerifiedEmail") &&
            identity.GetValue("ActionLifetimeSeconds", 900) is > 0 and <= 900, "identity and verification");
        Require(string.IsNullOrEmpty(identity["AdminUsername"]) && string.IsNullOrEmpty(identity["AdminPassword"]) &&
            Identifier(identity["AdminClientId"]) && identity["AdminClientId"] != identity["TokenClientId"] &&
            Secret(identity["AdminClientSecret"]) && identity["AdminClientSecret"] != secret, "realm service account");

        NpgsqlConnectionStringBuilder db;
        try { db = new NpgsqlConnectionStringBuilder(settings.GetConnectionString("PostgreSQL") ?? ""); }
        catch (ArgumentException) { throw new InvalidOperationException("Invalid hosted database configuration."); }
        Require(!string.IsNullOrWhiteSpace(db.Host) && !string.IsNullOrWhiteSpace(db.Database) &&
            !string.IsNullOrWhiteSpace(db.Username) && db.Username != "postgres" && db.SslMode == SslMode.VerifyFull &&
            !db.IncludeErrorDetail && !db.LogParameters && Secret(db.Password) && db.Password != secret &&
            db.Password != identity["AdminClientSecret"], "database");
    }
}
