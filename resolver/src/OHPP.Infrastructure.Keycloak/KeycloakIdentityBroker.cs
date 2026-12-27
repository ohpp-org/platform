using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.Logging;
using OHPP.Domain.Auth;
using OHPP.Domain.Shared;

namespace OHPP.Infrastructure.Keycloak;

/// <summary>
/// Broker registration, mailbox verification and sessions through the configured realm.
/// </summary>
public sealed class KeycloakIdentityBroker : IIdentityBroker
{
    private readonly KeycloakOptions _options;
    private readonly HttpClient _http;
    private readonly ILogger<KeycloakIdentityBroker>? _logger;

    public KeycloakIdentityBroker(KeycloakOptions options, HttpClient http, ILogger<KeycloakIdentityBroker>? logger = null)
    {
        _options = options;
        _http = http;
        _logger = logger;
    }

    private string ServerBaseUrl =>
        _options.ServerBaseUrl?.TrimEnd('/')
        // Derive from Authority (".../realms/<realm>") when not set explicitly.
        ?? _options.Authority[..Math.Max(0, _options.Authority.IndexOf("/realms", StringComparison.Ordinal))].TrimEnd('/');

    public bool UsesEmailSetup => _options.RequireVerifiedEmail;
    private string UsersUrl => $"{ServerBaseUrl}/admin/realms/{_options.Realm}/users";

    // A password supplied before proving mailbox control must never become
    // the credential the mailbox owner activates.
    public async Task<bool> SendSetupAsync(string email, bool create, CancellationToken ct = default)
    {
        if (!UsesEmailSetup || EmailCredentials.ValidateEmail(email) != null ||
            _options.ActionLifetimeSeconds is < 1 or > 900) return false;
        var token = await GetAdminTokenAsync(ct);
        if (token is null) return false;

        string? id;
        if (create)
        {
            using var created = await CreateUserAsync(email, token, ct);
            if (created.StatusCode == HttpStatusCode.Conflict) return true;
            if (created.StatusCode != HttpStatusCode.Created) return false;
            id = created.Headers.Location?.Segments.LastOrDefault();
        }
        else
        {
            using var lookup = new HttpRequestMessage(HttpMethod.Get,
                $"{UsersUrl}?exact=true&email={Uri.EscapeDataString(email)}");
            lookup.Headers.Authorization = new("Bearer", token);
            using var result = await _http.SendAsync(lookup, ct);
            if (result.StatusCode != HttpStatusCode.OK) return false;
            var users = await result.Content.ReadFromJsonAsync<User[]>(ct);
            if (users is not [{ Enabled: true } user] ||
                !string.Equals(user.Email, email, StringComparison.OrdinalIgnoreCase)) return true;
            id = user.Id;
        }

        if (string.IsNullOrWhiteSpace(id) || id is "." or "..") return false;
        using var action = new HttpRequestMessage(HttpMethod.Put,
            $"{UsersUrl}/{Uri.EscapeDataString(id)}/execute-actions-email?lifespan={_options.ActionLifetimeSeconds}")
        {
            Content = JsonContent.Create(new[] { "VERIFY_EMAIL", "UPDATE_PASSWORD" })
        };
        action.Headers.Authorization = new("Bearer", token);
        try
        {
            using var sent = await _http.SendAsync(action, ct);
            if (sent.StatusCode == HttpStatusCode.NoContent) return true;
        }
        catch (Exception ex) when (!ct.IsCancellationRequested && ex is HttpRequestException or TaskCanceledException) { }
        // Account-specific failures are operator signals only. Retrying via
        // recovery works even after an interrupted registration.
        _logger?.LogWarning("Identity email delivery could not be confirmed");
        return true;
    }

    private sealed record User(string Id, string Email, bool Enabled);

