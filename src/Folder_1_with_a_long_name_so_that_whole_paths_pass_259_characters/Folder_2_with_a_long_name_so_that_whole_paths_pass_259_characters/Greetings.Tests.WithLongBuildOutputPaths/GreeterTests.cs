using Greetings;
using Xunit;

namespace Greetings.Tests.WithLongBuildOutputPaths;

public class GreeterTests
{
    [Fact] public void Greets_by_name() => Assert.Equal("Hello, World!", Greeter.Greet("World"));

    [Fact] public void Sums_two_numbers() => Assert.Equal(5, Calculator.Sum(2, 3));
}