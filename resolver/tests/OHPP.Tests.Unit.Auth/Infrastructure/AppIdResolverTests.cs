using FluentAssertions;
using OHPP.Infrastructure.DotNet.Http;
using Xunit;

namespace OHPP.Tests.Unit.Auth.Infrastructure;

public class AppIdResolverTests
{
    [Theory]
    [InlineData("127.0.0.1")]
    [InlineData("name.test")]
    [InlineData("name.example.org:443")]
    [InlineData("outside.org@inside.org")]
    [InlineData("app.org/../other")]
    [InlineData("localhost")]
    public void ProductionResolver_rejects_non_public_names(string value)
    {
        Assert.Throws<ArgumentException>(() => new ProductionAppIdResolver().ResolveBaseUrl(value));
    }

    [Theory]
    [InlineData("0.0.0.0",false)]
    [InlineData("10.60.99.9",false)]
    [InlineData("127.20.3.2",false)]
    [InlineData("169.254.169.254",false)]
    [InlineData("172.31.0.5",false)]
    [InlineData("192.168.1.1",false)]
    [InlineData("100.100.100.100",false)]
    [InlineData("192.0.2.20",false)]
    [InlineData("::1",false)]
    [InlineData("::ffff:127.0.0.1",false)]
    [InlineData("fe80::1",false)]
    [InlineData("fc00::1",false)]
    [InlineData("2001:db8::1",false)]
    [InlineData("2606:4700:4700::1111",true)]
    [InlineData("1.1.1.1",true)]
    public void Production_connections_only_use_public_addresses(string value,bool allowed)
    {
        Assert.Equal(allowed, ProductionAppIdResolver.IsPublic(System.Net.IPAddress.Parse(value)));
    }

    [Fact]
    public void ProductionResolver_ReturnsHttps()
    {
        var sut = new ProductionAppIdResolver();

        var result = sut.ResolveBaseUrl("bank.example.com");

        result.Should().Be("https://bank.example.com");
    }

    [Fact]
    public void DevModeResolver_OverrideExists_ReturnsOverride()
    {
        var overrides = new Dictionary<string, string>
        {
            { "bank.test", "http://bank:8080" }
        };
        var sut = new DevModeAppIdResolver(overrides);

        var result = sut.ResolveBaseUrl("bank.test");

        result.Should().Be("http://bank:8080");
    }

    [Fact]
    public void DevModeResolver_NoOverride_UsesHttps()
    {
        var overrides = new Dictionary<string, string>();
        var sut = new DevModeAppIdResolver(overrides);

        var result = sut.ResolveBaseUrl("unknown.test");

        result.Should().Be("https://unknown.test");
    }
}