    public async Task<bool> LogoutAsync(string refreshToken, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(refreshToken)) return false;
        using var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["client_id"] = _options.TokenClientId,
            ["refresh_token"] = refreshToken
        });
        using var result = await _http.PostAsync(
            $"{ServerBaseUrl}/realms/{_options.Realm}/protocol/openid-connect/logout", form, ct);
        return result.StatusCode == HttpStatusCode.NoContent;
    }

    private async Task<HttpResponseMessage> CreateUserAsync(string email, string token, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, UsersUrl)
        {
            Content = JsonContent.Create(new
            {
                username = Guid.NewGuid().ToString("N"), email, firstName = "OHPP", lastName = "User",
                enabled = true, requiredActions = Array.Empty<string>()
            })
        };
        request.Headers.Authorization = new("Bearer", token);
        return await _http.SendAsync(request, ct);
    }

    public async Task<Result<BrokeredAuth>> RegisterAsync(RegisterRequest request, CancellationToken cancellationToken = default)
    {
        if (UsesEmailSetup) return Error.Forbidden("Email setup required.");
        if (request.Validate() is { } error)
            return error;

        var adminToken = await GetAdminTokenAsync(cancellationToken);
        if (adminToken is null)
            return Error.Unauthorized("The identity service is unavailable.");

        HttpResponseMessage createResp;
        try
        {
            createResp = await CreateUserAsync(request.Email, adminToken, cancellationToken);
        }
        catch (HttpRequestException)
        {
            return Error.Unauthorized("The identity service is unavailable.");
        }

        if (createResp.StatusCode == HttpStatusCode.Conflict)
            return Error.Conflict("An account with that email already exists.");
        if (!createResp.IsSuccessStatusCode)
            return Error.Validation("Registration was rejected.", []);

        // Set the password via the dedicated reset-password endpoint (more
        // reliable than an inline credential, which Keycloak sometimes leaves
        // the account not fully set up). The new user's id is in the Location
        // header of the create response.
        var userId = createResp.Headers.Location?.Segments.LastOrDefault()?.Trim('/');
        if (string.IsNullOrEmpty(userId))
            return Error.Unauthorized("Account was created but could not be finalised.");

        var pwReq = new HttpRequestMessage(
            HttpMethod.Put,
            $"{ServerBaseUrl}/admin/realms/{_options.Realm}/users/{userId}/reset-password")
        {
            Content = JsonContent.Create(new { type = "password", value = request.Password, temporary = false })
        };
        pwReq.Headers.Authorization = new("Bearer", adminToken);
        try
        {
            var pwResp = await _http.SendAsync(pwReq, cancellationToken);
            if (!pwResp.IsSuccessStatusCode)
                return Error.Unauthorized("Account was created but the password could not be set.");
        }
        catch (HttpRequestException)
        {
            return Error.Unauthorized("The identity service is unavailable.");
        }

        // Account fully set up — authenticate so the caller gets tokens.
        return await AuthenticateAsync(new AuthenticateRequest(request.Email, request.Password), cancellationToken);
    }

    public async Task<Result<BrokeredAuth>> AuthenticateAsync(AuthenticateRequest request, CancellationToken cancellationToken = default)
    {
        if (request.Validate() is { } error)
            return error;

        var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["grant_type"] = "password",
            ["client_id"] = _options.TokenClientId,
            ["username"] = request.Email,
            ["password"] = request.Password,
            ["scope"] = "openid",
        });

        HttpResponseMessage resp;
        try
        {
            resp = await _http.PostAsync(
                $"{ServerBaseUrl}/realms/{_options.Realm}/protocol/openid-connect/token",
                form, cancellationToken);
        }
        catch (HttpRequestException)
        {
            return Error.Unauthorized("The identity service is unavailable.");
        }

        if (resp.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.BadRequest)
            return Error.Unauthorized("Invalid email or password.");
        if (!resp.IsSuccessStatusCode)
            return Error.Unauthorized("Authentication failed.");

        return await ParseTokenResponse(resp, cancellationToken);
    }

    public async Task<Result<BrokeredAuth>> RefreshAsync(string refreshToken, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(refreshToken))
            return Error.Unauthorized("A refresh token is required.");

        var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["grant_type"] = "refresh_token",
            ["client_id"] = _options.TokenClientId,
            ["refresh_token"] = refreshToken,
        });

        HttpResponseMessage resp;
        try
        {
            resp = await _http.PostAsync(
                $"{ServerBaseUrl}/realms/{_options.Realm}/protocol/openid-connect/token",
                form, cancellationToken);
        }
        catch (HttpRequestException)
        {
            return Error.Unauthorized("The identity service is unavailable.");
        }

        if (!resp.IsSuccessStatusCode)
            return Error.Unauthorized("The session has expired. Please sign in again.");

        return await ParseTokenResponse(resp, cancellationToken);
    }

    private async Task<Result<BrokeredAuth>> ParseTokenResponse(
        HttpResponseMessage resp, CancellationToken ct)
    {
        var json = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        var access = root.TryGetProperty("access_token", out var a) ? a.GetString() : null;
        if (string.IsNullOrEmpty(access))
            return Error.Unauthorized("Authentication failed.");
        var refresh = root.TryGetProperty("refresh_token", out var r) ? r.GetString() : null;
        var expires = root.TryGetProperty("expires_in", out var e) ? e.GetInt32() : 300;

        if (UsesEmailSetup)
        {
            try
            {
                var identity = await new KeycloakIdentityTokenValidator(_options, _http).ValidateAsync(access, ct);
                return new BrokeredAuth(access, refresh, expires, identity.ExternalId);
            }
            catch (Exception) when (!ct.IsCancellationRequested)
            {
                return Error.Unauthorized("Authentication failed.");
            }
        }
        // Derive the user id from the token's 'sub' without a second round-trip.
        var userId = ReadSubClaim(access);
        if (string.IsNullOrWhiteSpace(userId))
            return Error.Unauthorized("Authentication failed.");

        return new BrokeredAuth(access, refresh, expires, userId);
    }

    private async Task<string?> GetAdminTokenAsync(CancellationToken ct)
    {
        var service = !string.IsNullOrWhiteSpace(_options.AdminClientSecret);
        if (!service && (string.IsNullOrWhiteSpace(_options.AdminUsername) || string.IsNullOrWhiteSpace(_options.AdminPassword)))
            return null;

        var realm = service ? _options.Realm : _options.AdminRealm;
        var form = new FormUrlEncodedContent(service ? new Dictionary<string, string>
        {
            ["grant_type"] = "client_credentials",
            ["client_id"] = _options.AdminClientId,
            ["client_secret"] = _options.AdminClientSecret!
        } : new Dictionary<string, string>
        {
            ["grant_type"] = "password",
            ["client_id"] = _options.AdminClientId,
            ["username"] = _options.AdminUsername!,
            ["password"] = _options.AdminPassword!,
        });
        try
        {
            var resp = await _http.PostAsync(
                $"{ServerBaseUrl}/realms/{realm}/protocol/openid-connect/token",
                form, ct);
            if (!resp.IsSuccessStatusCode) return null;
            var json = await resp.Content.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(json);
            return doc.RootElement.TryGetProperty("access_token", out var a) ? a.GetString() : null;
        }
        catch (HttpRequestException)
        {
            return null;
        }
    }

    /// <summary>Read the 'sub' claim from a JWT without validating (the issuer just minted it).</summary>
    private static string? ReadSubClaim(string jwt)
    {
        try
        {
            var parts = jwt.Split('.');
            if (parts.Length < 2) return null;
            var payload = parts[1].Replace('-', '+').Replace('_', '/');
            payload = payload.PadRight(payload.Length + (4 - payload.Length % 4) % 4, '=');
            using var doc = JsonDocument.Parse(Convert.FromBase64String(payload));
            return doc.RootElement.TryGetProperty("sub", out var sub) ? sub.GetString() : null;
        }
        catch
        {
            return null;
        }
    }
}
