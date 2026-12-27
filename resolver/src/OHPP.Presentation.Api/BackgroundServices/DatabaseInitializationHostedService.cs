using System.Security.Cryptography;
using Microsoft.EntityFrameworkCore;
using OHPP.Domain.Attestation;
using OHPP.Domain.Shared;
using OHPP.Infrastructure.PostgreSQL;

namespace OHPP.Presentation.Api.BackgroundServices;

/// <summary>
/// Initializes the Resolver database before the web host begins accepting
/// requests. Keeping this work in an async hosted service leaves Program's
/// entry point synchronously discoverable by WebApplicationFactory.
/// </summary>
public sealed class DatabaseInitializationHostedService : IHostedService
{
    private readonly IServiceScopeFactory _scopeFactory;
    private readonly IConfiguration _configuration;

    public DatabaseInitializationHostedService(
        IServiceScopeFactory scopeFactory,
        IConfiguration configuration)
    {
        _scopeFactory = scopeFactory;
        _configuration = configuration;
    }

    public async Task StartAsync(CancellationToken cancellationToken)
    {
        if (_configuration.GetValue<bool>("Startup:SkipDatabaseInitialization"))
            return;

        using var scope = _scopeFactory.CreateScope();
        var services = scope.ServiceProvider;
        var db = services.GetRequiredService<AppDbContext>();
        if (HostedPolicy.Required(services.GetRequiredService<IHostEnvironment>()))
        {
            // Operators own schema changes, key provisioning and rotation.
            // Retired verification keys remain available in JWKS.
            var active = await db.SigningKeys.AsNoTracking().Where(k => k.IsActive).Take(2).ToListAsync(cancellationToken);
            if (active is not [{ Algorithm: "ES256" } current] ||
                current.KeyId != _configuration["Resolver:ExpectedSigningKeyId"] ||
                (await db.Database.GetPendingMigrationsAsync(cancellationToken)).Any())
                throw new InvalidOperationException("Hosted database or signing key is not ready.");
            HostedPolicy.VerifyKey(services.GetRequiredService<IKeyEncryptor>().Decrypt(current.PrivateKeyPem), current.PublicKeyPem);
            return;
        }
        await db.Database.MigrateAsync(cancellationToken);

        var keyStore = services.GetRequiredService<IKeyStore>();
        if (await keyStore.GetActiveKeyAsync(cancellationToken) is not null)
            return;

        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var keyEncryptor = services.GetRequiredService<IKeyEncryptor>();
        var clock = services.GetRequiredService<IClock>();
        await keyStore.CreateKeyAsync(new SigningKey
        {
            KeyId = $"resolver-{Guid.NewGuid():N}",
            Algorithm = "ES256",
            PublicKeyPem = key.ExportSubjectPublicKeyInfoPem(),
            PrivateKeyPem = keyEncryptor.Encrypt(key.ExportPkcs8PrivateKeyPem()),
            IsActive = true,
            CreatedAt = clock.UtcNow
        }, cancellationToken);
    }

    public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;
}
