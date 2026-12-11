using Greetings;
using Xunit;

namespace Greetings.Tests.NetFramework;

public class CalculatorTests
{
    [Fact] public void Sums_two_numbers() => Assert.Equal(5, Calculator.Sum(2, 3));
}