using Greetings;
using Xunit;

namespace Greetings.Tests.NetFramework;

// This file's whole path is longer than 259 characters wherever the repository is cloned.
public class GreeterTests
{
    [Fact] public void Greets_by_name() => Assert.Equal("Hello, World!", Greeter.Greet("World"));

    [Fact] public void Greeting_ends_with_an_exclamation_mark() => Assert.EndsWith("!", Greeter.Greet("anyone"));
}