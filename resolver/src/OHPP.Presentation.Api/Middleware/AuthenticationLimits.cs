using System.Threading.RateLimiting;

namespace OHPP.Presentation.Api.Middleware;

/// <summary>Bound direct API traffic independently of the public proxy.
/// ASP.NET evicts idle partitions. No request-provided forwarding headers
/// or arbitrary path strings become partition keys.</summary>
public static class AuthenticationLimits
{
    public static PartitionedRateLimiter<HttpContext> Create() =>
        PartitionedRateLimiter.Create<HttpContext, string>(context =>
        {
            if (!context.Request.Path.StartsWithSegments("/api/auth", out var remaining))
                return RateLimitPartition.GetNoLimiter("other");
            var operation = remaining.Value?.TrimEnd('/').ToLowerInvariant() switch
            {
                "/logout" => "logout",
                "/refresh" => "refresh",
                "/options" => "options",
                "/recover" or "/register" => "mail",
                _ => "login"
            };
            var peer = context.Connection.RemoteIpAddress;
            return RateLimitPartition.GetFixedWindowLimiter($"{operation}:{peer}", _ =>
                new FixedWindowRateLimiterOptions
                {
                    PermitLimit = operation is "mail" or "login" ? 60 : 300,
                    Window = TimeSpan.FromMinutes(1)
                });
        });
}
