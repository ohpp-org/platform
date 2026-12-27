using System.Net;
using System.IdentityModel.Tokens.Jwt;
using System.Security.Cryptography;
using Microsoft.IdentityModel.Tokens;
using System.Text;
using System.Text.Json;
using FluentAssertions;
using OHPP.Domain.Auth;
using OHPP.Infrastructure.Keycloak;
using Xunit;

namespace OHPP.Tests.Unit.Auth;

/// <summary>
/// Unit tests for the Keycloak identity broker. A stub HttpMessageHandler stands
/// in for Keycloak so we assert the broker's behaviour (which endpoints it calls,
/// how it maps provider responses to Results) without a live server.
/// </summary>
public sealed class KeycloakIdentityBrokerTests
{
    private static KeycloakOptions Options() => new()
    {
        Authority = "http://kc:8080/realms/ohpp",
        ServerBaseUrl = "http://kc:8080",
        Realm = "ohpp",
        TokenClientId = "ohpp-portal",
        AdminUsername = "admin",
        AdminPassword = "admin",
    };

    // A minimal unsigned JWT with the given sub, for the broker's sub extraction.
    private static string JwtWithSub(string sub)
    {
        static string B64Url(string s)
        {
            var b = Convert.ToBase64String(Encoding.UTF8.GetBytes(s));
            return b.TrimEnd('=').Replace('+', '-').Replace('/', '_');
        }
        return $"{B64Url("{\"alg\":\"none\"}")}.{B64Url($"{{\"sub\":\"{sub}\"}}")}.";
    }

    private static HttpClient Client(Func<HttpRequestMessage, string, HttpResponseMessage> handler)
        => new(new StubHandler(handler));

    [Fact]
    public async Task Register_creates_user_then_returns_tokens()
    {
        var usernames = new HashSet<string>();
        var opts = Options();
        var client = Client((req, body) =>
        {
            var path = req.RequestUri!.AbsolutePath;
            if (path.EndsWith("/token") && req.RequestUri.AbsolutePath.Contains("/master/"))
                return Json(HttpStatusCode.OK, "{\"access_token\":\"admin-token\"}");
            // User create: the broker reads the new user's id from the Location
            // header (Keycloak returns it there), then sets the password.
            if (path.EndsWith("/users") && req.Method == HttpMethod.Post)
            {
                var user = JsonSerializer.Deserialize<JsonElement>(body);
                var username = user.GetProperty("username").GetString()!;
                Guid.TryParseExact(username, "N", out _).Should().BeTrue();
                usernames.Add(username).Should().BeTrue();
                user.GetProperty("email").GetString().Should().Be("alice+test@example.com");
                user.GetProperty("firstName").GetString().Should().Be("OHPP");
                user.GetProperty("lastName").GetString().Should().Be("User");
                user.TryGetProperty("emailVerified", out _).Should().BeFalse();

                var resp = new HttpResponseMessage(HttpStatusCode.Created);
                resp.Headers.Location = new Uri(
                    "http://kc:8080/admin/realms/ohpp/users/user-123");
                return resp;
            }
            // Password set via the dedicated reset-password endpoint.
            if (path.EndsWith("/reset-password") && req.Method == HttpMethod.Put)
                return new HttpResponseMessage(HttpStatusCode.NoContent);
            if (path.EndsWith("/token"))
            {
                body.Split('&').Should().Contain("username=alice%2Btest%40example.com");
                return Json(HttpStatusCode.OK,
                    $"{{\"access_token\":\"{JwtWithSub("user-123")}\",\"refresh_token\":\"r\",\"expires_in\":300}}");
            }
            return new HttpResponseMessage(HttpStatusCode.NotFound);
        });
        var broker = new KeycloakIdentityBroker(opts, client);

        var request = new RegisterRequest("alice+test@example.com", "pw12345");
        var result = await broker.RegisterAsync(request);
        result.Value.Should().Be(new BrokeredAuth(JwtWithSub("user-123"), "r", 300, "user-123"));

        await broker.RegisterAsync(request);
        usernames.Should().HaveCount(2);
    }

    [Fact]
    public async Task Register_maps_keycloak_conflict_to_Conflict()
    {
        var opts = Options();
        var client = Client((req, _) =>
        {
            var path = req.RequestUri!.AbsolutePath;
            if (path.Contains("/master/") && path.EndsWith("/token"))
                return Json(HttpStatusCode.OK, "{\"access_token\":\"admin-token\"}");
            if (path.EndsWith("/users"))
                return new HttpResponseMessage(HttpStatusCode.Conflict);
            return new HttpResponseMessage(HttpStatusCode.NotFound);
        });
        var broker = new KeycloakIdentityBroker(opts, client);

        var result = await broker.RegisterAsync(
            new RegisterRequest("bob@example.com", "pw12345"));

        result.IsFailure.Should().BeTrue();
        result.Error!.Code.Should().Be("CONFLICT");
    }

    [Fact]
    public async Task Authenticate_maps_bad_credentials_to_Unauthorized()
    {
        var opts = Options();
        var client = Client((_, _) => Json(HttpStatusCode.Unauthorized, "{\"error\":\"invalid_grant\"}"));
        var broker = new KeycloakIdentityBroker(opts, client);

        var result = await broker.AuthenticateAsync(new AuthenticateRequest("x@example.com", "wrong"));

        result.IsFailure.Should().BeTrue();
        result.Error!.Code.Should().Be("UNAUTHORIZED");
    }

    [Theory]
    [InlineData("alice", "password")]
    [InlineData("@example.com", "password")]
    [InlineData("alice@example..com", "password")]
    [InlineData("alice@example.com\n", "password")]
    [InlineData("a@@example.com", "password")]
    [InlineData("Alice <alice@example.com>", "password")]
    [InlineData("alice @example.com", "password")]
    [InlineData("alice@example.com", "   ")]
    [InlineData("", "")]
    public async Task Invalid_credentials_are_rejected_without_contacting_Keycloak(string email, string password)
    {
        var client = Client((_, _) => throw new InvalidOperationException("Unexpected provider call"));
        var broker = new KeycloakIdentityBroker(Options(), client);

        var registration = await broker.RegisterAsync(new RegisterRequest(email, password));
        var login = await broker.AuthenticateAsync(new AuthenticateRequest(email, password));

        registration.Error!.Code.Should().Be("VALIDATION_ERROR");
        login.Error!.Code.Should().Be("VALIDATION_ERROR");
    }

    [Theory]
    [InlineData("opaque")]
    [InlineData("e30.e30.")]
    [InlineData("e30.eyJzdWIiOiIgIn0.")]
    public async Task Login_and_refresh_fail_without_a_nonblank_subject(string token)
    {
        var client = Client((_, _) => Json(HttpStatusCode.OK, JsonSerializer.Serialize(new { access_token = token })));
        var broker = new KeycloakIdentityBroker(Options(), client);

        var login = await broker.AuthenticateAsync(new AuthenticateRequest("a@example.com", "pw"));
        var refresh = await broker.RefreshAsync("refresh");

        login.Error!.Code.Should().Be("UNAUTHORIZED");
        refresh.Error!.Code.Should().Be("UNAUTHORIZED");
    }

    [Fact]
    public async Task Hosted_setup_uses_only_a_short_lived_mailbox_action()
    {
        var opts = Options();
        opts.RequireVerifiedEmail = true;
        var calls = new List<string>();
        var broker = new KeycloakIdentityBroker(opts, Client((req, body) =>
        {
            calls.Add(req.RequestUri!.PathAndQuery);
            if (calls.Count == 1) return Json(HttpStatusCode.OK, "{\"access_token\":\"admin-token\"}");
            if (calls.Count == 2)
            {
                body.Should().NotContain("credentials");
                var result = new HttpResponseMessage(HttpStatusCode.Created);
                result.Headers.Location = new Uri("https://issuer/admin/realms/ohpp/users/123");
                return result;
            }
            req.Method.Should().Be(HttpMethod.Put);
            body.Should().Be("[\"VERIFY_EMAIL\",\"UPDATE_PASSWORD\"]");
            return new HttpResponseMessage(HttpStatusCode.NoContent);
        }));
        (await broker.SendSetupAsync("person@example.org", true)).Should().BeTrue();
        calls.Last().Should().Be("/admin/realms/ohpp/users/123/execute-actions-email?lifespan=900");
        calls.Should().HaveCount(3);
        (await broker.RegisterAsync(new RegisterRequest("person@example.org", "wrong"))).IsFailure.Should().BeTrue();
        calls.Should().HaveCount(3);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Individual_mail_delivery_failures_do_not_reveal_an_account(bool conflict)
    {
        var opts = Options();
        opts.RequireVerifiedEmail = true;
        var broker = new KeycloakIdentityBroker(opts, Client((req, _) =>
        {
            if (req.RequestUri!.AbsolutePath.EndsWith("/token"))
                return Json(HttpStatusCode.OK, "{\"access_token\":\"admin-token\"}");
            if (req.Method == HttpMethod.Post) return new HttpResponseMessage(HttpStatusCode.Conflict);
            if (req.Method == HttpMethod.Get)
                return Json(HttpStatusCode.OK, "[{\"id\":\"123\",\"email\":\"p@example.org\",\"enabled\":true}]");
            return new HttpResponseMessage(HttpStatusCode.BadGateway);
        }));
        (await broker.SendSetupAsync("p@example.org", conflict)).Should().BeTrue();
    }

    [Theory]
    [InlineData("[]")]
    [InlineData("[{\"email\":\"other@example.org\",\"id\":\"wrong\"}]")]
    public async Task Recovery_does_not_disclose_unknown_users_or_reset_partial_matches(string lookup)
    {
        var opts = Options();
        opts.RequireVerifiedEmail = true;
        var broker = new KeycloakIdentityBroker(opts, Client((req, _) =>
        {
            if (req.RequestUri!.AbsolutePath.EndsWith("/token"))
                return Json(HttpStatusCode.OK, "{\"access_token\":\"admin-token\"}");
            req.Method.Should().Be(HttpMethod.Get);
            req.RequestUri.Query.Should().Contain("exact=true").And.Contain("person%2Btag%40example.org");
            return Json(HttpStatusCode.OK, lookup);
        }));
        (await broker.SendSetupAsync("person+tag@example.org", false)).Should().BeTrue();
    }

    [Theory]
    [InlineData(null)]
    [InlineData("email_verified")]
    [InlineData("email")]
    [InlineData("iss")]
    [InlineData("aud")]
    [InlineData("azp")]
    [InlineData("typ")]
    [InlineData("sub")]
    [InlineData("iat")]
    [InlineData("exp")]
    public async Task Hosted_login_and_refresh_validate_signed_access_token_claims(string? invalid)
    {
        var opts = Options();
        opts.RequireVerifiedEmail = true;
        opts.Authority = "https://issuer.org/realms/ohpp";
        opts.Audience = "platform";
        opts.ValidateAudience = true;
        using var key = RSA.Create(2048);
        var secret = new RsaSecurityKey(key) { KeyId = "test" };
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var payload = new JwtPayload
        {
            ["sub"] = "person", ["email"] = "person@example.org", ["email_verified"] = true,
            ["iss"] = opts.Authority, ["aud"] = opts.Audience, ["azp"] = opts.TokenClientId,
            ["typ"] = "Bearer", ["iat"] = now, ["exp"] = now + 300
        };
        if (invalid != null) payload[invalid] = invalid switch
        {
            "email_verified" => false, "email" or "sub" => " ", "typ" => "ID",
            "iat" => now + 301, "exp" => now + 301, _ => "untrusted"
        };
        var header = new JwtHeader(new SigningCredentials(secret, SecurityAlgorithms.RsaSha256));
        var access = new JwtSecurityTokenHandler().WriteToken(new JwtSecurityToken(header, payload));
        var publicKey = JsonWebKeyConverter.ConvertFromRSASecurityKey(new RsaSecurityKey(key.ExportParameters(false)) { KeyId = secret.KeyId });
        var broker = new KeycloakIdentityBroker(opts, Client((req, _) =>
            Json(HttpStatusCode.OK, req.RequestUri!.AbsolutePath.EndsWith("/certs")
                ? JsonSerializer.Serialize(new { keys = new[] { publicKey } })
                : JsonSerializer.Serialize(new { access_token = access, refresh_token = "r" }))));
        var login = await broker.AuthenticateAsync(new AuthenticateRequest("person@example.org","pw"));
        login.IsSuccess.Should().Be(invalid == null);
        (await broker.RefreshAsync("r")).IsSuccess.Should().Be(invalid == null);
    }

    private static HttpResponseMessage Json(HttpStatusCode code, string body)
        => new(code) { Content = new StringContent(body, Encoding.UTF8, "application/json") };

    private sealed class StubHandler : HttpMessageHandler
    {
        private readonly Func<HttpRequestMessage, string, HttpResponseMessage> _handler;
        public StubHandler(Func<HttpRequestMessage, string, HttpResponseMessage> handler) => _handler = handler;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => _handler(request, request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancellationToken));
    }
}
