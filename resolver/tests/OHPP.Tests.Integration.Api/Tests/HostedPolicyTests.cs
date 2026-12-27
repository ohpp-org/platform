using Microsoft.Extensions.Configuration;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using OHPP.Presentation.Api;
using Xunit;

namespace OHPP.Tests.Integration.Api.Tests;

public class HostedPolicyTests
{
    private static ConfigurationManager Settings() => new()
    {
        ["Resolver:BaseUrl"] = "https://app.operator.org",
        ["Resolver:ExpectedSigningKeyId"] = "existing-key",
        ["Resolver:EncryptionKey"] = Convert.ToBase64String(System.Security.Cryptography.RandomNumberGenerator.GetBytes(32)),
        ["Auth:Provider"] = "Keycloak",
        ["Auth:Keycloak:Authority"] = "https://accounts.operator.org/realms/primary",
        ["Auth:Keycloak:Realm"] = "primary",
        ["Auth:Keycloak:Audience"] = "app",
        ["Auth:Keycloak:TokenClientId"] = "portal",
        ["Auth:Keycloak:RequireVerifiedEmail"] = "true",
        ["Auth:Keycloak:AdminClientId"] = "registration",
        ["Auth:Keycloak:AdminClientSecret"] = Guid.NewGuid().ToString("N"),
        ["ConnectionStrings:PostgreSQL"] = $"Host=db.internal;Database=provider;Username=app;Password={Guid.NewGuid():N};SSL Mode=VerifyFull"
    };

    [Fact]
    public void Signing_material_requires_a_usable_private_key_and_matching_P256_public_key()
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        using var other = ECDsa.Create(ECCurve.NamedCurves.nistP384);
        var publicKey = key.ExportSubjectPublicKeyInfoPem();
        HostedPolicy.VerifyKey(key.ExportPkcs8PrivateKeyPem(), publicKey);
        Assert.ThrowsAny<CryptographicException>(() => HostedPolicy.VerifyKey(publicKey, publicKey));
        Assert.ThrowsAny<CryptographicException>(() => HostedPolicy.VerifyKey(key.ExportPkcs8PrivateKeyPem(), key.ExportPkcs8PrivateKeyPem()));
        Assert.ThrowsAny<CryptographicException>(() => HostedPolicy.VerifyKey(key.ExportPkcs8PrivateKeyPem(), publicKey + key.ExportPkcs8PrivateKeyPem()));
        Assert.ThrowsAny<CryptographicException>(() => HostedPolicy.VerifyKey(key.ExportPkcs8PrivateKeyPem(), other.ExportSubjectPublicKeyInfoPem()));
        Assert.ThrowsAny<CryptographicException>(() => HostedPolicy.VerifyKey(other.ExportPkcs8PrivateKeyPem(), other.ExportSubjectPublicKeyInfoPem()));
    }

    [Theory]
    [InlineData("Operator", "resolver", true)]
    [InlineData("OHPP Dev Intermediate CA", "resolver", false)]
    [InlineData("Operator", "localhost", false)]
    [InlineData("Operator", "elsewhere", false)]
    public void Hosted_tls_excludes_local_identities(string name, string host, bool allowed)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var request = new CertificateRequest($"CN={name}", key, HashAlgorithmName.SHA256);
        var san = new SubjectAlternativeNameBuilder();
        san.AddDnsName(host);
        if (host == "localhost") san.AddDnsName("resolver");
        request.CertificateExtensions.Add(san.Build());
        var now = DateTimeOffset.UtcNow;
        using var certificate = request.CreateSelfSigned(now.AddMinutes(-1), now.AddMinutes(1));
        if (allowed) HostedPolicy.VerifyTls(certificate);
        else Assert.Throws<InvalidOperationException>(() => HostedPolicy.VerifyTls(certificate));
    }

    [Theory]
    [InlineData("Resolver:BaseUrl", "http://app.operator.org")]
    [InlineData("Resolver:BaseUrl", "https://resolver.dev.test")]
    [InlineData("Resolver:EncryptionKey", "sample")]
    [InlineData("Resolver:ExpectedSigningKeyId", "")]
    [InlineData("Auth:Provider", "Firebase")]
    [InlineData("Auth:Keycloak:AdminUsername", "admin")]
    [InlineData("Auth:Keycloak:AdminClientSecret", "")]
    [InlineData("Auth:Keycloak:ServerBaseUrl", "http://localhost")]
    [InlineData("Auth:Keycloak:Authority", "https://accounts.operator.org/realms/other")]
    [InlineData("Auth:Keycloak:RequireVerifiedEmail", "false")]
    [InlineData("Auth:Keycloak:Audience", "")]
    [InlineData("Auth:Keycloak:ActionLifetimeSeconds", "901")]
    [InlineData("Features:ProtocolLab", "true")]
    [InlineData("Features:StrictLabResolver", "true")]
    [InlineData("Startup:SkipDatabaseInitialization", "true")]
    [InlineData("Startup:ContractGeneration", "true")]
    [InlineData("Resolver:AppIdOverrides:requester.org", "https://override.org")]
    [InlineData("ConnectionStrings:PostgreSQL", "Host=localhost;Database=provider;Username=app;Password=password")]
    public void Refuses_incomplete_or_development_settings(string key, string value)
    {
        var settings = Settings();
        HostedPolicy.Validate(settings);
        settings[key] = value;
        Assert.Throws<InvalidOperationException>(() => HostedPolicy.Validate(settings));
    }
}
