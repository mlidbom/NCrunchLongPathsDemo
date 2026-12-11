using Greetings;
using NUnit.Framework;

namespace Greetings.Tests.NUnit;

public class CalculatorTests
{
    [Test] public void Sums_two_numbers() => Assert.That(Calculator.Sum(2, 3), Is.EqualTo(5));
}